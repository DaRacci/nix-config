{
  writeShellApplication,
  coreutils,
  systemd,
}:
writeShellApplication {
  name = "xdg-portal-gtk-refresh";
  runtimeInputs = [
    coreutils
    systemd
  ];
  text = builtins.readFile ./xdg-portal-gtk-refresh.sh;
}
