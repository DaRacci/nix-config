{
  coreutils,
  jq,
  symlinkJoin,
  writeShellApplication,
}:
let
  activeGraphics = writeShellApplication {
    name = "nvidia-active-graphics";
    runtimeInputs = [ coreutils ];
    text = builtins.readFile ./nvidia-active-graphics.sh;
  };

  guard = writeShellApplication {
    name = "nvidia-booted-userspace-guard";
    runtimeInputs = [
      activeGraphics
      coreutils
    ];
    text = builtins.readFile ./nvidia-booted-userspace-guard.sh;
  };

  cdiGenerator = writeShellApplication {
    name = "nvidia-booted-cdi-generator";
    runtimeInputs = [
      coreutils
      jq
    ];
    text = builtins.readFile ./nvidia-booted-cdi-generator.sh;
  };
in
symlinkJoin {
  name = "nvidia-booted-userspace";
  paths = [
    activeGraphics
    guard
    cdiGenerator
  ];
}
