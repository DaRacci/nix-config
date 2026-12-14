#!/usr/bin/env bash
set -euo pipefail

state="${XDG_STATE_HOME:-$HOME/.local/state}/on-demand"
manifest="$state/apps.json"
applications="$HOME/.local/share/applications"
icons="$HOME/.local/share/icons/on-demand"

progress_pid=""
progress_fifo=""
progress_fd_open=0

die() {
  printf 'on-demand: %s\n' "$*" >&2
  exit 1
}

need_manifest() {
  [ -f "$manifest" ] || die "missing manifest: $manifest"
}

ensure_dirs() {
  mkdir -p \
    "$state/profiles" \
    "$state/last-used" \
    "$state/logs" \
    "$state/locks" \
    "$state/icons" \
    "$applications" \
    "$icons"
}

app_json() {
  local name="$1"
  jq -ce --arg n "$name" '.apps[$n]' "$manifest" 2>/dev/null ||
    die "app '$name' is not declared in $manifest"
}

remove_profile() {
  local name="$1"
  local profile="$state/profiles/$name/profile"

  [ -e "$profile" ] || return 0

  nix profile remove --profile "$profile" '.*' >/dev/null 2>&1 || true
  nix profile wipe-history --profile "$profile" >/dev/null 2>&1 || true
}

ensure_rev() {
  local rev="$1"
  local current

  current="$(cat "$state/rev" 2>/dev/null || true)"
  [ "$current" = "$rev" ] && return 0

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    remove_profile "$name"
  done < <(jq -r '.apps | keys[]' "$manifest")

  printf '%s\n' "$rev" >"$state/rev"
}

start_progress() {
  local title="$1" text="$2"

  command -v zenity >/dev/null 2>&1 || return 0
  if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
    return 0
  fi

  progress_fifo="$state/progress.$$"
  rm -f "$progress_fifo"
  mkfifo "$progress_fifo"

  zenity --progress --pulsate --no-cancel \
    --title="$title" \
    --text="$text" \
    <"$progress_fifo" 2>/dev/null &

  progress_pid=$!
  exec 8<>"$progress_fifo"
  progress_fd_open=1
}

progress_msg() {
  if [ "$progress_fd_open" = 1 ]; then
    printf '#%s\n' "$1" >&8 2>/dev/null || true
  fi
}

stop_progress() {
  if [ "$progress_fd_open" = 1 ]; then
    exec 8>&- 2>/dev/null || true
    progress_fd_open=0
  fi

  if [ -n "$progress_pid" ]; then
    kill "$progress_pid" 2>/dev/null || true
    wait "$progress_pid" 2>/dev/null || true
    progress_pid=""
  fi

  if [ -n "$progress_fifo" ]; then
    rm -f "$progress_fifo"
    progress_fifo=""
  fi
}

trap stop_progress EXIT

