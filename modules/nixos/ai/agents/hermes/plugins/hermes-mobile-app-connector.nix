{
  config,
  pkgs,
  lib,
  ...
}:
(import ../lib.nix { inherit lib; }).mkPluginModule config {
  name = "hermes-mobile-app-connector";
  # Plugin lives in a subdirectory of the NousResearch/hermes-official-plugins
  # monorepo; extraPlugins needs plugin.yaml at the package root.
  extraPluginSrc = pkgs.runCommand "hermes-mobile-app-connector" { } ''
    cp -r ${
      pkgs.fetchFromGitHub {
        owner = "NousResearch";
        repo = "hermes-official-plugins";
        rev = "849a6bbe67b4321431098c2b69a9fa4a4f013f01";
        hash = "sha256-mAvtirDB5BSr7lbgc+BZ7HRuoXUZXYetYH9YJBsi8yM=";
      }
    }/hermes-mobile-app-connector $out
  '';
}
