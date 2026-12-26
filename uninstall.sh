#!/usr/bin/env bash
# uninstall.sh – undo minti3 v2 file changes using ~/.local/share/minti3/manifest.tsv
#
#   ./uninstall.sh --dry-run     show what would be restored/removed
#   ./uninstall.sh --yes         restore user files (no sudo)
#   ./uninstall.sh --yes --system  also restore/remove system files (sudo)
#
# Rules: a replaced file is restored from its dated backup; a created file is removed;
# but ONLY if it still has exactly the content minti3 wrote (your later edits are kept;
# --force overrides). Packages, group membership and apt repos are never removed
# automatically – they are listed so you can decide.
set -euo pipefail

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"

SYSTEM=0 FORCE=0
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) DRY_RUN=1 ;;
    --yes | -y) ASSUME_YES=1 ;;
    --system) SYSTEM=1 ;;
    --force) FORCE=1 ;;
    -h | --help) sed -n '2,13p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

minti3_init_paths
preflight_not_root
[ -f "$MANIFEST" ] || die "No manifest at $MANIFEST – nothing to undo."
[ "$DRY_RUN" = 1 ] || minti3_lock

if [ "$DRY_RUN" != 1 ] && [ "$ASSUME_YES" != 1 ]; then
  [ -t 0 ] || die "Not interactive; re-run with --yes."
  printf 'Restore files changed by minti3%s? [y/N] ' "$([ "$SYSTEM" = 1 ] && echo ' (including system files)')"
  read -r reply
  case $reply in y | Y | yes | YES) ;; *) die "Cancelled." ;; esac
fi

matches() { # matches PATH SHA   ("-" = content not recorded: only an EMPTY file matches)
  local p=$1 expect=$2
  [ "$FORCE" = 1 ] && return 0
  if [ "$expect" = "-" ]; then [ -f "$p" ] && [ ! -s "$p" ]; return; fi
  [ -f "$p" ] && [ "$(sudo_sha "$p")" = "$expect" ]
}
act() { if [ "$DRY_RUN" = 1 ]; then note "would $*"; else note "$*"; fi; }

# Records are replayed newest-first, so repeated installs unwind as a chain:
# run2's backup restores run1's content, which then matches run1's record, and so on.
PKGS_NEW=() GROUPS_ADDED=() DIRS=()
info "Undoing changes (newest first)"
while IFS=$'\t' read -r type a b c; do
  case $type in
    FILE_CREATED)
      if [ ! -e "$a" ] && [ ! -L "$a" ]; then :
      elif matches "$a" "$b"; then act "remove $a"; [ "$DRY_RUN" = 1 ] || rm -f -- "$a"
      else warn "kept (changed since install): $a"; fi ;;
    FILE_REPLACED)
      if [ ! -e "$b" ] && [ ! -L "$b" ]; then warn "backup missing for $a: $b"
      elif [ ! -e "$a" ] || matches "$a" "$c"; then
        act "restore $a <- $b"; [ "$DRY_RUN" = 1 ] || { rm -f -- "$a"; cp -a -P -- "$b" "$a"; }
      else warn "kept (changed since install): $a  (backup: $b)"; fi ;;
    SYS_FILE_CREATED)
      if [ "$SYSTEM" != 1 ]; then note "system file left in place (use --system): $a"
      elif [ ! -e "$SYSROOT$a" ]; then :
      elif matches "$SYSROOT$a" "$b"; then act "remove (sudo) $a"; [ "$DRY_RUN" = 1 ] || sudo rm -f -- "$SYSROOT$a"
      else warn "kept system file (changed since install): $a"; fi ;;
    SYS_FILE_REPLACED)
      if [ "$SYSTEM" != 1 ]; then note "system file left in place (use --system): $a"
      elif matches "$SYSROOT$a" "$c"; then
        act "restore (sudo) $a <- $b"
        if [ "$DRY_RUN" != 1 ]; then
          mode=$(stat -c %a -- "$SYSROOT$a" 2>/dev/null || echo 644)
          sudo install -m "$mode" -- "$b" "$SYSROOT$a"
        fi
      else warn "kept system file (changed since install): $a"; fi ;;
    SYS_FILE_REMOVED)
      if [ "$SYSTEM" != 1 ]; then note "removed system file left unrestored (use --system): $a"
      elif [ -e "$SYSROOT$a" ]; then note "already present, not restored: $a"
      elif [ ! -e "$b" ]; then warn "backup missing for removed $a: $b"
      else
        act "restore removed (sudo) $a <- $b"
        if [ "$DRY_RUN" != 1 ]; then
          sudo install -D -m 644 -- "$b" "$SYSROOT$a"
        fi
      fi ;;
    LINE_ADDED)
      if [ -f "$a" ] && [ ! -L "$a" ] && grep -qxF -- "$b" "$a"; then
        act "remove minti3 line from $a"
        if [ "$DRY_RUN" != 1 ]; then
          tmp=$(mktemp "$a.minti3-tmp.XXXXXX"); grep -vxF -- "$b" "$a" >"$tmp" || true
          cat -- "$tmp" >"$a"; rm -f -- "$tmp"
        fi
      fi ;;
    DIR_CREATED) DIRS+=("$a") ;;
    PKG_INSTALLED) PKGS_NEW+=("$a") ;;
    GROUP_ADDED) GROUPS_ADDED+=("$a:$b") ;;
    USER_UNIT_ENABLED)
      act "disable user unit $a"
      [ "$DRY_RUN" = 1 ] || systemctl --user disable --now "$a" >/dev/null 2>&1 || true ;;
  esac
done < <(tac -- "$MANIFEST")

# Remove directories minti3 created, deepest first, only if now empty
if [ "${#DIRS[@]}" -gt 0 ]; then
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    if [ -z "$(ls -A -- "$d" 2>/dev/null)" ]; then act "remove empty dir $d"; [ "$DRY_RUN" = 1 ] || rmdir -- "$d"; fi
  done < <(printf '%s\n' "${DIRS[@]}" | awk '{print length, $0}' | sort -rn | cut -d' ' -f2- | awk '!s[$0]++')
fi

if [ "$SYSTEM" = 1 ] && [ "$DRY_RUN" != 1 ] && [ -z "$SYSROOT" ]; then
  if grep -q $'/etc/default/grub\t' "$MANIFEST" 2>/dev/null || grep -q '/etc/default/grub' "$MANIFEST"; then
    sudo update-grub >/dev/null 2>&1 || warn "update-grub failed after restoring /etc/default/grub"
  fi
  if grep -q '/etc/default/console-setup' "$MANIFEST"; then
    sudo setupcon -f --save-only >/dev/null 2>&1 || warn "setupcon failed after restoring /etc/default/console-setup"
  fi
fi

if [ "$DRY_RUN" != 1 ]; then
  command mv -- "$MANIFEST" "$MANIFEST.undone-$RUN_ID"
  ok "Done. Manifest archived as $MANIFEST.undone-$RUN_ID (backups kept in $BACKUPS_ROOT)."
else
  ok "Dry run complete – nothing was changed."
fi
if [ "${#PKGS_NEW[@]}" -gt 0 ]; then
  say; note "Packages minti3 installed (NOT removed). To remove some: sudo apt remove <names>"
  note "$(printf '%s\n' "${PKGS_NEW[@]}" | sort -u | tr '\n' ' ')"
fi
if [ "${#GROUPS_ADDED[@]}" -gt 0 ]; then
  note "Group memberships added (NOT removed): ${GROUPS_ADDED[*]}  (undo: sudo gpasswd -d <user> <group>)"
fi
