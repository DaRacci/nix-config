{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    concatMapStringsSep
    concatStringsSep
    filter
    getBin
    getExe
    getExe'
    getLib
    getName
    hasPrefix
    hiPrio
    literalExpression
    mkEnableOption
    mkForce
    mkIf
    mkMerge
    optional
    optionals
    optionalString
    ;

  cfg = config.hardware.graphics.nvidiaBootedUserspace;
  graphics = config.hardware.graphics;
  nvidia = config.hardware.nvidia.package;
  toolkit = config.hardware.nvidia-container-toolkit;
  hasSettings = config.hardware.nvidia.nvidiaSettings;

  scripts = pkgs.nvidia-booted-userspace;
  activeGraphics = getExe' scripts "nvidia-active-graphics";
  guard = getExe' scripts "nvidia-booted-userspace-guard";
  checkedCdiGenerator = getExe' scripts "nvidia-booted-cdi-generator";

  executableNames = [
    "nvidia-cuda-mps-control"
    "nvidia-cuda-mps-server"
    "nvidia-debugdump"
    "nvidia-powerd"
    "nvidia-smi"
  ];

  nvidiaScoped = pkg: hasPrefix "nvidia" (getName pkg);
  pinnedPackages = filter nvidiaScoped graphics.extraPackages;
  pinnedPackages32 = filter nvidiaScoped graphics.extraPackages32;
  basePackages = filter (pkg: !(nvidiaScoped pkg)) graphics.extraPackages;
  basePackages32 = filter (pkg: !(nvidiaScoped pkg)) graphics.extraPackages32;

  drivers = pkgs.buildEnv {
    name = "booted-graphics-drivers";
    paths = [ graphics.package ] ++ graphics.extraPackages;
  };

  driversBase = pkgs.buildEnv {
    name = "booted-graphics-drivers-base";
    paths = [ graphics.package ] ++ basePackages;
  };

  drivers32 = pkgs.buildEnv {
    name = "booted-graphics-drivers-32bit";
    paths = [ graphics.package32 ] ++ graphics.extraPackages32;
  };

  driversBase32 = pkgs.buildEnv {
    name = "booted-graphics-drivers-base-32bit";
    paths = [ graphics.package32 ] ++ basePackages32;
  };

  bootedTools = pkgs.symlinkJoin {
    name = "nvidia-booted-tools";
    paths =
      map (
        name:
        pkgs.writeShellScriptBin name ''
          target="/run/nvidia-booted-bin/bin/${name}"
          if [ ! -x "$target" ]; then
            echo "NVIDIA booted tool not found: $target" >&2
            exit 127
          fi
          exec "$target" "$@"
        ''
      ) executableNames
      ++ optional hasSettings (
        pkgs.writeShellScriptBin "nvidia-settings" ''
          target="/run/nvidia-booted-settings/bin/nvidia-settings"
          if [ ! -x "$target" ]; then
            echo "NVIDIA booted settings tool not found: $target" >&2
            exit 127
          fi
          exec "$target" "$@"
        ''
      );
  };

  driverLink = "/run/opengl-driver";

  mkToolkitMount = hostPath: containerPath: {
    inherit hostPath containerPath;
    mountOptions = [
      "ro"
      "nosuid"
      "nodev"
      "bind"
    ];
  };

  toolkitMounts = [
    (mkToolkitMount driverLink driverLink)
    (mkToolkitMount "${getLib pkgs.glibc}/lib" "${getLib pkgs.glibc}/lib")
    (mkToolkitMount "${getLib pkgs.glibc}/lib64" "${getLib pkgs.glibc}/lib64")
  ]
  ++ optionals toolkit.mount-nvidia-executables (
    map (name: mkToolkitMount "/run/nvidia-booted-bin/bin/${name}" "/usr/bin/${name}") executableNames
  )
  ++ optionals toolkit.mount-nvidia-docker-1-directories [
    (mkToolkitMount "${driverLink}/lib" "/usr/local/nvidia/lib")
    (mkToolkitMount "${driverLink}/lib" "/usr/local/nvidia/lib64")
  ];

  cdiGenerator =
    pkgs.callPackage
      "${pkgs.path}/nixos/modules/services/hardware/nvidia-container-toolkit/cdi-generate.nix"
      {
        inherit (toolkit)
          csv-files
          device-name-strategy
          disable-hooks
          discovery-mode
          enable-hooks
          extraArgs
          ;
        mounts = toolkitMounts;
        nvidia-container-toolkit = toolkit.package;
        nvidia-driver = nvidia // {
          lib = driverLink;
        };
      };
