#!/usr/bin/env bash
# kde-config-sync.sh
# Export KDE Plasma config/shortcuts from this machine into the repo, or apply
# the repo's config onto this machine safely.
#
# Usage:
#   ./kde-config-sync.sh export [--dry-run] [--config-dir DIR] [--repo-dir DIR]
#   ./kde-config-sync.sh apply  [--dry-run] [--config-dir DIR] [--repo-dir DIR] [--yes]
#   ./kde-config-sync.sh list
#
# Notes:
# - "apply" creates timestamped backups before overwriting any file.
# - Only files listed in the built-in manifest (or ./config.manifest) are handled.
# - Designed for KDE Plasma user config under ~/.config (and selected ~/.local/share items).

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# Defaults (can be overridden by flags)
REPO_DIR="$SCRIPT_DIR"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
DRY_RUN=0
ASSUME_YES=0

# Default manifest: relative paths from $HOME.
# Keep this list explicit to avoid copying secrets or machine-specific junk.
DEFAULT_MANIFEST=(
  ".config/kglobalshortcutsrc"
  ".config/khotkeysrc"
  ".config/kdeglobals"
  ".config/kwinrc"
  ".config/kwinrulesrc"
  ".config/plasma-org.kde.plasma.desktop-appletsrc"
  ".config/ksmserverrc"
  ".config/kcminputrc"
  ".config/kxkbrc"
  ".config/kscreenlockerrc"
  ".config/krunnerrc"
  ".config/dolphinrc"
  ".config/konsolerc"
  ".config/katerc"
  ".config/spectaclerc"
  ".config/gtkrc"
  ".config/gtkrc-2.0"
  ".config/gtk-3.0/settings.ini"
  ".config/gtk-4.0/settings.ini"
  ".local/share/kxmlgui5/dolphin/dolphinui.rc"
  ".local/share/kxmlgui5/konsole/konsoleui.rc"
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
  kde-config-sync.sh export [options]   Export local KDE config/shortcuts into the repo
  kde-config-sync.sh apply  [options]   Apply repo config/shortcuts to this machine
  kde-config-sync.sh list               Show the files that will be managed

Options:
  --repo-dir DIR      Repo directory containing exported config (default: script directory)
  --config-home DIR   Target/source config home (default: $XDG_CONFIG_HOME or ~/.config)
  --data-home DIR     Target/source data home (default: $XDG_DATA_HOME or ~/.local/share)
  --dry-run           Show actions without changing files
  --yes               Skip confirmation prompt on apply
  -h, --help          Show this help

Manifest:
  If <repo-dir>/config.manifest exists, it is used instead of the built-in list.
  Format: one relative path per line from $HOME (e.g. .config/kglobalshortcutsrc).
  Empty lines and lines starting with # are ignored.

Safety:
  - apply backs up existing files to <repo-dir>/backups/<timestamp>/
  - only manifest-listed files are copied
  - paths are validated to prevent writing outside the intended locations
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
  # Disallow path traversal / sneaky components.
  if [[ "$p" == ".." || "$p" == */.. || "$p" == ../* || "$p" == */../* ]]; then
    return 1
  fi
  # Only allow a conservative character set.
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
      # Trim leading/trailing whitespace.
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
  # Resolve path without requiring it to exist (for destination checks we resolve parent).
  local path=$1
  if command -v realpath >/dev/null 2>&1; then
    realpath -m -- "$path"
  else
    # Fallback: python is common, but avoid hard dependency; use readlink -m if available.
    readlink -m -- "$path"
  fi
}

path_within() {
  local base=$1
  local target=$2
  local base_r target_r
  base_r="$(realpath_safe "$base")"
  target_r="$(realpath_safe "$target")"
  [[ "$target_r" == "$base_r" || "$target_r" == "$base_r/"* ]]
}

ensure_dir() {
  local dir=$1
  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] mkdir -p -- $dir"
  else
    mkdir -p -- "$dir"
  fi
}

copy_file() {
  local src=$1
  local dst=$2
  local mode="0644"

  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] install -Dm${mode} -- $src $dst"
    return 0
  fi

  ensure_dir "$(dirname -- "$dst")"
  # install creates parent dirs and sets mode atomically for the copy target.
  install -Dm"$mode" -- "$src" "$dst"
}

backup_file() {
  local file=$1
  local backup_root=$2
  local rel=$3
  local backup_path="$backup_root/$rel"

  [[ -e "$file" ]] || return 0

  if [[ $DRY_RUN -eq 1 ]]; then
    log "[dry-run] backup $file -> $backup_path"
    return 0
  fi

  ensure_dir "$(dirname -- "$backup_path")"
  cp -a -- "$file" "$backup_path"
}

confirm_apply() {
  local backup_root=$1
  if [[ $ASSUME_YES -eq 1 ]]; then
    return 0
  fi
  if [[ ! -t 0 ]]; then
    die "refusing to apply without --yes in non-interactive mode"
  fi

  printf 'This will apply KDE config files from:\n  %s\n' "$REPO_DIR/config" >&2
  printf 'Into your home:\n  %s\n' "$HOME" >&2
  printf 'Existing files will be backed up to:\n  %s\n' "$backup_root" >&2
  printf 'Continue? [y/N] ' >&2
  local answer
  read -r answer || true
  case "$answer" in
    y|Y|yes|YES) return 0 ;;
    *) die "aborted by user" ;;
  esac
}

repo_path_for_rel() {
  local rel=$1
  printf '%s/config/%s' "$REPO_DIR" "$rel"
}

home_path_for_rel() {
  local rel=$1
  printf '%s/%s' "$HOME" "$rel"
}

validate_homes() {
  [[ -d "$HOME" ]] || die "HOME directory not found: $HOME"
  [[ -n "$CONFIG_HOME" ]] || die "config home is empty"
  [[ -n "$DATA_HOME" ]] || die "data home is empty"

  # Ensure configured homes are within HOME to avoid surprising writes.
  path_within "$HOME" "$CONFIG_HOME" || die "config home must be inside HOME: $CONFIG_HOME"
  path_within "$HOME" "$DATA_HOME" || die "data home must be inside HOME: $DATA_HOME"
}

cmd_list() {
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)

  printf 'Managed files (%d):\n' "${#manifest[@]}"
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

  log "Exporting KDE config from $HOME to $REPO_DIR/config"
  [[ $DRY_RUN -eq 1 ]] && log "Dry-run mode: no files will be changed"

  for rel in "${manifest[@]}"; do
    src="$(home_path_for_rel "$rel")"
    dst="$(repo_path_for_rel "$rel")"

    # Validate destination stays inside repo/config.
    path_within "$REPO_DIR/config" "$dst" || die "refusing to write outside repo config dir: $dst"

    if [[ ! -f "$src" ]]; then
      warn "missing, skipping: $src"
      skipped=$((skipped + 1))
      continue
    fi
    if [[ ! -r "$src" ]]; then
      warn "not readable, skipping: $src"
      skipped=$((skipped + 1))
      continue
    fi

    copy_file "$src" "$dst"
    log "exported: $rel"
    exported=$((exported + 1))
  done

  log "Export complete. exported=$exported skipped=$skipped"
  if [[ $exported -eq 0 ]]; then
    warn "no files were exported; check that KDE config files exist for this user"
  fi
}

cmd_apply() {
  local -a manifest=()
  mapfile -t manifest < <(load_manifest)

  local backup_root="$REPO_DIR/backups/$(date +%Y%m%d-%H%M%S)"
  local applied=0 skipped=0
  local rel src dst

  [[ -d "$REPO_DIR/config" ]] || die "repo config directory not found: $REPO_DIR/config (run export first?)"

  log "Applying KDE config from $REPO_DIR/config to $HOME"
  [[ $DRY_RUN -eq 1 ]] && log "Dry-run mode: no files will be changed"
  confirm_apply "$backup_root"

  for rel in "${manifest[@]}"; do
    src="$(repo_path_for_rel "$rel")"
    dst="$(home_path_for_rel "$rel")"

    path_within "$REPO_DIR/config" "$src" || die "refusing to read outside repo config dir: $src"
    path_within "$HOME" "$dst" || die "refusing to write outside HOME: $dst"

    if [[ ! -f "$src" ]]; then
      warn "missing in repo, skipping: $rel"
      skipped=$((skipped + 1))
      continue
    fi
    if [[ ! -r "$src" ]]; then
      warn "not readable in repo, skipping: $rel"
      skipped=$((skipped + 1))
      continue
    fi

    if [[ -e "$dst" && ! -f "$dst" ]]; then
      die "destination exists but is not a regular file: $dst"
    fi

    backup_file "$dst" "$backup_root" "$rel"
    copy_file "$src" "$dst"
    log "applied: $rel"
    applied=$((applied + 1))
  done

  log "Apply complete. applied=$applied skipped=$skipped"
  if [[ $applied -gt 0 ]]; then
    log "Backups (if any) are in: $backup_root"
    log "You may need to log out/in or restart Plasma for all changes to take effect."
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
      --data-home)
        [[ $# -ge 2 ]] || die "--data-home requires a value"
        DATA_HOME=$2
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

  # Normalize repo dir.
  if [[ ! -d "$REPO_DIR" ]]; then
    die "repo dir does not exist: $REPO_DIR"
  fi
  REPO_DIR="$(cd -- "$REPO_DIR" && pwd -P)"

  validate_homes

  case "$cmd" in
    list)   cmd_list ;;
    export) cmd_export ;;
    apply)  cmd_apply ;;
  esac
}

main() {
  require_cmd install
  require_cmd cp
  require_cmd mkdir
  require_cmd date

  if ! command -v realpath >/dev/null 2>&1 && ! command -v readlink >/dev/null 2>&1; then
    die "required command not found: realpath or readlink"
  fi

  parse_args "$@"
}

main "$@"
