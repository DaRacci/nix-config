{
  self,
  inputs,
  config,
  ...
}:
{
  perSystem =
    {
      pkgs,
      lib,
      system,
      ...
    }:
    let
      packageIndex =
        import "${self}/pkgs" {
          inherit
            self
            inputs
            pkgs
            lib
            ;
        }
        |> lib.mapAttrs (
          _name: pkg: {
            description = pkg.meta.description or null;
            position = pkg.meta.position or null;
          }
        );
    in
    {
      packages = lib.mkMerge [
        (import "${self}/pkgs" {
          inherit
            self
            inputs
            pkgs
            lib
            ;
        })
        (import "${self}/flake/ci/scripts" { inherit inputs pkgs lib; })
        (import "${self}/flake/dev/scripts" { inherit inputs pkgs lib; })

        (
          import "${self}/docs" {
            inherit
              self
              system
              pkgs
              lib
              packageIndex
              ;
            inputs = config.partitions.docs.extraInputs;
          }
          |> lib.filterAttrs (_: v: lib.isDerivation v)
        )
      ];
    };
}