in
{
  options.hardware.graphics.nvidiaBootedUserspace = {
    enable = mkEnableOption "pinning NVIDIA userspace to the booted driver generation until reboot" // {
      default = config.hardware.graphics.hasNvidia;
      defaultText = literalExpression "config.hardware.graphics.hasNvidia";
    };
  };

  config = mkIf (cfg.enable && graphics.enable) (mkMerge [
    {
      # Stock tmpfiles repoints /run/opengl-driver on every switch; activation below selects the booted or current generation.
      systemd.tmpfiles.settings.graphics-driver = mkForce { };

      system.systemBuilderCommands = ''
        ln -s ${drivers} $out/graphics-drivers
        ln -s ${driversBase} $out/graphics-drivers-base
        ln -s ${getBin nvidia} $out/nvidia-bin
        echo "${nvidia.version}" > $out/nvidia-version
        mkdir -p $out/nvidia-pinned-64
        ${concatMapStringsSep "\n" (
          pkg: "ln -s ${pkg} $out/nvidia-pinned-64/${getName pkg}"
        ) pinnedPackages}
        ${optionalString graphics.enable32Bit ''
          ln -s ${drivers32} $out/graphics-drivers-32
          ln -s ${driversBase32} $out/graphics-drivers-base-32
          mkdir -p $out/nvidia-pinned-32
          ${concatMapStringsSep "\n" (
            pkg: "ln -s ${pkg} $out/nvidia-pinned-32/${getName pkg}"
          ) pinnedPackages32}
        ''}
        ${optionalString hasSettings "ln -s ${nvidia.settings} $out/nvidia-settings-bin"}
      '';

      system.activationScripts.bootedGraphicsDrivers = {
        deps = [ "specialfs" ];
        text = ''
          # Stage 2 creates /run/booted-system after activation, so boot activation passes an empty booted path.
          if [ -e /run/booted-system ]; then
            booted=/run/booted-system
          else
            booted=""
          fi
          ${activeGraphics} "$systemConfig" "$booted"

          installed_version="${nvidia.version}"
          if [ -r /sys/module/nvidia/version ]; then
            loaded_version=$(cat /sys/module/nvidia/version)
            if [ "$loaded_version" != "$installed_version" ]; then
              echo "NVIDIA driver $installed_version is installed but module $loaded_version is loaded; reboot to use the new driver" >&2
            fi
          fi
        '';
      };

      environment.systemPackages = [ (hiPrio bootedTools) ];

      systemd.services.nvidia-booted-userspace-guard = {
        description = "Restore active NVIDIA userspace links when the loaded module and active library diverge";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-tmpfiles-resetup.service" ];
        partOf = [ "systemd-tmpfiles-resetup.service" ];
        restartTriggers = [ nvidia ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = guard;
        };
      };
    }
    (mkIf toolkit.enable {
      # Upstream CDI generation embeds the new driver store paths; use the active runtime links instead.
      hardware.nvidia-container-toolkit.mounts = mkForce toolkitMounts;

      systemd.services.nvidia-container-toolkit-cdi-generator = {
        restartTriggers = [ nvidia ];
        serviceConfig.ExecStart = mkForce (
          concatStringsSep " " [
            checkedCdiGenerator
            (getExe cdiGenerator)
          ]
        );
      };
    })
  ]);
}
