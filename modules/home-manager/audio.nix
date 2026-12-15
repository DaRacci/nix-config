{
  osConfig ? null,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib)
    concatStringsSep
    filter
    hasPrefix
    length
    literalExpression
    mapAttrsToList
    mkEnableOption
    mkIf
    mkOption
    pipe
    toJSON
    toLower
    unique
    ;
  inherit (lib.types)
    attrsOf
    bool
    int
    listOf
    nullOr
    oneOf
    str
    ;
  inherit (builtins)
    any
    attrValues
    ;

  cfg = config.core.audio;
  updatedDevicesPath = "wireplumber/wireplumber.conf.d/50-update-devices.conf";
  disabledDevicesPath = "wireplumber/wireplumber.conf.d/51-disabled-devices.conf";
  disabledNodesPath = "wireplumber/wireplumber.conf.d/52-disabled-nodes.conf";
  profilePrioritiesPath = "wireplumber/wireplumber.conf.d/53-profile-priorities.conf";
  defaultNodesPath = "wireplumber/wireplumber.conf.d/54-default-nodes.conf";

  getType = target: if hasPrefix "alsa_card" target then "device" else "node";

  defaultNodePriority = 4000;

  facterReport = if osConfig == null then { } else osConfig.hardware.facter.report or { };

  facterSound = facterReport.hardware.sound or [ ];

  parseKeepDevice =
    entry:
    if hasPrefix "alsa_card.pci-" entry then
      {
        deviceName = entry;
        id = null;
      }
    else if builtins.match "[0-9a-fA-F]{4}:[0-9a-fA-F]{4}" entry != null then
      {
        deviceName = null;
        id = toLower entry;
      }
    else
      throw "core.audio.facterKeepDevices entry '${entry}' must be a PCI alsa_card.pci-* device name or vendor:product hex pair";

  keepDevices = map parseKeepDevice cfg.facterKeepDevices;

  facterEntryMatches =
    entry:
    let
      bus = entry.bus_type.name or "";
      vendor = toLower (entry.vendor.hex or "");
      product = toLower (entry.device.hex or "");
      id = "${vendor}:${product}";
      pciName =
        if bus == "PCI" && entry ? sysfs_bus_id then
          "alsa_card.pci-${lib.replaceStrings [ ":" ] [ "_" ] entry.sysfs_bus_id}"
        else
          null;
      kept =
        (pciName != null && any (keep: keep.deviceName == pciName) keepDevices)
        || any (keep: keep.id == id) keepDevices;
      match =
        if pciName != null then
          {
            key = pciName;
            value = {
              "device.name" = pciName;
            };
          }
        else if vendor != "" && product != "" then
          {
            key = id;
            value = {
              "device.vendor.id" = "0x${vendor}";
              "device.product.id" = "0x${product}";
            };
          }
        else
          null;
    in
    if kept || match == null then [ ] else [ match ];

  facterDeviceMatches =
    if !cfg.disableFacterDevices then
      [ ]
    else
      map (item: item.value) (unique (builtins.concatMap facterEntryMatches facterSound));

  disabledDeviceMatches =
    map (name: { "device.name" = name; }) (filter (name: getType name == "device") cfg.disabledDevices)
    ++ facterDeviceMatches;

  disabledNodes = filter (name: getType name == "node") cfg.disabledDevices;

  renderMatch =
    match: concatStringsSep "\n" (mapAttrsToList (key: value: "${key} = ${toJSON value}") match);

  profilePriorityRules = mapAttrsToList (deviceName: priorities: ''
    {
      matches = [
        {
          device.name = ${toJSON deviceName}
        }
      ]

      actions = {
        update-props = {
          priorities = [ ${concatStringsSep ", " (map toJSON priorities)} ]
        }
      }
    }
  '') cfg.profilePriorities;

  defaultNodeNames = unique (
    (if cfg.defaultSink != null then [ cfg.defaultSink ] else [ ])
    ++ (if cfg.defaultSource != null then [ cfg.defaultSource ] else [ ])
  );
