{
  self,
  ...
}:
{
  server.dashboard = {
    icon = "mdi-harddisk";
    items = {
      seaweedfs = {
        title = "SeaweedFS";
        icon = "mdi-file-tree";
        url = "https://admin.seaweedfs.${self.data.site.domain}/";
      };
    };
  };

  services.metrics = {
    upgradeStatus.enable = false;
    hacompanion.enable = false;
  };
}
