# Audio - Declarative WirePlumber Configuration

## Purpose

`core.audio` manages PipeWire/WirePlumber device rules from Home Manager.
It generates WirePlumber configuration fragments for disabling devices, updating node properties, choosing device profiles, and preferring default sinks and sources.

## Entry Point

- **Main file**: [`modules/home-manager/audio.nix`](../../../../modules/home-manager/audio.nix)

## Architecture / Services / Scope

### Options

{{#include ../../../generated/audio-options.md}}

### Generated fragments

All fragments live under `~/.config/wireplumber/wireplumber.conf.d/`:

| File | Contents |
| --- | --------------------------------------------------------------- |
| `50-update-devices.conf` | `monitor.alsa.rules` applying `updateDevices` properties |
| `51-disabled-devices.conf` | `device.disabled = true` rules for explicit and facter devices |
| `52-disabled-nodes.conf` | `node.disabled = true` rules for disabled node names |
| `53-profile-priorities.conf` | `device.profile.priority.rules` from `profilePriorities` |
| `54-default-nodes.conf` | `priority.session = 4000` rules for `defaultSink` / `defaultSource` |

Fragments are only written when their corresponding option is non-empty.

Match names are passed to WirePlumber as-is.
Prefix a name with `~` for a POSIX extended regular expression, for example `"~alsa_output.usb-SMSL_SMSL_SU8_USB2.0-00.*"`.
Without `~`, WirePlumber matches the exact string.

### Facter auto-disabling

Setting `disableFacterDevices = true` reads `osConfig.hardware.facter.report.hardware.sound` and disables every reported device not listed in `facterKeepDevices`.

`facterKeepDevices` accepts either exact PCI `alsa_card.pci-*` device names or `vendor:product` hex ID pairs.
PCI entries are matched by their derived `alsa_card.pci-*` name; USB entries are matched by `device.vendor.id` and `device.product.id` so serial-number changes do not break the rule.
Report entries are deduplicated across interfaces.

Devices that are not in the report, such as unplugged peripherals, can still be listed in `disabledDevices`.

### Profiles and default nodes

`profilePriorities` maps a device name to an ordered list of preferred WirePlumber profiles.
The module writes `device.profile.priority.rules`, so `pro-audio` is selected without stored state.

`defaultSink` and `defaultSource` name the preferred PipeWire node names.
The module raises their `priority.session` to `4000` with `monitor.alsa.rules`, which picks them as defaults on a fresh tmpfs home without relying on `~/.local/state/wireplumber`.

### Boot activation note

Persisted directories containing Home Manager-managed files can block `home-manager-<user>.service` on boot if stale backup files exist.
When activation fails, WirePlumber can start before the WirePlumber fragments are linked, so the rules never apply for that boot.
Do not persist directories owned by Home Manager; persist only application state directories such as `.local/share/vicinae`.
