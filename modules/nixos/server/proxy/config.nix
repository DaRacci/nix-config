{
  isThisIOPrimaryHost,
  collectAllAttrsFunc,
  proxyLib,
  ...
}:
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (builtins)
    concatStringsSep
    concatLists
    listToAttrs
    attrValues
    attrNames
    length
    filter
    elem
    head
    any
    ;
  inherit (lib)
    lists
    flatten
    hasSuffix
    hasInfix
    mapAttrs'
    mkBefore
    mkIf
    mkMerge
    nameValuePair
    unique
    filterAttrs
    replaceStrings
    mapAttrsToList
    ;

  cfg = config.server.proxy;

  inherit (proxyLib)
    replaceLocalHost
    collectKanidmVirtualHosts
    resolveKanidmContext
    getExtensionsForVhost
    getGlobalConfigFromExtensions
    ;

  emptyAllowGroupsHosts =
    collectKanidmVirtualHosts
    |> filterAttrs (name: vh: (resolveKanidmContext name vh).allowGroups == [ ]);

  allExtensionNames = attrNames config.server.proxy.extensions;

  enabledExtensions =
    mapAttrsToList (_name: extVal: extVal // { inherit _name; }) config.server.proxy.extensions
    |> filter (ext: ext.enable);

  invalidExtensionRefs = concatLists (
    attrValues config.server.proxy.virtualHosts
    |> filter (vh: vh.extensions != null)
    |> map (vh: filter (extName: !elem extName allExtensionNames) vh.extensions)
  );

  vhostsWithMultipleConsumers =
    attrValues config.server.proxy.virtualHosts
    |> filter (
      vh:
      let
        exts =
          if vh.extensions == null then
            enabledExtensions
          else
            filter (ext: elem ext._name vh.extensions) enabledExtensions;
        consumers = filter (ext: ext.consumesExtraConfig) exts;
      in
      length consumers > 1
    );

  vhostsWithKanidmMissingExt =
    attrValues config.server.proxy.virtualHosts
    |> filter (vh: vh.kanidm != null && vh.extensions != null && !elem "kanidm" vh.extensions);

  vhostsWithKanidmExtDisabled =
    attrValues config.server.proxy.virtualHosts
    |> filter (vh: vh.kanidm != null && !config.server.proxy.extensions.kanidm.enable);

  # The resolver lives on the IO primary, so orders started during its restart
  # fail before lego can talk to Cloudflare or Let's Encrypt.
  waitForDns = pkgs.writeShellScript "wait-for-dns" ''
    attempt=0
    while [ "$attempt" -lt 60 ]; do
      if ${lib.getExe pkgs.curl} --silent --max-time 5 --output /dev/null \
        https://api.cloudflare.com/client/v4/; then
        exit 0
      fi
      attempt=$((attempt + 1))
      sleep 2
    done
    echo "DNS still unavailable after 120s; continuing" >&2
  '';
in
{
  config = mkMerge [
    {
      assertions = [
        {
          assertion = emptyAllowGroupsHosts == { };
          message = "server.proxy.virtualHosts: kanidm.allowGroups cannot be empty for: ${concatStringsSep ", " (attrNames emptyAllowGroupsHosts)}";
        }
        {
          assertion = invalidExtensionRefs == [ ];
          message = "server.proxy.virtualHosts: extension whitelist references nonexistent extensions: ${concatStringsSep ", " (unique invalidExtensionRefs)}";
        }
        {
          assertion = vhostsWithMultipleConsumers == [ ];
          message = "server.proxy.virtualHosts: vhosts have multiple extensions with consumesExtraConfig=true: ${
            concatStringsSep ", " (map (vh: vh._name) vhostsWithMultipleConsumers)
          }";
        }
        {
          assertion = vhostsWithKanidmMissingExt == [ ];
          message = "server.proxy.virtualHosts: vhost has kanidm enabled but extensions doesn't include kanidm: ${
            concatStringsSep ", " (map (vh: vh._name) vhostsWithKanidmMissingExt)
          }";
        }
        {
          assertion = vhostsWithKanidmExtDisabled == [ ];
          message = "server.proxy.virtualHosts: vhost has kanidm enabled but the kanidm extension is disabled: ${
            concatStringsSep ", " (map (vh: vh._name) vhostsWithKanidmExtDisabled)
          }";
        }
      ];
    }

    (mkIf (!isThisIOPrimaryHost) {
      server.network.openPortsForSources.${config.server.ioPrimaryHost}.tcp =
        cfg.virtualHosts
        |> attrValues
        |> map (vh: vh.ports)
        |> flatten
        |> unique;
    })

    (mkIf (config.security.acme.certs != { }) {
      systemd.services = mapAttrs' (
        name: _:
        nameValuePair "acme-order-renew-${name}" {
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          serviceConfig.ExecStartPre = mkBefore [ "${waitForDns}" ];
        }
      ) config.security.acme.certs;
    })

    (mkIf isThisIOPrimaryHost {
      services.caddy = {
        globalConfig = getGlobalConfigFromExtensions config;

        virtualHosts = collectAllAttrsFunc "server.proxy.virtualHosts" (
          virtualHosts: hostCfg:
          mapAttrs' (
            name: vh:
            let
              additionalPortAliases =
                vh.listenPorts
                |> lists.drop 1
                |> map (port: map (listenDomain: "${listenDomain}:${toString port}") ([ vh.baseUrl ] ++ vh.aliases))
                |> flatten;
              hostName = "${vh.baseUrl}:${toString (head vh.listenPorts)}";
            in
            nameValuePair hostName {
              inherit hostName;
              useACMEHost = if !vh.useAcmeCerts then null else vh.baseUrl;
              serverAliases = vh.aliases ++ additionalPortAliases;
              logFormat = ''
                output file ${config.services.caddy.logDir}/access-${
                  replaceStrings [ "/" " " ] [ "_" "_" ] hostName
                }.log {
                  mode 0640 # Group access for alloy to read logs.
                }
              '';
              extraConfig =
                let
                  resolvedExtraConfig = replaceLocalHost hostCfg.host.name vh.extraConfig;
                  vhWithResolvedExtra = vh // {
                    _resolvedExtraConfig = resolvedExtraConfig;
                  };
                  exts = getExtensionsForVhost name vhWithResolvedExtra hostCfg;
                  extResults = map (ext: {
                    name = ext._name;
                    output = ext.config name vhWithResolvedExtra hostCfg;
                    consumes = ext.consumesExtraConfig;
                  }) exts;
                  extOutputsStr = concatStringsSep "\n" (map (r: r.output) (filter (r: r.output != "") extResults));
                  anyConsumerWithOutput = any (r: r.consumes && r.output != "") extResults;
                in
                ''
                  import default
                  ${extOutputsStr}
                  ${if anyConsumerWithOutput then "" else resolvedExtraConfig}
                '';
            }
          ) virtualHosts
        );
      };

      security.acme.certs =
        config.services.caddy.virtualHosts
        |> attrValues
        |> filter (vh: vh.useACMEHost != null && hasSuffix ".${self.data.site.domain}" vh.useACMEHost)
        |> map (
          vh:
          nameValuePair vh.useACMEHost {
            extraDomainNames = filter (name: !(hasInfix ":" name)) vh.serverAliases;
          }
        )
        |> listToAttrs;

    })
  ];
}
