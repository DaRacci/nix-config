{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (builtins)
    elem
    elemAt
    filter
    head
    match
    ;
  inherit (lib)
    any
    fromHexString
    hasInfix
    isAttrs
    isString
    mesonEnable
    mkDefault
    mkForce
    mkIf
    mkOption
    optionals
    toLower
    types
    ;
  inherit (types) bool;
  inherit (pkgs.rocmPackages) clr hipblas rocblas;

  cfg = config.hardware.graphics;

  mkMesa =
    pkg:
    (pkg.override {
      galliumDrivers = [
        "llvmpipe"
      ]
      ++ (optionals hasAmd [
        "radeonsi"
      ])
      ++ (optionals hasNvidia [
        "zink"
      ])
      ++ (optionals (config ? wsl) [
        "d3d12"
      ]);

      vulkanDrivers = [
        "swrast"
      ]
      ++ (optionals hasAmd [
        "amd"
      ])
      ++ (optionals (config ? wsl) [
        "microsoft-experimental"
      ]);

      eglPlatforms = optionals (!config.host.device.isHeadless) [
        "x11"
        "wayland"
      ];
    }).overrideAttrs
      (old: {
        inherit ((pkgs.mesa-radeonsi-jupiter or old)) patches;

        mesonFlags = old.mesonFlags ++ [
          # Not compiling nouveau so disable it.
          (mesonEnable "gallium-xa" false)
        ];

        outputs =
          old.outputs
          |> filter (out: !(elem out (optionals (!config.host.device.isHeadless) [ "spirv2dxil" ])));
      });

  facterReport = config.hardware.facter.report or { };
  facterCards = facterReport.hardware.graphics_card or [ ];
  facterVendor =
    card:
    let
      vendor = card.vendor or "";
    in
    if isAttrs vendor then
      vendor.name or ""
    else if isString vendor then
      vendor
    else
      "";
  vendorHex =
    card:
    let
      vendor = card.vendor or "";
    in
    if isAttrs vendor then toLower (vendor.hex or "") else "";
  cardDrivers = card: card.driver_modules or [ ];
  cardName = card: toLower (facterVendor card);

  isNvidiaCard =
    card:
    elem "nvidia" (cardDrivers card) || vendorHex card == "10de" || hasInfix "nvidia" (cardName card);

  isAmdCard =
    card:
    elem "amdgpu" (cardDrivers card)
    || vendorHex card == "1002"
    || hasInfix "advanced micro devices" (cardName card)
    || hasInfix "amd" (cardName card);

  hasNvidia = any isNvidiaCard facterCards;
  hasAmd = any isAmdCard facterCards;

  # AMD integrated devices use IDs below 24576 (0x6000), discrete devices above it.
  amdDeviceId = card: (card.device or { }).value or 0;
  isIntegratedAmdCard = card: isAmdCard card && amdDeviceId card < 24576;
  hasIntegratedAmd = any isIntegratedAmdCard facterCards;
  hasDiscreteAmd = any (card: isAmdCard card && !isIntegratedAmdCard card) facterCards;

  pciBusId =
    card:
    let
      matchedBusId = match "([0-9a-fA-F]{4}):([0-9a-fA-F]{2}):([0-9a-fA-F]{2})\\.([0-7])" (
        card.sysfs_bus_id or ""
      );
    in
    if matchedBusId == null then
      null
    else
      let
        domain = fromHexString (elemAt matchedBusId 0);
        bus = fromHexString (elemAt matchedBusId 1);
        device = fromHexString (elemAt matchedBusId 2);
        function = fromHexString (elemAt matchedBusId 3);
      in
      "PCI:${toString bus}@${toString domain}:${toString device}:${toString function}";

  busIdFor =
    predicate:
    let
      cards = filter predicate facterCards;
    in
    if cards == [ ] then null else pciBusId (head cards);

  nvidiaBusId = busIdFor isNvidiaCard;
  amdgpuBusId = busIdFor isAmdCard;
in
{
  options.hardware.graphics = {
    reduceMesa = mkOption {
      type = bool;
      default = true;
      description = ''
        Whether or not to reduce the Mesa drivers to only the ones that are required for the system.

        WARNING: This can leave you without a working graphics driver if you have a GPU that is not supported by the drivers included in the list.
      '';
    };

    hasAcceleration = mkOption {
      type = bool;
      default = hasNvidia || hasAmd;
      readOnly = true;
      description = "Whether or not the system has GPU acceleration";
    };

    hasNvidia = mkOption {
      type = bool;
      default = hasNvidia;
      readOnly = true;
      description = "Whether or not the system has an Nvidia GPU";
    };

    hasAmd = mkOption {
      type = bool;
      default = hasAmd;
      readOnly = true;
      description = "Whether or not the system has an AMD GPU";
    };

    hasIntegratedAmd = mkOption {
      type = bool;
      default = hasIntegratedAmd;
      readOnly = true;
      description = "Whether or not the system has integrated AMD graphics";
    };

    hasDiscreteAmd = mkOption {
      type = bool;
      default = hasDiscreteAmd;
      readOnly = true;
      description = "Whether or not the system has discrete AMD graphics";
    };

  };

  config = mkIf (hasNvidia || hasAmd) {
    services.xserver.videoDrivers =
      (optionals hasNvidia [ "nvidia" ]) ++ (optionals hasAmd [ "amdgpu" ]);

    hardware = {
      graphics = {
        enable = true;
        package = mkIf cfg.reduceMesa (mkForce (mkMesa pkgs.mesa));
        package32 = mkIf cfg.reduceMesa (mkForce (mkMesa pkgs.pkgsi686Linux.mesa));
      };

      nvidia-container-toolkit.enable = hasNvidia;
      nvidia = mkIf hasNvidia {
        prime = {
          nvidiaBusId = mkIf (nvidiaBusId != null) (mkDefault nvidiaBusId);
          amdgpuBusId = mkIf (amdgpuBusId != null) (mkDefault amdgpuBusId);
        };

        #TODO:https://github.com/NVIDIA/open-gpu-kernel-modules/pull/1542
        # NVIDIA 620.x open kernel modules unlink an uninserted DevMemoryTable node when a DMA mapping insert fails,
        # corrupting the btree and crashing or hanging on client teardown.
        package =
          let
            nvidiaPackage = config.boot.kernelPackages.nvidiaPackages.latest;
          in
          nvidiaPackage
          // {
            open = nvidiaPackage.open.overrideAttrs (old: {
              patches = (old.patches or [ ]) ++ [
                "${self}/overlays/patches/nvidia-620-devmemo-table-insert-failure.patch"
              ];
            });
          };
        open = true;
        nvidiaSettings = true;
        nvidiaPersistenced = false;
        modesetting.enable = true;
        powerManagement = {
          enable = true;
        };
      };
    };

    boot = {
      blacklistedKernelModules = optionals hasNvidia [ "nova_core" ];
      kernelModules =
        optionals hasAmd [ "amdgpu" ]
        ++ optionals hasNvidia [
          "nvidia"
          "nvidia-drm"
          "nvidia-uvm"
        ];

      kernelParams =
        optionals hasNvidia [
          "nvidia.NVreg_EnableResizableBar=1"
        ]
        ++ optionals hasAmd [
          "amdgpu.dcdebugmask=0x400" # Fix stuttering under wayland on Kernel 6.11+
          "amdgpu.dc=1" # Use modern DC Engine
        ];
    };

    # https://wiki.nixos.org/wiki/AMD_GPU#HIP
    # Only discrete AMD needs /opt/rocm; iGPU display does not use HIP.
    systemd.tmpfiles.rules = mkIf hasDiscreteAmd (
      let
        rocmEnv = pkgs.symlinkJoin {
          name = "rocm-combined";
          paths = [
            rocblas
            hipblas
            clr
          ];
        };
      in
      [
        "L+    /opt/rocm   -    -    -     -    ${rocmEnv}"
      ]
    );
  };
}
