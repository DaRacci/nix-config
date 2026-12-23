{
  lib,
  writers,
  rustic,
  zfs,
  util-linux,
  coreutils,
  systemd,
  bash,
}:
writers.writePython3Bin "backup-runner" {
  libraries = [ ];
  flakeIgnore = [
    "E203"
    "E265"
    "E501"
    "W503"
  ];
  makeWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      rustic
      zfs
      util-linux
      coreutils
      systemd
      bash
    ])
  ];
} (builtins.readFile ./backup_runner.py)