desktop_field() {
  local file="$1" key="$2"

  gawk -v key="$key" '
    /^\[Desktop Entry\]$/ { main = 1; next }
    /^\[/ { main = 0 }
    main && index($0, key "=") == 1 {
      sub("^" key "=", "")
      print
      exit
    }
  ' "$file"
}

exec_program() {
  local line="$1"
  local -a parts
  local i=0

  read -r -a parts <<<"$line"
  if [ "${#parts[@]}" -eq 0 ]; then
    return 0
  fi

  if [ "${parts[0]}" = "env" ]; then
    i=1
    while [ "$i" -lt "${#parts[@]}" ] && [[ "${parts[$i]}" == *=* ]]; do
      i=$((i + 1))
    done
  fi

  if [ "$i" -lt "${#parts[@]}" ]; then
    printf '%s\n' "${parts[$i]##*/}"
  fi

  return 0
}

find_desktop() {
  local name="$1" profile="$2" app="$3"
  local desired binary pname display candidate
  local exec_line try_line icon_line name_line nodisplay hidden terminal
  local exec_prog try_prog base stem stem_lc exec_lc try_lc icon_lc name_lc
  local pname_lc binary_lc display_lc score best="" best_score=-1

  binary="$(jq -r '.binary // ""' <<<"$app")"
  pname="$(jq -r '.pname // ""' <<<"$app")"
  display="$(jq -r '.displayName // ""' <<<"$app")"

  while IFS= read -r desired; do
    [ -n "$desired" ] || continue
    if [ -f "$profile/share/applications/$desired" ]; then
      printf '%s\n' "$profile/share/applications/$desired"
      return 0
    fi
  done < <(jq -r '(.desktopFile // empty), (.desktopFiles // [] | .[])' <<<"$app")

  pname_lc="${pname,,}"
  binary_lc="${binary,,}"
  display_lc="${display,,}"

  for candidate in "$profile"/share/applications/*.desktop; do
    [ -e "$candidate" ] || continue

    exec_line="$(desktop_field "$candidate" Exec)"
    try_line="$(desktop_field "$candidate" TryExec)"
    icon_line="$(desktop_field "$candidate" Icon)"
    name_line="$(desktop_field "$candidate" Name)"
    nodisplay="$(desktop_field "$candidate" NoDisplay)"
    hidden="$(desktop_field "$candidate" Hidden)"
    terminal="$(desktop_field "$candidate" Terminal)"

    exec_prog="$(exec_program "$exec_line")"
    try_prog="$(exec_program "$try_line")"
    base="${candidate##*/}"
    stem="${base%.desktop}"
    stem_lc="${stem,,}"
    exec_lc="${exec_prog,,}"
    try_lc="${try_prog,,}"
    icon_lc="${icon_line##*/}"
    icon_lc="${icon_lc,,}"
    name_lc="${name_line,,}"
    score=0

    if [ -n "$exec_lc" ] && [ "$exec_lc" = "$binary_lc" ]; then
      score=$((score + 100))
    fi

    if [ -n "$try_lc" ] && [ "$try_lc" = "$binary_lc" ]; then
      score=$((score + 90))
    fi

    if [ -n "$exec_lc" ] && [ "$exec_lc" = "$pname_lc" ]; then
      score=$((score + 40))
    fi

    if [ "$stem_lc" = "$binary_lc" ]; then
      score=$((score + 70))
    fi

    if [ "$stem_lc" = "$pname_lc" ]; then
      score=$((score + 60))
    fi

    if [ -n "$pname_lc" ]; then
      case "$stem_lc" in
      *"$pname_lc"*) score=$((score + 30)) ;;
      esac
    fi

    if [ -n "$binary_lc" ]; then
      case "$stem_lc" in
      *"$binary_lc"*) score=$((score + 20)) ;;
      esac
    fi

    if [ -n "$name_lc" ] && [ "$name_lc" = "$display_lc" ]; then
      score=$((score + 40))
    fi

    if [ -n "$name_lc" ] && [ "$name_lc" = "$pname_lc" ]; then
      score=$((score + 30))
    fi

    if [ -n "$name_lc" ] && [ -n "$pname_lc" ]; then
      case "$name_lc" in
      *"$pname_lc"*) score=$((score + 10)) ;;
      esac
    fi

    if [ -n "$icon_lc" ] && { [ "$icon_lc" = "$pname_lc" ] || [ "$icon_lc" = "$binary_lc" ]; }; then
      score=$((score + 20))
    fi

    if [ "${nodisplay,,}" = "true" ]; then
      score=$((score - 100))
    fi

    if [ "${hidden,,}" = "true" ]; then
      score=$((score - 100))
    fi

    if [ "${terminal,,}" = "true" ]; then
      score=$((score - 10))
    fi

    if [ "$score" -gt "$best_score" ]; then
      best="$candidate"
      best_score="$score"
    fi
  done

  if [ -n "$best" ]; then
    printf '%s\n' "$best"
  fi

  return 0
}

find_icon() {
  local profile="$1" src="$2" name="$3" fallback="$4"
  local icon_value icon_name found ext dest

  icon_value="$(sed -n 's/^Icon=//p' "$src" | head -n1)"

  if [ -n "$icon_value" ] && [ "${icon_value#/}" != "$icon_value" ]; then
    if [ -f "$icon_value" ]; then
      ext="${icon_value##*.}"
      dest="$icons/$name.$ext"
      cp -Lf "$icon_value" "$dest"
      printf '%s\n' "$dest"
      return 0
    fi
  elif [ -n "$icon_value" ]; then
    icon_name="${icon_value##*/}"
    found="$(find -L "$profile/share/icons" -type f \
      \( -name "$icon_name" -o -name "$icon_name.svg" -o -name "$icon_name.png" -o -name "$icon_name.xpm" \) \
      2>/dev/null | sort | head -n1)"

    if [ -n "$found" ]; then
      ext="${found##*.}"
      dest="$icons/$name.$ext"
      cp -Lf "$found" "$dest"
      printf '%s\n' "$dest"
      return 0
    fi
  fi

  printf '%s\n' "${fallback:-application-x-executable}"
}

