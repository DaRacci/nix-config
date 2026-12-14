{
  lib,
  writeShellApplication,
  nixPackage,
  coreutils,
  findutils,
  gawk,
  gnugrep,
  gnused,
  jq,
  libnotify,
  procps,
  util-linux,
  zenity,
}:
writeShellApplication {
  name = "on-demand";

  runtimeInputs = [
    nixPackage
    coreutils
    findutils
    gawk
    gnugrep
    gnused
    jq
    libnotify
    procps
    util-linux
    zenity
  ];

  text = builtins.readFile ./on-demand.sh;

  meta = {
    description = "Declared GUI applications that install into an on-demand profile on first launch.";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
