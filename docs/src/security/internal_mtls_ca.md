# Internal mTLS CA

## Purpose

`Fleet mTLS Root CA` is the trust anchor for private machine-to-machine TLS inside the fleet.
It is not a public CA, or a replacement for ACME certificates, or a general purpose CA and must not be added to the operating system trust store.

The root signs one intermediate per service.
Each service intermediate signs only that service's leaf certificates.
This keeps a compromised intermediate from minting certificates for another service.

## Trust hierarchy

```text
Fleet mTLS Root CA, offline, path length 1, valid for 10 years
├── SeaweedFS Intermediate CA, offline, path length 0, valid for 5 years
│   └── master, volume, filer, admin, client, worker leaves, valid for 2 years
├── Alloy Dynamic Capture Intermediate CA, offline, path length 0, valid for 5 years
│   ├── per-host capture API server leaves, valid for 2 years
│   └── alloy-capture-relay client leaf, valid for 2 years
├── DB Guardian Intermediate CA, offline, path length 0, valid for 5 years
│   ├── per-host guardian server leaves, valid for 2 years
│   └── db-guardian-coordinator client leaf, valid for 2 years
└── Metrics Intermediate CA, offline, path length 0, valid for 5 years
    ├── per-host metrics server leaves, valid for 2 years
    └── prometheus-metrics client leaf, valid for 2 years
```

The root and intermediates are CAs.
Leaf certificates are never CAs.

## Consumers

Keep the used domain aligned with `data.site.domain`.

| Consumer | Intermediate | Leaf profile | Trust store file |
| ------------------------------ | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| SeaweedFS gRPC and Caddy proxy | `SeaweedFS Intermediate CA` | `serverAuth` + `clientAuth`, SANs for `<service>.seaweedfs.${data.site.domain}` | `hosts/server/nixio/seaweedfs-tls/CA` |
| Alloy dynamic capture API | `Alloy Dynamic Capture Intermediate CA` | `serverAuth`, SANs for `<host>`, `<host>.localdomain`, `<host>.${data.site.domain}`, `<host>.${data.network.cluster.domain}`, `127.0.0.1` | `hosts/server/<host>/alloy/CA_CERT` |
| Alloy capture relay client | `Alloy Dynamic Capture Intermediate CA` | `clientAuth`, CN `alloy-capture-relay` | `hosts/server/nixmon/alloy/CA_CERT` |
| Metrics server endpoints (node, process, caddy, postgres, redis exporters) | `Metrics Intermediate CA` | `serverAuth`, SANs `<host>`, `<host>.localdomain`, `<host>.<cluster domain>` | `hosts/server/<host>/secrets/metrics-tls/CA_CERT` |
| Metrics client (Prometheus) | `Metrics Intermediate CA` | `clientAuth`, CN `prometheus-metrics` | `hosts/server/nixmon/secrets/metrics-tls/CA_CERT` |
| Service Guardian server | `DB Guardian Intermediate CA` | `serverAuth`, SANs for `<host>`, `<host>.localdomain`, and `<host>.${data.network.cluster.domain}` | `hosts/server/<host>/service-guardian-tls/CA_CERT` |
| Service Guardian coordinator client | `DB Guardian Intermediate CA` | `clientAuth`, CN `db-guardian-coordinator` | `hosts/server/<database primary>/service-guardian-tls/CA_CERT` |

Service-specific leaf details live in:

- [Server Monitoring](../components/server_monitoring.md#alloy-leaf-certificates)
- [SeaweedFS](../modules/nixos/server/storage/seaweedfs.md#tls-trust-chain)

## Key custody

- Root private key: offline only, used only to sign or rotate service intermediates.
- Intermediate private keys: offline only, used only to sign that service's leaves.
- Leaf private keys: stored in SOPS for the consuming service.
- Root and intermediate certificates are public and may be distributed.

The provisioning helpers stream CA private keys read from the vault into memory and pass them to OpenSSL on standard input; they never write those keys to the work directory.

If an intermediate key is compromised, rotate that intermediate and reissue its leaves.
The other service and the root remain unaffected.

## Secret layout

TLS material is stored as binary SOPS files, not inline YAML values.
`sops.secrets` declarations point at these files with `format = "binary"`.

| Purpose | Path |
| ------------------------ | ------------------------------------------------------------- |
| SeaweedFS trust bundle | `hosts/server/nixio/seaweedfs-tls/CA` |
| SeaweedFS leaf chain | `hosts/server/nixio/seaweedfs-tls/<SERVICE>_CRT` |
| SeaweedFS leaf key | `hosts/server/nixio/seaweedfs-tls/<SERVICE>_KEY` |
| Alloy trust root | `hosts/server/<host>/alloy/CA_CERT` |
| Alloy server chain | `hosts/server/<host>/alloy/SERVER_CERT` |
| Alloy server key | `hosts/server/<host>/alloy/SERVER_KEY` |
| Alloy client chain | `hosts/server/nixmon/alloy/CLIENT_CERT` |
| Alloy client key | `hosts/server/nixmon/alloy/CLIENT_KEY` |
| Metrics server trust file | `hosts/server/<host>/secrets/metrics-tls/CA_CERT` |
| Metrics server chain | `hosts/server/<host>/secrets/metrics-tls/SERVER_CERT` |
| Metrics server key | `hosts/server/<host>/secrets/metrics-tls/SERVER_KEY` |
| Metrics client chain | `hosts/server/nixmon/secrets/metrics-tls/CLIENT_CERT` |
| Metrics client key | `hosts/server/nixmon/secrets/metrics-tls/CLIENT_KEY` |
| Service Guardian trust file | `hosts/server/<host>/service-guardian-tls/CA_CERT` |
| Service Guardian server chain | `hosts/server/<host>/service-guardian-tls/SERVER_CERT` |
| Service Guardian server key | `hosts/server/<host>/service-guardian-tls/SERVER_KEY` |
| Service Guardian client chain | `hosts/server/<database primary>/service-guardian-tls/CLIENT_CERT` |
| Service Guardian client key | `hosts/server/<database primary>/service-guardian-tls/CLIENT_KEY` |

The service intermediate is not a trust anchor, and relying parties receive the intermediate from the peer's certificate chain.
The Service Guardian is the exception: its `CA_CERT` holds the intermediate certificate rather than the root.
Trusting the root there would accept a leaf minted by any other service intermediate, and the guardian authorises by client common name, so an Alloy intermediate key could then mint `CN=db-guardian-coordinator` and drive every guardian.
Pinning the intermediate is what makes the separate CA meaningful; the guardian's Rust TLS stack uses it as the only trust anchor and rejects a chain that does not terminate at it.

## Issuing certificates

Service Guardian leaves are issued by `provision-service-guardian-certs`, which reads the Service Guardian intermediate from a KeePassXC vault.
See [Service Guardian](../components/service_guardian.md#provisioning-certificates) for the helper and the following procedure for the certificate profiles it implements.

SeaweedFS leaves are issued by `provision-seaweedfs-certs`, which reads the SeaweedFS intermediate from the vault.
See [SeaweedFS](../modules/nixos/server/storage/seaweedfs.md#provisioning-certificates) for the profiles it implements.

Metrics leaves are issued by `provision-metrics-certs` after creating the `Metrics Intermediate CA` with `provision-intermediate-ca --prefix metrics`.
The helper reads `flake.metricsProvisionPlan`, issues a server leaf per host and the shared `prometheus-metrics` client leaf,
and writes the encrypted files for each host.
Both sides pin the `Metrics Intermediate CA` certificate in `CA_CERT`.

Create the root once:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out root.key
openssl req -x509 -new -key root.key -sha256 -days 3650 \
  -subj "/CN=Fleet mTLS Root CA" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:1" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -out root.crt
```

Create a service intermediate with the provisioning helper:

```bash
provision-intermediate-ca --vault pki.kdbx --vault-password-file vault-pass \
  --prefix "<service>"
```

The helper appends ` Intermediate CA` to the prefix.
It reads the root certificate and key from `root/Fleet mTLS Root CA`, issues a five-year intermediate
with `pathlen:0` and `keyCertSign,cRLSign`, verifies it against the root,
and merges it into the vault under `intermediate/<slug>/<common name>` with `cert.pem` and `key.pem` attachments.
The root private key is streamed into memory for signing and is not written to the work directory.
Use `--vault-group` for an explicit destination group, and `--days`, `--path-length`, or `--key-bits` to change the profile.

Create a service intermediate manually with the equivalent steps:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out <service>-intermediate.key
openssl req -new -key <service>-intermediate.key \
  -subj "/CN=<service> Intermediate CA" -out <service>-intermediate.csr
openssl x509 -req -in <service>-intermediate.csr \
  -CA root.crt -CAkey root.key -CAcreateserial \
  -days 1825 -sha256 -out <service>-intermediate.crt -extensions v3 \
  -extfile <(printf '[v3]\nbasicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\n')
```

Create a leaf with the service intermediate, then build the chain:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out <leaf>.key
openssl req -new -key <leaf>.key -subj "/CN=<common-name>" -out <leaf>.csr
openssl x509 -req -in <leaf>.csr \
  -CA <service>-intermediate.crt -CAkey <service>-intermediate.key -CAcreateserial \
  -days 730 -sha256 -out <leaf>.crt -extensions v3 \
  -extfile <(printf '[v3]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=<eku>\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\nsubjectAltName=<sans>\n')

cat <leaf>.crt <service>-intermediate.crt > <leaf>-chain.crt
```

Write a chain or trust bundle to its target file, then encrypt it in place:

```bash
mkdir -p hosts/server/<host>/alloy
cp <leaf>-chain.crt hosts/server/<host>/alloy/SERVER_CERT
sops encrypt --input-type binary --in-place hosts/server/<host>/alloy/SERVER_CERT
```

`sops` uses the target path to select the `.sops.yaml` recipients.
The encrypted file is a SOPS JSON envelope; `format = "binary"` makes sops-nix decrypt it back to the original PEM.

## Rotation

- **Leaf renewal:** sign with the current service intermediate.
  No trust-store change is needed.
- **Intermediate rotation:** sign a new intermediate with the root, reissue that service's leaves, and deploy the new chains.
  The trust store stays on the root, except for the Service Guardian, whose trust file is the intermediate itself and must be replaced at the same time.
- **Root rotation:** add the new root to the trust bundle, reissue all intermediates and leaves, deploy them, then remove the old root.
- **Revocation:** neither the Alloy API, the SeaweedFS/Caddy path nor the Service Guardian checks CRLs or OCSP.
  A leaked leaf certificate stays usable until it expires, or until its issuing intermediate is rotated and the service leaves are reissued.
  Per-leaf revocation would require adding CRL/OCSP support or using short-lived leaves.

## Verification

Verify a leaf against the root and intermediate:

```bash
openssl verify -CAfile root.crt -untrusted <service>-intermediate.crt <leaf>.crt
```

Verify a live mTLS peer:

```bash
openssl s_client -connect <host>:<port> \
  -CAfile root.crt -cert <client-chain>.crt -key <client>.key \
  -verify_hostname <host>
```

Verify a live guardian, whose trust file is the intermediate rather than the root:

```bash
openssl s_client -connect <host>:9876 \
  -CAfile guardian-intermediate.crt -cert CLIENT_CERT -key CLIENT_KEY \
  -verify_hostname <host> -partial_chain -verify_return_error
```

`-partial_chain` is required here.
Without it, a healthy guardian reports `Verify return code: 2 (unable to get issuer certificate)`, because the trust file is an intermediate and the check insists on reaching a self-signed root.
`-verify_return_error` turns a failed verification into a failed check instead of a warning followed by a successful handshake.

## Trust store policy

Do not install this CA with `security.pki` or any other OS-wide trust store.
Adding the CA to the OS trust store would let any process trust certificates signed by this CA for any hostname, which is broader than these services need.