install_desktop() {
  local name="$1" app="$2" profile="$3" rev="$4" run_cmd="$5"
  local src icon dest tmp

  src="$(find_desktop "$name" "$profile" "$app")"

  if [ -z "$src" ]; then
    printf 'on-demand: no desktop file for %s\n' "$name" >&2
    return 0
  fi

  icon="$(find_icon "$profile" "$src" "$name" "$(jq -r '.fallbackIcon // "application-x-executable"' <<<"$app")")"
  dest="$applications/on-demand-$name.desktop"
  tmp="$state/desktop.$name.tmp"

  gawk \
    -v run="$run_cmd run $name" \
    -v tryexec="$run_cmd run $name" \
    -v icon="$icon" \
    -v rev="$rev" \
    '
    function rewrite_exec(line,   n, a, i, out, prefix) {
      sub(/^Exec=/, "", line)
      n = split(line, a, " ")
      i = 1
      prefix = ""

      if (a[1] == "env") {
        prefix = "env"
        i = 2
        while (i <= n && a[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) {
          prefix = prefix " " a[i]
          i++
        }
      }

      if (i <= n) {
        i++
      }

      out = (prefix == "" ? run : prefix " " run)
      for (; i <= n; i++) {
        out = out " " a[i]
      }
      return "Exec=" out
    }

    function emit_defaults() {
      if (!exec_seen) {
        print "Exec=" run
        exec_seen = 1
      }
      if (!tryexec_seen) {
        print "TryExec=" tryexec
        tryexec_seen = 1
      }
      if (!icon_seen) {
        print "Icon=" icon
        icon_seen = 1
      }
      if (!markers) {
        print "X-OnDemand-Actual=true"
        print "X-OnDemand-Rev=" rev
        markers = 1
      }
    }

    BEGIN {
      in_main = 0
      exec_seen = 0
      tryexec_seen = 0
      icon_seen = 0
      markers = 0
    }

    /^\[Desktop Entry\]$/ {
      in_main = 1
      print
      next
    }

    /^\[/ {
      if (in_main) {
        emit_defaults()
        in_main = 0
      }
      print
      next
    }

    /^Exec=/ {
      print rewrite_exec($0)
      if (in_main) {
        exec_seen = 1
      }
      next
    }

    /^TryExec=/ {
      if (in_main) {
        print "TryExec=" tryexec
        tryexec_seen = 1
      } else {
        print
      }
      next
    }

    /^Icon=/ {
      if (in_main) {
        print "Icon=" icon
        icon_seen = 1
      } else {
        print
      }
      next
    }

    /^DBusActivatable=/ {
      if (in_main) {
        print "DBusActivatable=false"
      } else {
        print
      }
      next
    }

    /^NoDisplay=/ {
      if (in_main) {
        print "NoDisplay=false"
      } else {
        print
      }
      next
    }

    /^Hidden=/ {
      if (in_main) {
        print "Hidden=false"
      } else {
        print
      }
      next
    }

    /^OnlyShowIn=/ || /^NotShowIn=/ {
      if (in_main) {
        next
      }
      print
      next
    }

    {
      print
    }

    END {
      if (in_main) {
        emit_defaults()
      }
    }
    ' "$src" >"$tmp"

  mv "$tmp" "$dest"
}

write_stub() {
  local name="$1" app="$2" rev="$3" run_cmd="$4"
  local dest="$applications/on-demand-$name.desktop"
  local actual_rev display comment categories fallback

  if [ -f "$dest" ] && grep -q '^X-OnDemand-Actual=true' "$dest" 2>/dev/null; then
    actual_rev="$(sed -n 's/^X-OnDemand-Rev=//p' "$dest" | head -n1)"
    [ "$actual_rev" = "$rev" ] && return 0
  fi

  display="$(jq -r '.displayName' <<<"$app")"
  comment="$(jq -r '.comment' <<<"$app")"
  categories="$(jq -r '.categories // ["Utility"] | join(";")' <<<"$app")"
  fallback="$(jq -r '.fallbackIcon // "application-x-executable"' <<<"$app")"

  cat >"$dest" <<EOF
[Desktop Entry]
Type=Application
Name=$display (On Demand)
Comment=$comment Installs on first launch.
Exec=$run_cmd run $name
Icon=$fallback
Terminal=false
Categories=$categories;
StartupNotify=true
X-OnDemand-Actual=false
X-OnDemand-Rev=$rev
EOF
}

sync_apps() {
  need_manifest
  ensure_dirs

  exec 7>"$state/locks/global.lock"
  flock 7

  local rev run_cmd name app
  rev="$(jq -r '.rev' "$manifest")"
  run_cmd="$(jq -r '.run' "$manifest")"

  ensure_rev "$rev"

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    app="$(app_json "$name")"
    write_stub "$name" "$app" "$rev" "$run_cmd"
  done < <(jq -r '.apps | keys[]' "$manifest")

  local current dest profile stale
  current=" $(jq -r '.apps | keys[]' "$manifest" | tr '\n' ' ') "

  for dest in "$applications"/on-demand-*.desktop; do
    [ -e "$dest" ] || continue
    stale="${dest##*/on-demand-}"
    stale="${stale%.desktop}"

    case "$current" in
    *" $stale "*) ;;
    *) rm -f "$dest" ;;
    esac
  done

  for profile in "$state"/profiles/*; do
    [ -d "$profile" ] || continue
    stale="${profile##*/}"

    case "$current" in
    *" $stale "*) ;;
    *)
      remove_profile "$stale"
      rm -rf "$profile"
      ;;
    esac
  done

  flock -u 7
}

