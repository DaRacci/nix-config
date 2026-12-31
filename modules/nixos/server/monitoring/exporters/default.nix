{
  importModule,
  ...
}:
{
  ...
}:
{
  imports = [
    (importModule ./node.nix { })
    (importModule ./caddy.nix { })
    (importModule ./postgres.nix { })
    (importModule ./redis.nix { })
    (importModule ./process.nix { })
    (importModule ./fail2ban.nix { })
    (importModule ./blackbox.nix { })
    (importModule ./mtls.nix { })
  ];
}
