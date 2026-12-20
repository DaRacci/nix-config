{
  pkgs,
  lib,
  self,
  search,
  moduleOptionsJSON,
  packageIndexJSON,
  allModules,

  discoverModules,
  mkNixosModuleOptions,
  mkHomeManagerModuleOptions,
  ...
}:
let
  # Python script packaged as store path so it can be referenced by full path
  # inside sandbox without needing python3 in PATH.
  genOptionsMd = pkgs.writeText "gen-options-md.py" (
    builtins.readFile ./preprocessor/gen-options-md.py
  );
  py3 = "${pkgs.python3}/bin/python3";

  moduleIndexJSON = pkgs.writeText "module-index.json" (
    builtins.toJSON (
      lib.mapAttrs (_name: module: {
        inherit (module) outputName prefix;
        path = lib.removePrefix "${self}/" module.path;
      }) allModules
    )
  );

  # Dynamically generate option fragments for all discovered modules
  optionFragments = lib.mapAttrsToList (name: module: {
    json = moduleOptionsJSON.${name};
    prefix = module.prefix;
    output = "generated/${module.outputName}-options.md";
  }) allModules;

  generateOptionFragments = lib.concatMapStringsSep "\n" (fragment: ''
    ${py3} ${genOptionsMd} \
      ${fragment.json} \
      "${fragment.prefix}" \
      ${fragment.output}
  '') optionFragments;

  mdBookRewriteLinks = pkgs.writers.writePython3Bin "mdbook-rewrite-links" {
    flakeIgnore = [
      "E265"
      "E501"
    ];
  } ./preprocessor/rewrite-links.py;
  mdBookValidateIncludes = pkgs.writers.writePython3Bin "mdbook-validate-includes" {
    flakeIgnore = [
      "E265"
      "E501"
    ];
  } ./preprocessor/validate-includes.py;

  readme =
    pkgs.runCommand "readme"
      {
        start = "<!-- START DOCS -->";
        end = "<!-- STOP DOCS -->";
        src = ../README.md;
      }
      ''
        # extract relevant section of the README
        sed -n "/$start/,/$end/p" $src > $out
      '';
in
pkgs.stdenv.mkDerivation (finalAttrs: {
  name = "raccidev-docs";
  __structuredAttrs = true;

  phase = [ "buildPhase" ];
  nativeBuildInputs = [
    pkgs.mdbook
    pkgs.lix
    mdBookRewriteLinks
    mdBookValidateIncludes
  ];

  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      (lib.fileset.fileFilter (
        { type, hasExt, ... }:
        type == "regular"
        && lib.any hasExt [
          "css"
          "js"
          "md"
          "py"
          "toml"
        ]

      ) ./.)
    ];
  };

  buildPhase = ''
    mkdir -p "$out"

    mv ./docs/* ./ && rmdir ./docs

    ${pkgs.fd}/bin/fd

    # ── Option reference fragments ───────────────────────────────────────
    # Generate Markdown fragments for all docs pages that embed module
    # options via {{#include}}.
    mkdir -p generated

    ${generateOptionFragments}

    # ── Generated indexes and page fragments ─────────────────────────────
    mkdir -p generated/sops generated/entry-points

    ${py3} ./preprocessor/gen-hosts-index.py \
      --docs-src src \
      --page "hosts/server/overview.md" \
      --output generated/hosts-server-index.md

    ${py3} ./preprocessor/gen-modules-index.py \
      --docs-src src \
      --page "modules/overview.md" \
      --output generated/modules-index.md

    ${py3} ./preprocessor/gen-packages-index.py \
      --source-root "${self}" \
      --package-index-json ${packageIndexJSON} \
      --output generated/packages-index.md

    ${py3} ./preprocessor/gen-lib-index.py \
      --source-root "${self}" \
      --output generated/lib-index.md

    ${py3} ./preprocessor/gen-entry-points.py \
      --source-root "${self}" \
      --docs-src src \
      --module-index-json ${moduleIndexJSON} \
      --output-dir generated/entry-points

    ${py3} ./preprocessor/gen-sops-md.py \
      --source-root "${self}" \
      --docs-src src \
      --module-index-json ${moduleIndexJSON} \
      --output-dir generated/sops

    # ── README substitution ───────────────────────────────────────────────
    substituteInPlace ./src/index.md \
      --replace-fail "@README@" "$(cat ${readme})"

    # ── Docs validation ──────────────────────────────────────────────────
    ${py3} ./preprocessor/validate-docs.py \
      --src-root src \
      --generated-root generated \
      --module-index-json ${moduleIndexJSON}

    ${lib.getExe mdBookValidateIncludes}

    # ── Build the mdbook site ─────────────────────────────────────────────
    ${lib.getExe pkgs.mdbook} build

    cp -r ./book/* "$out"

    # ── Search static files ───────────────────────────────────────────────
    mkdir -p "$out/search"
    cp -r ${finalAttrs.passthru.search}/* "$out/search"

  '';

  passthru = {
    inherit
      search
      readme
      moduleOptionsJSON
      allModules
      discoverModules
      mkNixosModuleOptions
      mkHomeManagerModuleOptions
      ;
    discovery = false;
  };
})
