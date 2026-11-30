{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:
{
  pname,
  version,
  owner,
  repo,
  rev ? "v${version}",
  hash,
  target ? pname,
  subdir ? ".",
  meta ? { },
}:
stdenvNoCC.mkDerivation {
  inherit pname version;

  src = fetchFromGitHub {
    inherit
      owner
      repo
      rev
      hash
      ;
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/freecad/Mod/${target}"
    cp -a -- ${subdir}/. "$out/share/freecad/Mod/${target}/"

    runHook postInstall
  '';

  passthru.freecadAddon = "${placeholder "out"}/share/freecad/Mod/${target}";

  meta = {
    platforms = lib.platforms.linux;
  }
  // meta;
}
