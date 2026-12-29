#!/usr/bin/env bash
# cosmic-shortcuts-sync.sh
# Export COSMIC shortcuts from this machine into the repo, or apply ONLY the
# shortcuts onto this machine (or another machine over SSH) safely.
#
# Usage:
#   ./cosmic-shortcuts-sync.sh export [--dry-run] [--config-home DIR] [--repo-dir DIR]
#   ./cosmic-shortcuts-sync.sh apply  [--dry-run] [--config-home DIR] [--repo-dir DIR] [--yes] [--remote USER@HOST]
#   ./cosmic-shortcuts-sync.sh list
#
# Notes:
# - Only the shortcuts file(s) listed in the manifest are handled; no themes,
#   panels, wallpapers or other ~/.config/cosmic files are ever touched.
# - "apply" creates timestamped backups before overwriting an existing file.
# - "--remote" installs over SSH; remote backups are placed next to the file.

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# Defaults (can be overridden by flags)
REPO_DIR="$SCRIPT_DIR"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
DRY_RUN=0
ASSUME_YES=0
REMOTE=""

SHORTCUTS_APP_DIR="cosmic/com.system76.CosmicSettings.Shortcuts"

# Default manifest: relative paths from $HOME.
# Shortcuts only -- keep this list explicit to avoid copying unrelated config.
DEFAULT_MANIFEST=(
  ".config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom"
)

log()  { printf '[%s] %s\n' "$SCRIPT_NAME" "$*" >&2; }
warn() { printf '[%s] WARNING: %s\n' "$SCRIPT_NAME" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "$SCRIPT_NAME" "$*" >&2; exit 1; }

on_error() {
  local exit_code=$?
  local line_no=${BASH_LINENO[0]:-unknown}
  local cmd=${BASH_COMMAND:-unknown}
  printf '[%s] ERROR: command failed (exit=%s line=%s): %s\n' \
    "$SCRIPT_NAME" "$exit_code" "$line_no" "$cmd" >&2
  exit "$exit_code"
}
trap on_error ERR

