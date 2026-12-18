# Server Identity - Kanidm Identity Provider

## Purpose

The identity module runs Kanidm as the cluster's central identity provider.
It owns the identity domain, TLS certificate issuance, startup provisioning of groups and OAuth2 clients,
and the public proxy virtual host through which users reach Kanidm.
Every other service that authenticates against Kanidm resolves the identity domain from this module's
configuration on the Identity Coordinator, so changing `server.identity.domain` there updates all consumers.

## Entry Point

- **Main file**: [`modules/nixos/server/identity/default.nix`](../../../../../modules/nixos/server/identity/default.nix)
- **Host configuration**: [`hosts/server/nixauth/default.nix`](../../../../../hosts/server/nixauth/default.nix)

### Options

{{#include ../../../../generated/server-identity-options.md}}

## Architecture / Services / Scope

- **Kanidm server**: enables `services.kanidm.server` with the secret-provisioning patched package,
  using `server.identity.domain` as both the Kanidm domain and origin.
- **TLS**: an ACME certificate for `tlsCertificateDomain` is issued via the Cloudflare DNS challenge and served by Kanidm directly.
  The Kanidm unit starts after the ACME order unit and reloads on renewal.
- **Provisioning**: groups, persons from the provisioning JSON file, and OAuth2 clients are provisioned on startup by `services.kanidm.provision`.
  The provisioning endpoint is `https://<tlsCertificateDomain>:<bindPort>` with certificate verification enabled.
  A local hosts entry maps the certificate domain to the listener derived from `bindAddress`, so provisioning reaches the selected listener directly.
- **Proxy exposure**: the Kanidm virtual host name is derived from `server.identity.domain` by stripping
  the site-domain suffix, so the default domain exposes the `auth` virtual host.
  The IO Coordinator proxies to Kanidm over HTTPS using the certificate domain as the TLS server name.
- **Trusted proxy**: Kanidm trusts `X-Forwarded-For` only from the IO Coordinator's cluster address,
  and the Kanidm bind port is opened only to that address through the virtual host's `ports` declaration.
- **Identity domain resolution**: consumers on other hosts resolve the domain configured on the Identity Coordinator rather than reconstructing it,
- with the local `server.identity.domain` as fallback.

### Coordinator References

- **Identity Coordinator**: runs this module and owns the identity domain.
- **IO Coordinator**: terminates public traffic, proxies to Kanidm, and is the only trusted `X-Forwarded-For` source.

## Secrets

The module consumes credentials declared by the host configuration.
The ACME defaults reference the three Cloudflare credentials directly:

| Secret key                  | Purpose                          |
| --------------------------- | -------------------------------- |
| `CLOUDFLARE/EMAIL`          | ACME DNS challenge account email |
| `CLOUDFLARE/ZONE_API_TOKEN` | ACME DNS challenge zone token    |
| `CLOUDFLARE/DNS_API_TOKEN`  | ACME DNS challenge API token     |

These live in the Identity Coordinator's own secrets file, encrypted for its host key.
Kanidm admin and IDM admin passwords, the provisioning JSON, and per-client OAuth2 basic secrets are
passed to the module by path and loaded into the Kanidm unit as credentials.

## Operational Notes / Assumptions

- `server.identity.domain` must be a subdomain of the site domain.
  Domains outside it fail an assertion because they require separate proxy configuration.
- Password files given to the module are re-applied on every Kanidm start during provisioning,
  so rotating a secret takes effect on the next restart without extra steps.
- The ACME certificate is group-readable by `kanidm` so the service can serve it.
- Keep the Cloudflare credentials in the host's own SOPS file.
  Pointing them at another host's secrets file would either break decryption or grant this host access to secrets it does not need.

## References

- [Identity Coordinator](../../../hosts/server/nixauth.md)
- [IO Coordinator](../../../hosts/server/nixio.md)
- [Server Proxy](proxy.md)
- [Kanidm Server Documentation](https://kanidm.github.io/kanidm/master/server.html)