cleanup_apps() {
  need_manifest
  ensure_dirs

  exec 7>"$state/locks/global.lock"
  flock 7

  local retention name app profile last binary display
  retention="$(jq -r '.retentionDays // 7' "$manifest")"

  while IFS= read -r name; do
    [ -n "$name" ] || continue

    profile="$state/profiles/$name/profile"
    last="$state/last-used/$name"

    [ -e "$profile" ] || continue

    if [ ! -e "$last" ]; then
      touch "$last"
      continue
    fi

    if find "$last" -mtime +"$retention" -print -quit | grep -q .; then
      app="$(app_json "$name")"
      binary="$(jq -r '.binary' <<<"$app")"
      display="$(jq -r '.displayName' <<<"$app")"

      if [ -n "$binary" ] && pgrep -f "$profile/bin/$binary" >/dev/null 2>&1; then
        touch "$last"
        continue
      fi

      remove_profile "$name"
      rm -f "$last"
      notify-send "On-demand app offloaded" "$display unused for ${retention} days" || true
    fi
  done < <(jq -r '.apps | keys[]' "$manifest")

  flock -u 7
}

run_app() {
  need_manifest
  ensure_dirs

  local name="${1:-}"
  [ -n "$name" ] || die "usage: on-demand run <name>"
  shift || true

  local app rev run_cmd installable binary profile log display
  app="$(app_json "$name")"
  rev="$(jq -r '.rev' "$manifest")"
  run_cmd="$(jq -r '.run' "$manifest")"
  installable="$(jq -r '.installable' <<<"$app")"
  binary="$(jq -r '.binary' <<<"$app")"
  display="$(jq -r '.displayName' <<<"$app")"
  profile="$state/profiles/$name/profile"
  log="$state/logs/$name.log"

  mkdir -p "$state/profiles/$name"

  exec 7>"$state/locks/global.lock"
  flock 7
  ensure_rev "$rev"
  flock -u 7
  exec 7>&-

  exec 9>"$state/locks/$name.lock"
  flock 9

  if [ ! -x "$profile/bin/$binary" ]; then
    if [ -e "$profile" ]; then
      remove_profile "$name"
    fi

    : >"$log"

    start_progress "On-Demand Install: $display" "Resolving $display..."
    progress_msg "Downloading and building $display..."

    if ! nix profile install --profile "$profile" "$installable" >>"$log" 2>&1; then
      progress_msg "Install failed."
      stop_progress

      if command -v zenity >/dev/null 2>&1 &&
        { [ -n "${WAYLAND_DISPLAY:-}" ] || [ -n "${DISPLAY:-}" ]; }; then
        zenity --error \
          --title="On-Demand Error: $display" \
          --text="$(tail -n 25 "$log")" || true
      else
        tail -n 25 "$log" >&2 || true
      fi

      exit 1
    fi

    progress_msg "Installing desktop entry..."
  fi

  install_desktop "$name" "$app" "$profile" "$rev" "$run_cmd" || {
    printf 'on-demand: failed to install desktop entry for %s\n' "$name" >&2
  }

  progress_msg "Starting $display..."
  stop_progress

  [ -x "$profile/bin/$binary" ] ||
    die "installed $name but '$binary' is missing from $profile/bin"

  touch "$state/last-used/$name"

  flock -u 9
  exec 9>&-

  exec "$profile/bin/$binary" "$@"
}

list_apps() {
  need_manifest
  jq -r '.apps | to_entries[] | "\(.key)\t\(.value.displayName)"' "$manifest"
}

case "${1:-}" in
run)
  shift || true
  run_app "$@"
  ;;
sync)
  sync_apps
  ;;
cleanup)
  cleanup_apps
  ;;
list)
  list_apps
  ;;
*)
  die "usage: on-demand {run <name>|sync|cleanup|list}"
  ;;
esac