usage() {
  cat <<'EOF'
Usage:
  cosmic-shortcuts-sync.sh export [options]   Export local COSMIC shortcuts into the repo
  cosmic-shortcuts-sync.sh apply  [options]   Apply repo shortcuts to this machine or --remote
  cosmic-shortcuts-sync.sh list               Show the shortcut files that will be managed

Options:
  --repo-dir DIR      Repo directory containing exported shortcuts (default: script directory)
  --config-home DIR   Local source/target config home (default: $XDG_CONFIG_HOME or ~/.config)
  --remote USER@HOST  Apply to a remote machine over SSH instead of locally
  --dry-run           Show actions without changing files
  --yes               Skip confirmation prompt on apply
  -h, --help          Show this help

Manifest:
  If <repo-dir>/config.manifest exists, it is used instead of the built-in list.
  Format: one relative path per line from $HOME (empty lines and # comments ignored)

Safety:
  - only manifest-listed shortcut files are copied
  - local apply backs up existing files to <repo-dir>/backups/<timestamp>/
  - remote apply backs up to <file>.bak.<timestamp> on the remote machine
  - if the target uses a different shortcuts schema version (vN), the file is
    adapted to the highest existing vN directory
EOF
}

require_cmd() {
  local cmd=$1
  command -v "$cmd" >/dev/null 2>&1 || die "required command not found: $cmd"
}

is_safe_relpath() {
  local p=$1
  [[ -n "$p" ]] || return 1
  [[ "$p" != /* ]] || return 1
  [[ "$p" != *$'\0'* ]] || return 1
  if [[ "$p" == ".." || "$p" == */.. || "$p" == ../* || "$p" == */../* ]]; then
    return 1
  fi
  [[ "$p" =~ ^[A-Za-z0-9._/@+-]+$ ]] || return 1
  return 0
}

load_manifest() {
  local manifest_file="$REPO_DIR/config.manifest"
  local -a items=()
  local line

  if [[ -f "$manifest_file" ]]; then
    log "Using manifest: $manifest_file"
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line#${line%%[![:space:]]*}}"
      line="${line%${line##*[![:space:]]}}"
      [[ -z "$line" ]] && continue
      [[ "$line" == \#* ]] && continue
      is_safe_relpath "$line" || die "unsafe or invalid path in manifest: $line"
      items+=("$line")
    done < "$manifest_file"
  else
    items=("${DEFAULT_MANIFEST[@]}")
  fi

  [[ ${#items[@]} -gt 0 ]] || die "manifest is empty; nothing to do"
  printf '%s\n' "${items[@]}"
}

realpath_safe() {
  if command -v realpath >/dev/null 2>&1; then
    realpath -m -- "$1"
  else
    readlink -m -- "$1"
  fi
}

path_within() {
  local base_r target_r
  base_r="$(realpath_safe "$1")"
  target_r="$(realpath_safe "$2")"
  [[ "$target_r" == "$base_r" || "$target_r" == "$base_r/"* ]]
}

ensure_dir() {
  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] mkdir -p -- $1"
  else
    mkdir -p -- "$1"
  fi
}

copy_file() {
  local src=$1 dst=$2 mode="0644"
  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] install -Dm${mode} -- $src $dst"
    return 0
  fi
  ensure_dir "$(dirname -- "$dst")"
  install -Dm"$mode" -- "$src" "$dst"
}

backup_file() {
  local file=$1 backup_root=$2 rel=$3
  local backup_path="$backup_root/$rel"

  [[ -e "$file" ]] || return 0
  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] backup $file -> $backup_path"
    return 0
  fi
  ensure_dir "$(dirname -- "$backup_path")"
  cp -a -- "$file" "$backup_path"
}

# Convert a repo-relative ".config/..." path to a path under $CONFIG_HOME.
config_path_for_rel() {
  printf '%s/%s' "$CONFIG_HOME" "${1#.config/}"
}

# If the target's COSMIC shortcuts schema version differs from the manifest's
# vN, point at the highest vN directory that actually exists on the target.
adapt_rel_for_target() {
  local rel=$1
  local shortcuts_dir="$CONFIG_HOME/$SHORTCUTS_APP_DIR"
  local -a versions=()
  local d n best="" best_n=-1

  [[ "$rel" == ".config/$SHORTCUTS_APP_DIR/v"*"/custom" ]] || { printf '%s\n' "$rel"; return 0; }
  [[ -d "$shortcuts_dir" ]] || { printf '%s\n' "$rel"; return 0; }

  for d in "$shortcuts_dir"/v[0-9]*; do
    [[ -d "$d" ]] || continue
    versions+=("$(basename -- "$d")")
  done
  (( ${#versions[@]} > 0 )) || { printf '%s\n' "$rel"; return 0; }

  for d in "${versions[@]}"; do
    n="${d#v}"
    if (( n > best_n )); then
      best="$d"
      best_n=$n
    fi
  done

  if [[ ".config/$SHORTCUTS_APP_DIR/$best/custom" != "$rel" ]]; then
    log "target shortcuts schema is $best (manifest uses ${rel##*/$SHORTCUTS_APP_DIR/}); adapting destination"
  fi
  printf '.config/%s/%s/custom\n' "$SHORTCUTS_APP_DIR" "$best"
}

confirm_apply() {
  local dest_label=$1 backup_label=$2
  if [[ $ASSUME_YES -eq 1 ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    die "refusing to apply without --yes in non-interactive mode"
  fi

  printf 'This will apply COSMIC shortcuts from:\n  %s\n' "$REPO_DIR/config" >&2
  printf 'To:\n  %s\n' "$dest_label" >&2
  printf 'Existing shortcut files will be backed up to:\n  %s\n' "$backup_label" >&2
  printf 'Continue? [y/N] ' >&2
  local answer
  read -r answer || true
  case "$answer" in
    y|Y|yes|YES) return 0 ;;
    *) die "aborted by user" ;;
  esac
}

cmd_list() {
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)
  printf 'Managed shortcut files (%d):\n' "${#manifest[@]}"
  local rel
  for rel in "${manifest[@]}"; do
    printf '  - %s\n' "$rel"
  done
}