in
{
  options.core.audio = {
    enable = mkEnableOption "audio module" // {
      default = osConfig != null && !osConfig.host.device.isHeadless;
      defaultText = literalExpression "osConfig != null && !osConfig.host.device.isHeadless";
    };

    disabledDevices = mkOption {
      type = listOf str;
      default = [ ];
      description = ''
        A list of ALSA device names or node names to disable.
        Prefix a name with `~` to match it as a regular expression.
        To find the names use the guide at https://wiki.archlinux.org/title/WirePlumber#Obtain_interface_name_for_rules_matching
      '';
    };

    updateDevices = mkOption {
      type = attrsOf (
        attrsOf (oneOf [
          str
          int
          bool
        ])
      );
      default = { };
      description = ''
        A list of ALSA device names or node names to update.
        Prefix a name with `~` to match it as a regular expression.
        To find the names use the guide at https://wiki.archlinux.org/title/WirePlumber#Obtain_interface_name_for_rules_matching

        For available properties see these pages:
        https://pipewire.pages.freedesktop.org/wireplumber/daemon/configuration/alsa.html#properties
      '';
    };

    disableFacterDevices = mkOption {
      type = bool;
      default = false;
      description = ''
        Disable every sound device from the host's facter hardware report except
        devices listed in `facterKeepDevices`.
        PCI devices are matched by derived `alsa_card.pci-*` name; USB devices are
        matched by vendor and product ID.
      '';
    };

    facterKeepDevices = mkOption {
      type = listOf str;
      default = [ ];
      example = [
        "152a:85dd"
        "1235:8218"
        "alsa_card.pci-0000_01_00.1"
      ];
      description = ''
        Devices to keep when `disableFacterDevices` is enabled.
        Each entry is either an exact `alsa_card.pci-*` device name or a
        `vendor:product` hex ID pair. USB devices must use the ID pair.
      '';
    };

    profilePriorities = mkOption {
      type = attrsOf (listOf str);
      default = { };
      example = {
        "alsa_card.pci-0000_01_00.1" = [
          "pro-audio"
          "output:analog-stereo"
        ];
      };
      description = ''
        Preferred WirePlumber profiles per device name, most preferred first.
        Generates `device.profile.priority.rules` rules.
      '';
    };

    defaultSink = mkOption {
      type = nullOr str;
      default = null;
      example = "alsa_output.usb-SMSL_SMSL_SU8_USB2.0-00.pro-output-0";
      description = ''
        Node name to prefer as the default audio sink by raising its `priority.session`.
      '';
    };

    defaultSource = mkOption {
      type = nullOr str;
      default = null;
      example = "alsa_input.usb-Focusrite_Scarlett_Solo_4th_Gen_S1VXX1F360DBE3-00.pro-input-0";
      description = ''
        Node name to prefer as the default audio source by raising its `priority.session`.
      '';
    };
  };

  config = mkIf cfg.enable {
    services.playerctld = {
      enable = true;
      package = pkgs.playerctl;
    };

    xdg.configFile = {
      "${updatedDevicesPath}" = mkIf (length (attrValues cfg.updateDevices) > 0) {
        text = ''
          monitor.alsa.rules = [
            ${pipe cfg.updateDevices [
              (mapAttrsToList (
                name: props: ''
                  {
                    matches = [
                      {
                        ${getType name}.name = "${name}"
                      }
                    ]

                    actions = {
                      update-props = {
                        ${pipe props [
                          (mapAttrsToList (propName: value: "${propName} = ${toJSON value}"))
                          (concatStringsSep "\n")
                        ]}
                      }
                    }
                  }
                ''
              ))
              (concatStringsSep "\n")
            ]}
          ]
        '';
      };

      "${disabledNodesPath}" = mkIf (length disabledNodes > 0) {
        text = ''
          monitor.alsa.rules = [{
            matches = [
              ${pipe disabledNodes [
                (map (name: ''
                  {
                    node.name = "${name}"
                  }
                ''))
                (concatStringsSep "\n")
              ]}
            ]

            actions = {
              update-props = {
                node.disabled = true
              }
            }
          }]
        '';
      };

      "${disabledDevicesPath}" = mkIf (length disabledDeviceMatches > 0) {
        text = ''
          monitor.alsa.rules = [{
            matches = [
              ${pipe disabledDeviceMatches [
                (map (match: ''
                  {
                    ${renderMatch match}
                  }
                ''))
                (concatStringsSep "\n")
              ]}
            ]

            actions = {
              update-props = {
                device.disabled = true
              }
            }
          }]
        '';
      };

      "${profilePrioritiesPath}" = mkIf (cfg.profilePriorities != { }) {
        text = ''
          device.profile.priority.rules = [
            ${concatStringsSep "\n" profilePriorityRules}
          ]
        '';
      };

      "${defaultNodesPath}" = mkIf (defaultNodeNames != [ ]) {
        text = ''
          monitor.alsa.rules = [{
            matches = [
              ${pipe defaultNodeNames [
                (map (name: ''
                  {
                    node.name = ${toJSON name}
                  }
                ''))
                (concatStringsSep "\n")
              ]}
            ]

            actions = {
              update-props = {
                priority.session = ${toString defaultNodePriority}
              }
            }
          }]
        '';
      };
    };

    core.uwsm.sliceAllocation.background = [ "playerctld" ];
  };
}
