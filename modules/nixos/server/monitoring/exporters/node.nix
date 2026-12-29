_:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    dirOf
    getExe
    mkIf
    optionals
    replaceStrings
    ;

  cfg = config.server.monitoring;
  isVirtual = config.host.device.isVirtual;

  textfileDir = cfg.exporters.node.textfileDir;
  textfileParent = dirOf textfileDir;

  # Prometheus label values escape backslash, quote, and newline.
  promLabel = value: replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ] (toString value);

  nixosVersion = config.system.nixos.version;
  codeName = config.system.nixos.codeName;
  nixpkgsRevision =
    if config.system.nixos.revision != null then config.system.nixos.revision else "unknown";
  configurationRevision =
    if config.system.configurationRevision != null then
      config.system.configurationRevision
    else
      "unknown";

  nixosMetrics = pkgs.writeShellApplication {
    name = "nixos-system-metrics";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      set -euo pipefail

      install -d -o root -g root -m 0755 "${textfileDir}"
      out="${textfileDir}/nixos.prom"
      tmp=$(mktemp "''${out}.XXXXXX")
      trap 'rm -f "$tmp"' EXIT

      install_timestamp=$(stat -c %Y /run/current-system)

      cat > "$tmp" <<EOF
      # HELP nixos_system_install_timestamp_seconds Unix timestamp of the current NixOS system activation.
      # TYPE nixos_system_install_timestamp_seconds gauge
      nixos_system_install_timestamp_seconds $install_timestamp
      # HELP nixos_system_build_info NixOS build metadata.
      # TYPE nixos_system_build_info gauge
      nixos_system_build_info{version="${promLabel nixosVersion}",code_name="${promLabel codeName}",nixpkgs_revision="${promLabel nixpkgsRevision}",configuration_revision="${promLabel configurationRevision}"} 1
      EOF

      chmod 0644 "$tmp"
      mv "$tmp" "$out"
      trap - EXIT
    '';
  };
in
{
  config = mkIf (cfg.enable && cfg.exporters.node.enable) {
    services.prometheus.exporters.node = {
      enable = true;
      port = cfg.exporters.node.port;
      listenAddress = "[::]";

      # enabledCollectors is additive, so defaults must be disabled explicitly.
      extraFlags = [
        "--collector.disable-defaults"
        "--collector.textfile.directory=${textfileDir}"
      ];

      enabledCollectors = [
        # Container-scoped and not covered by the Proxmox exporter.
        "filesystem"
        "systemd"

        # Required for nixos-system-metrics textfile ingestion.
        "textfile"
      ]
      ++ optionals (!isVirtual) [
        # These read host devices or kernel state that is either absent or not namespaced inside a container.
        "cpu"
        "meminfo"
        "netdev"
        "diskstats"
        "loadavg"
        "pressure"
        "stat"
        "time"
        "vmstat"
      ];
    };

    # node_exporter only reads the root-owned textfile directory.
    systemd.tmpfiles.rules = [
      "d ${textfileParent} 0755 root root -"
      "z ${textfileParent} 0755 root root -"
      "d ${textfileDir} 0755 root root -"
      "z ${textfileDir} 0755 root root -"
    ];

    systemd.services.nixos-system-metrics = {
      description = "Write NixOS build metadata for node_exporter";
      wantedBy = [ "multi-user.target" ];
      before = [ "prometheus-node-exporter.service" ];

      serviceConfig = {
        Type = "oneshot";
        ExecStart = getExe nixosMetrics;
      };
    };

    server.network.openPortsForSources.${config.server.monitoringPrimaryHost}.tcp = [
      config.services.prometheus.exporters.node.port
    ];
  };
}
