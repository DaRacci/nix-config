{ lib }:
let
  inherit (lib)
    concatMap
    elem
    hasPrefix
    mkOption
    optional
    splitString
    ;
  inherit (lib.types)
    attrsOf
    enum
    listOf
    str
    submodule
    ;

  linkType = submodule {
    options = {
      target = mkOption {
        type = str;
        description = "Path inside the link root, relative.";
      };
      source = mkOption {
        type = str;
        description = "Absolute path inside the container to link to.";
      };
      root = mkOption {
        type = enum [
          "home"
          "profile"
        ];
        default = "home";
        description = "Base directory the target is relative to: the profile's shell home or the profile root.";
      };
    };
  };

  deltaType = submodule {
    options = {
      include = mkOption {
        type = listOf str;
        default = [ ];
        description = "Targets or globs to put back after an `exclude`.";
      };
      exclude = mkOption {
        type = listOf str;
        default = [ ];
        description = "Targets or globs removed for this scope.";
      };
    };
  };
in
{
  options.links = {
    default = mkOption {
      type = listOf linkType;
      default = [ ];
      description = "Symlinks that should be present inside all profiles.";
    };

    classes = mkOption {
      type = attrsOf deltaType;
      default = { };
      description = "Per-class `include`/`exclude` deltas against `default`.";
    };

    profiles = mkOption {
      type = attrsOf deltaType;
      default = { };
      description = "Per-profile deltas, applied after the class deltas.";
    };
  };

  compile = cfg: {
    inherit (cfg.links) default classes profiles;
  };

  problems =
    cfg:
    concatMap (
      link:
      optional (hasPrefix "/" link.target) "links: target ${link.target} must be relative"
      ++ optional (elem ".." (splitString "/" link.target)) "links: target ${link.target} must not escape its root"
      ++ optional (!hasPrefix "/" link.source) "links: source ${link.source} must be absolute"
    ) cfg.links.default;
}