cmd_export() {
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)

  local exported=0 skipped=0
  local rel src dst

  log "Exporting COSMIC shortcuts from $CONFIG_HOME to $REPO_DIR/config"
  [[ $DRY_RUN -eq 1 ]] && log "Dry-run mode: no files will be changed"

  for rel in "${manifest[@]}"; do
    src="$(config_path_for_rel "$rel")"
    dst="$REPO_DIR/config/$rel"

    path_within "$CONFIG_HOME" "$src" || die "refusing to read outside config home: $src"
    path_within "$REPO_DIR/config" "$dst" || die "refusing to write outside repo config dir: $dst"

    if [[ ! -f "$src" || ! -r "$src" ]]; then
      warn "missing or unreadable, skipping: $src"
      skipped=$((skipped + 1))
      continue
    fi

    copy_file "$src" "$dst"
    log "exported: $rel"
    exported=$((exported + 1))
  done

  log "Export complete. exported=$exported skipped=$skipped"
  [[ $exported -gt 0 ]] || warn "no shortcuts were exported; check that COSMIC has been run on this user"
}

cmd_apply_local() {
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)

  local backup_root="$REPO_DIR/backups/$(date +%Y%m%d-%H%M%S)"
  local applied=0 skipped=0
  local rel src dst_rel dst

  [[ -d "$REPO_DIR/config" ]] || die "repo config directory not found: $REPO_DIR/config (run export first?)"

  log "Applying COSMIC shortcuts from $REPO_DIR/config to $CONFIG_HOME"
  [[ $DRY_RUN -eq 1 ]] && log "Dry-run mode: no files will be changed"
  confirm_apply "$CONFIG_HOME" "$backup_root"

  for rel in "${manifest[@]}"; do
    src="$REPO_DIR/config/$rel"
    dst_rel="$(adapt_rel_for_target "$rel")"
    dst="$(config_path_for_rel "$dst_rel")"

    path_within "$REPO_DIR/config" "$src" || die "refusing to read outside repo config dir: $src"
    path_within "$CONFIG_HOME" "$dst" || die "refusing to write outside config home: $dst"

    if [[ ! -f "$src" || ! -r "$src" ]]; then
      warn "missing or unreadable in repo, skipping: $rel"
      skipped=$((skipped + 1))
      continue
    fi
    if [[ -e "$dst" && ! -f "$dst" ]]; then
      die "destination exists but is not a regular file: $dst"
    fi
    if [[ -f "$dst" ]] && cmp -s -- "$src" "$dst"; then
      log "already up to date: $dst_rel"
      continue
    fi

    backup_file "$dst" "$backup_root" "$dst_rel"
    copy_file "$src" "$dst"
    log "applied: $dst_rel"
    applied=$((applied + 1))
  done

  log "Apply complete. applied=$applied skipped=$skipped"
  if [[ $applied -gt 0 ]]; then
    log "Backups (if any) are in: $backup_root"
    log "COSMIC usually reloads shortcuts live; log out/in if they do not appear."
  else
    warn "no files were applied"
  fi
}

cmd_apply_remote() {
  local remote=$1
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)

  require_cmd ssh
  require_cmd base64
  require_cmd tr
  [[ "$remote" =~ ^[A-Za-z0-9._@:-]+$ ]] || die "invalid remote target: $remote"
  [[ -d "$REPO_DIR/config" ]] || die "repo config directory not found: $REPO_DIR/config (run export first?)"

  local applied=0 skipped=0
  local rel src payload

  log "Applying COSMIC shortcuts from $REPO_DIR/config to $remote"
  [[ $DRY_RUN -eq 1 ]] && log "Dry-run mode: no files will be changed"
  confirm_apply "$remote" "<file>.bak.<timestamp> on $remote"

  for rel in "${manifest[@]}"; do
    src="$REPO_DIR/config/$rel"
    path_within "$REPO_DIR/config" "$src" || die "refusing to read outside repo config dir: $src"

    if [[ ! -f "$src" || ! -r "$src" ]]; then
      warn "missing or unreadable in repo, skipping: $rel"
      skipped=$((skipped + 1))
      continue
    fi

    if [[ $DRY_RUN -eq 1 ]]; then
      log "[dry-run] ssh $remote -> install $rel"
      applied=$((applied + 1))
      continue
    fi

    payload="$(base64 -- "$src" | tr -d '\n')"
    ssh -- "$remote" "bash -s -- $(printf '%q' "$rel") $(printf '%q' "$payload") $(printf '%q' "$SHORTCUTS_APP_DIR")" <<'REMOTE_EOF'
