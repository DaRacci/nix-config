{ pkgs }:
pkgs.runCommand "backup-runner-tests"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (ps: [ ps.pytest ]))
    ];
  }
  ''
    cp ${../backup_runner.py} ./backup_runner.py
    cp -r ${./.} ./tests
    python3 -m pytest tests -q
    touch $out
  ''
