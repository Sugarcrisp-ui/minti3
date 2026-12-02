#!/usr/bin/env bash
# restore-data.sh – OPTIONAL: copy your personal data back from a backup of your home folder.
# Never run by install.sh. Dry-run by default; nothing is deleted (no rsync --delete);
# any file it would overwrite is kept as <name>.pre-restore-<date>.
#
#   ./restore-data.sh --from /media/$USER/backup/home              # preview (default)
#   ./restore-data.sh --from /media/$USER/backup/home --apply      # really copy
#   ./restore-data.sh --from ... --only "Documents Pictures" --apply
#
# Default folders: Documents Pictures Music Videos Desktop Appimages dotfiles .bin-personal
# Add more with --also "github-repos .ssh" (copied as-is; contents are never printed).
set -euo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"

SRC='' APPLY=0
DIRS=(Documents Pictures Music Videos Desktop Appimages dotfiles .bin-personal)
while [ $# -gt 0 ]; do
  case $1 in
    --from) SRC=${2:-}; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --dry-run) APPLY=0; shift ;;
    --only) read -r -a DIRS <<<"${2:-}"; shift 2 ;;
    --also) read -r -a _more <<<"${2:-}"; DIRS+=("${_more[@]}"); shift 2 ;;
    -h | --help) sed -n '2,12p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
done

minti3_init_paths
preflight_not_root
[ -n "$SRC" ] || die "Give the backup location explicitly: --from /path/to/home-backup"
[ -d "$SRC" ] || die "Not a directory: $SRC"
SRC=$(cd -- "$SRC" && pwd)
[ "$SRC" != "$HOME" ] || die "--from must not be your live home folder."
command -v rsync >/dev/null 2>&1 || die "rsync is required (sudo apt install rsync)."

STAMP=$(date +%Y%m%d-%H%M%S)
OPTS=(-a --human-readable --backup "--suffix=.pre-restore-$STAMP" --exclude='.cache/' --exclude='*.sync-conflict-*' --exclude='.stversions/')
[ "$APPLY" = 1 ] || OPTS+=(--dry-run --itemize-changes)

say "restore-data: $SRC  ->  $HOME   ($([ "$APPLY" = 1 ] && echo APPLY || echo 'preview only; add --apply to copy'))"
for d in "${DIRS[@]}"; do
  case $d in */* | .. | . | '') warn "skipping unsupported name: '$d' (top-level folder names only)"; continue ;; esac
  if [ ! -e "$SRC/$d" ]; then note "not in backup: $d"; continue; fi
  info "$d"
  if [ "$APPLY" = 1 ]; then
    rsync "${OPTS[@]}" -- "$SRC/$d" "$HOME/"
  else
    n=$(rsync "${OPTS[@]}" -- "$SRC/$d" "$HOME/" | grep -c '^[<>c]f' || true)
    note "$n file(s) would be copied or updated"
  fi
done
if [ "$APPLY" = 1 ]; then ok "Restore complete. Overwritten files were kept as *.pre-restore-$STAMP"
else ok "Preview complete – nothing was changed."; fi