set -Eeuo pipefail
rel=$1
payload=$2
shortcuts_app_dir=$3

config_home="${XDG_CONFIG_HOME:-$HOME/.config}"
target="$config_home/${rel#.config/}"

# Adapt to the highest existing shortcuts schema version on the remote host.
shortcuts_dir="$config_home/$shortcuts_app_dir"
if [[ "$rel" == ".config/$shortcuts_app_dir/v"*"/custom" && -d "$shortcuts_dir" ]]; then
  best=""
  best_n=-1
  for d in "$shortcuts_dir"/v[0-9]*; do
    [[ -d "$d" ]] || continue
    n="${d##*/v}"
    if (( n > best_n )); then
      best="$(basename -- "$d")"
      best_n=$n
    fi
  done
  [[ -n "$best" ]] && target="$shortcuts_dir/$best/custom"
fi

if [[ -e "$target" && ! -f "$target" ]]; then
  printf 'ERROR: destination exists but is not a regular file: %s\n' "$target" >&2
  exit 1
fi

if [[ -f "$target" ]]; then
  backup="$target.bak.$(date +%Y%m%d-%H%M%S)"
  cp -a -- "$target" "$backup"
  printf '[remote] backup: %s\n' "$backup" >&2
fi

mkdir -p -- "$(dirname -- "$target")"
tmp="$target.tmp.$$"
trap 'rm -f -- "$tmp"' EXIT
printf '%s' "$payload" | base64 -d > "$tmp"
chmod 0644 -- "$tmp"
mv -f -- "$tmp" "$target"
trap - EXIT
printf '[remote] applied: %s\n' "$target" >&2
REMOTE_EOF
    applied=$((applied + 1))
  done

  log "Remote apply complete. applied=$applied skipped=$skipped"
  if [[ $applied -gt 0 ]]; then
    log "COSMIC usually reloads shortcuts live; log out/in on $remote if they do not appear."
  else
    warn "no files were applied"
  fi
}

parse_args() {
  local cmd=${1:-}
  [[ -n "$cmd" ]] || { usage; exit 2; }
  shift || true

  case "$cmd" in
    -h|--help|help)
      usage
      exit 0
      ;;
    list|export|apply) ;;
    *)
      die "unknown command: $cmd (use --help)"
      ;;
  esac

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --repo-dir)
        [[ $# -ge 2 ]] || die "--repo-dir requires a value"
        REPO_DIR=$2
        shift 2
        ;;
      --config-home)
        [[ $# -ge 2 ]] || die "--config-home requires a value"
        CONFIG_HOME=$2
        shift 2
        ;;
      --remote)
        [[ $# -ge 2 ]] || die "--remote requires a value"
        [[ "$cmd" == "apply" ]] || die "--remote is only valid with apply"
        REMOTE=$2
        shift 2
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --yes)
        ASSUME_YES=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown option: $1 (use --help)"
        ;;
    esac
  done

  [[ ! -d "$REPO_DIR" ]] || REPO_DIR="$(cd -- "$REPO_DIR" && pwd -P)"
  [[ -d "$REPO_DIR" ]] || die "repo dir does not exist: $REPO_DIR"
  [[ -d "$HOME" ]] || die "HOME directory not found: $HOME"
  [[ -n "$CONFIG_HOME" ]] || die "config home is empty"
  path_within "$HOME" "$CONFIG_HOME" || die "config home must be inside HOME: $CONFIG_HOME"

  case "$cmd" in
    list)   cmd_list ;;
    export) cmd_export ;;
    apply)
      if [[ -n "$REMOTE" ]]; then
        cmd_apply_remote "$REMOTE"
      else
        cmd_apply_local
      fi
      ;;
  esac
}

main() {
  require_cmd install
  require_cmd cp
  require_cmd mkdir
  require_cmd cmp
  require_cmd date

  if ! command -v realpath >/dev/null 2>&1 && ! command -v readlink >/dev/null 2>&1; then
    die "required command not found: realpath or readlink"
  fi

  parse_args "$@"
}

main "$@"
