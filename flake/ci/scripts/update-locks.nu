#!/usr/bin/env nu

use std/log

# Resolve a path argument against a base directory.
def resolve [base: string, p: string] {
  if ($p | str starts-with "/") {
    $p
  } else {
    $base | path join $p | path expand
  }
}

# Return the node key that a lock's root input points at, or null.
def root-input-node [lock: record, name: string] {
  let key = ($lock.nodes.root.inputs | get -o $name)
  if $key == null {
    null
  } else if (($key | describe) | str starts-with "list") {
    $key | last
  } else {
    $key
  }
}

# Read the revision a lock pins for one root input.
def pinned-rev [lock: record, name: string] {
  let key = (root-input-node $lock $name)
  if $key == null {
    null
  } else {
    $lock.nodes | get -o $key | get -o locked | get -o rev
  }
}

# Summary flag for nix's commit, with <flake> expanded. Empty when no message was given,
# which leaves nix to write its default "<path>: Update" summary.
def summary-args [msg: any, lock_rel: string] {
  if $msg == null {
    []
  } else {
    [ "--commit-lockfile-summary" ($msg | str replace "<flake>" $lock_rel) ]
  }
}

# Update every flake.lock while pinning nixpkgs to one revision across all of locks.
def main [
  --commit-message: string, # Summary for each commit; <flake> is replaced with the lock path.
  --root: string = ".", # Flake whose nixpkgs pin is authoritative; relative to the repo root or absolute.
  --rev: string, # Pin to this revision instead of the root flake's current pin.
  ...flake_dirs: string # Flake directories to update; relative to the repository root. Omit to discover every flake.lock.
] {
  let ROOT_DIR = git rev-parse --show-toplevel | str trim
  let HEAD_COMMIT = git rev-parse HEAD | str trim
  let root_abs = (resolve $ROOT_DIR $root)

  # Explicit targets when given, otherwise every tracked flake.lock in the repository.
  let rels = if (($flake_dirs | length) == 0) {
    git ls-files
    | lines
    | where {|p| ($p | path basename) == "flake.lock" }
    | each {|p|
        let d = ($p | str replace --regex '/?flake\.lock$' '')
        if $d == "" { "." } else { $d }
      }
    | uniq
  } else {
    $flake_dirs | uniq
  }

  if (($rels | length) == 0) {
    log warning "No flake directories found to update. Exiting."
    exit
  }

  let targets = ($rels | each {|d| { rel: $d, abs: (resolve $ROOT_DIR $d) } })
  # Root must go first, as its pin is resolved after it has been updated.
  let ordered = ($targets | sort-by {|t| if $t.abs == $root_abs { 0 } else { 1 } })

  log info $"Updating ($targets | length) flake directories: ($rels | str join ', ')"

  try {
    # Root first: it moves the pin every other lock follows. nix commits each lock, so the
    # commit body lists every input change; a failed run is rolled back below.
    for t in ($ordered | where {|t| $t.abs == $root_abs }) {
      if not ($t.abs | path exists) {
        error make { msg: $"Flake directory ($t.rel) does not exist." }
      }

      cd $t.abs
      log info $"nix flake update in ($t.rel)"
      let lock_rel = if $t.rel == "." { "flake.lock" } else { ($t.rel | path join "flake.lock") }
      let sargs = (summary-args $commit_message $lock_rel)
      try {
        ^nix flake update --commit-lock-file ...$sargs
      } catch {|err|
        cd $ROOT_DIR
        error make { msg: $"Failed to update ($t.rel): ($err.msg)" }
      }
      cd $ROOT_DIR
    }

    # The root flake's pin is the single decision every other lock follows.
    let root_lock_path = ($root_abs | path join "flake.lock")
    if not ($root_lock_path | path exists) {
      error make { msg: $"Root flake ($root) has no flake.lock." }
    }
    let root_lock = (open $root_lock_path | from json)
    let root_rev = (pinned-rev $root_lock "nixpkgs")
    if $root_rev == null {
      error make { msg: $"Root flake ($root) has no nixpkgs input; pass --rev to pin explicitly." }
    }
    let pin_rev = if $rev == null { $root_rev } else { $rev }
    log info $"Pinning nixpkgs to ($pin_rev)"

    # Everything else updates and pins in one call, so nix's commit body covers both.
    for t in ($ordered | where {|t| $t.abs != $root_abs }) {
      if not ($t.abs | path exists) {
        error make { msg: $"Flake directory ($t.rel) does not exist." }
      }

      cd $t.abs
      log info $"nix flake update in ($t.rel)"
      let lock_rel = $t.rel | path join "flake.lock"
      let sargs = (summary-args $commit_message $lock_rel)
      try {
        ^nix flake update --commit-lock-file ...$sargs --override-input nixpkgs $"github:nixos/nixpkgs/($pin_rev)"
      } catch {|err|
        cd $ROOT_DIR
        error make { msg: $"Failed to update ($t.rel): ($err.msg)" }
      }
      cd $ROOT_DIR
    }

    let pins = ($targets | each {|t|
      let lock = (open ($t.abs | path join "flake.lock") | from json)
      { dir: $t.rel, rev: (pinned-rev $lock "nixpkgs" | default "unknown") }
    })
    let wrong = ($pins | where {|p| $p.rev != $pin_rev })
    if (($wrong | length) > 0) {
      print ($wrong | table)
      error make { msg: $"($wrong | length) lock\(s) do not pin ($pin_rev)" }
    }
    log info $"All ($pins | length) locks pin nixpkgs ($pin_rev)"

    let NEW_HEAD_COMMIT = git rev-parse HEAD | str trim
    if $HEAD_COMMIT == $NEW_HEAD_COMMIT {
      log info "No updates to flake.lock files were made."
    }
  } catch {|err|
    cd $ROOT_DIR
    git reset --quiet --mixed $HEAD_COMMIT
    log warning $"Rolled back to ($HEAD_COMMIT)"
    error make { msg: $err.msg }
  }
}
