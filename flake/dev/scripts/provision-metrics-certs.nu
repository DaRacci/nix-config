#!/usr/bin/env nu

use std/log
use lib/common.nu *
use lib/flake.nu *
use lib/keepass.nu *
use lib/pki.nu *
use lib/provision.nu *
use lib/sops.nu *

const SERVICE = "secrets/metrics-tls"
const VAULT_ROOT_GROUP = "PKI"

# The pki2kdbx layout stores CAs under groups derived from their common names.
const VAULT_ROOT_ENTRY = "root/Fleet mTLS Root CA"
const VAULT_ROOT_COMMON_NAME = "Fleet mTLS Root CA"
const VAULT_INTERMEDIATE_ENTRY = "intermediate/metrics/Metrics Intermediate CA"
const VAULT_INTERMEDIATE_COMMON_NAME = "Metrics Intermediate CA"
const VAULT_CERT_ATTACHMENT = "cert.pem"
const VAULT_KEY_ATTACHMENT = "key.pem"

# Issue the shared Prometheus client certificate and a server certificate for every
# metrics-exporting host discovered from `flake.metricsProvisionPlan`.
#
# The root certificate and Metrics intermediate certificate/key are read from a KeePassXC vault.
# Newly issued leaves are merged back into the same vault through pki2kdbx.
def main [
  --vault: path # KeePassXC database holding the CA and receiving the issued leaves
  --vault-password-file: path # Vault password file; prompts when omitted
  --vault-key-file: path # KeePassXC key file for the vault
  --vault-no-password # Unlock the vault with a key file only
  --vault-root-group: string = $VAULT_ROOT_GROUP # Root group pki2kdbx merges entries into
  --root-entry: string = $VAULT_ROOT_ENTRY # Vault entry holding the Fleet root certificate
  --root-common-name: string = $VAULT_ROOT_COMMON_NAME # Expected common name of the Fleet root
  --intermediate-entry: string = $VAULT_INTERMEDIATE_ENTRY # Vault entry holding the Metrics intermediate
  --intermediate-common-name: string = $VAULT_INTERMEDIATE_COMMON_NAME # Expected common name of the intermediate
  --cert-attachment: string = $VAULT_CERT_ATTACHMENT # Vault attachment holding CA certificates
  --key-attachment: string = $VAULT_KEY_ATTACHMENT # Vault attachment holding the intermediate private key
  --output-dir: path # Repository root; defaults to GIT_ROOT
  --work-dir: path # Temporary key/CSR directory; a temporary directory is used by default
  --force # Overwrite existing metrics certificate files
  --dry-run # Print planned work without writing or encrypting files
] {
  let work = resolve-work-dir $work_dir --dry-run=$dry_run
  let output = if $output_dir == null { $env.GIT_ROOT } else { $output_dir | path expand }

  if $dry_run {
    log info $"Would use work directory ($work.path)"
  }

  try {
    if $vault == null {
      fail "--vault is required"
    }

    let plan = (flake-eval r#'flake.metricsProvisionPlan'# --json | from json)
    let credentials = vault-credentials $vault --password-file $vault_password_file --key-file $vault_key_file --no-password=$vault_no_password

    if $dry_run {
      let client_target = service-cert-dir $output $plan.client.host $SERVICE
      log info $"Would issue client certificate ($plan.client.commonName) in ($client_target) and merge it into the vault"
      for host in $plan.hosts {
        let target = service-cert-dir $output $host.name $SERVICE
        log info $"Would issue server certificate for ($host.name) in ($target) [exporters: ($host.exporters | str join ', ')] and merge it into the vault"
      }
    } else {
      let ca = read-ca $credentials $work.path $root_entry $root_common_name $intermediate_entry $intermediate_common_name $cert_attachment $key_attachment

      let client_leaf = (
        provision-leaf $output $work.path $plan.client.host $SERVICE "client" $ca.cert --ca-key-data $ca.key
          --issuer-cert $ca.cert
          --name "prometheus-metrics" --common-name $plan.client.commonName
          --san [ $"DNS:($plan.client.commonName)" ]
          --key-usage "critical,digitalSignature"
          --extended-key-usage "clientAuth"
          --serial-name "metrics-intermediate"
          --label $"Metrics client certificate on ($plan.client.host)"
          --force=$force
      )

      let server_leaves = $plan.hosts | each {|host|
        (
          provision-leaf $output $work.path $host.name $SERVICE "server" $ca.cert --ca-key-data $ca.key
            --issuer-cert $ca.cert
            --name $host.name --common-name $host.name
            --san ($host.sans | each {|san| $"DNS:($san)"})
            --key-usage "critical,digitalSignature,keyEncipherment"
            --extended-key-usage "serverAuth"
            --serial-name "metrics-intermediate"
            --label $"Metrics server certificate for ($host.name)"
            --force=$force
        )
      }

      let leaves = ([ $client_leaf ] ++ $server_leaves) | compact
      vault-import-leaves $credentials $work.path $leaves --root-group $vault_root_group
    }
  } catch {|err|
    release-work-dir $work
    fail $"Metrics certificate provisioning failed: ($err.msg)"
  }

  release-work-dir $work
}

# Export and validate the root and intermediate CA material from the vault.
def read-ca [
  credentials: record
  work: path
  root_entry: string
  root_common_name: string
  intermediate_entry: string
  intermediate_common_name: string
  cert_attachment: string
  key_attachment: string
] {
  let root = $work | path join "metrics-root.crt"
  vault-pem-attachment $credentials $root_entry $cert_attachment $root --label "CERTIFICATE"
  validate-ca-cert $root --common-name $root_common_name --self-signed

  let intermediate = vault-ca-pair $credentials $work $intermediate_entry --name "metrics-intermediate" --cert-attachment $cert_attachment --key-attachment $key_attachment
  validate-ca-cert $intermediate.cert --common-name $intermediate_common_name
  validate-key-pair $intermediate.cert --key-data $intermediate.key
  verify-leaf $intermediate.cert $root

  { root: $root, cert: $intermediate.cert, key: $intermediate.key }
}
