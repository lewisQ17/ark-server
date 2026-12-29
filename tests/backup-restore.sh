#!/usr/bin/env bash
# Backup and restore against a throw-away server tree. Needs bash 4+ and GNU tar (Linux).
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }

cp "$REPO/ark-manager.sh" "$T/"
# The same file with only the functions, so restore can be called without its menu.
sed '/^#  MAIN ENTRY POINT/,$d' "$REPO/ark-manager.sh" > "$T/lib.sh"
saved="$T/server-files/ShooterGame/Saved"
bk="$T/maps/Extinction/backups"
mkdir -p "$T/maps/Extinction" "$saved/Extinction/Extinction_WP" "$saved/SavedArks/Extinction" "$saved/ARK-old/x"
echo "SaveDir=Extinction" > "$T/maps/Extinction/map.conf"
world="$saved/Extinction/Extinction_WP/Extinction_WP.ark"
echo v1 > "$world"; echo old > "$saved/ARK-old/x/x.ark"
echo auto > "$saved/Extinction/Extinction_WP/Extinction_WP_21.12.2026_18.11.59.ark"

bash "$T/ark-manager.sh" backup Extinction > /dev/null
archive=$(ls "$bk"/*.tar.gz 2>/dev/null | head -1)
check "backup holds the live world"        'tar -tzf "$archive" | grep -qx "Extinction/Extinction_WP/Extinction_WP.ark"'
check "backup skips dated autosave copies" '! tar -tzf "$archive" | grep -q 21.12.2026'
check "backup skips other worlds"          '! tar -tzf "$archive" | grep -q ARK-old'

echo v2 > "$world"
restore() { bash -c 'source "$1"; restore_archive "$2" "$3"' "$T/lib.sh" "$T/lib.sh" "$1" "$2" > /dev/null 2>&1; }
check "restore succeeds"               'restore "$archive" Extinction'
check "restore brings the world back"  '[[ $(cat "$world") == v1 ]]'
check "replaced world is kept"         'grep -qx v2 "$saved"/Extinction.before-restore-*/Extinction_WP/Extinction_WP.ark'

mkdir -p "$T/e/Extinction"; tar -czf "$T/empty.tgz" -C "$T/e" Extinction
head -c 60 "$archive" > "$T/broken.tgz"
check "empty archive is refused"       '! restore "$T/empty.tgz" Extinction'
check "damaged archive is refused"     '! restore "$T/broken.tgz" Extinction'
check "unsafe SaveDir is refused"      '! restore "$archive" ../x'
check "world untouched after refusals" '[[ $(cat "$world") == v1 ]]'

# The dashboard has its own helper; the same tree must give the same world.
sed -n '/^const BACKUP_HELPER/,/^"#;/p' "$REPO/dashboard/server/src/ark.rs" | sed '1s/.*/#!\/bin\/bash/;$d' > "$T/helper.sh"
rm -f "$bk"/*
out=$(bash "$T/helper.sh" "$T/maps/Extinction" "$T/server-files" Extinction)
check "dashboard helper picks SaveDir" '[[ "$out" == *"OK saved=Extinction "* ]]'

# Older layout: the world under SavedArks/.
rm -rf "$saved"/Extinction* "$bk"; mkdir -p "$saved/SavedArks/Extinction"; echo v3 > "$saved/SavedArks/Extinction/w.ark"
bash "$T/ark-manager.sh" backup Extinction > /dev/null; archive=$(ls "$bk"/*.tar.gz | head -1); echo v4 > "$saved/SavedArks/Extinction/w.ark"
check "old layout round trip"          'restore "$archive" Extinction && [[ $(cat "$saved/SavedArks/Extinction/w.ark") == v3 ]]'
rm -rf "$saved/SavedArks" "$bk"
bash "$T/ark-manager.sh" backup Extinction > /dev/null
check "no world means no backup file"  '[[ -z $(ls "$bk" 2>/dev/null) ]]'
out=$(bash "$T/helper.sh" "$T/maps/Extinction" "$T/server-files" Extinction)
check "dashboard helper reports it"    '[[ "$out" == FAILED* ]]'

# Scheduled snapshots keep the newest 14; everything else stays.
mkdir -p "$saved/Extinction"; echo v5 > "$saved/Extinction/w.ark"; mkdir -p "$bk"
for d in $(seq 10 29); do : > "$bk/Extinction_scheduled_202601${d}_030000.tar.gz"; done
: > "$bk/Extinction_20250101_030000.tar.gz"; : > "$bk/Extinction_pre-restore_20250101_030000.tar.gz"
bash "$T/helper.sh" "$T/maps/Extinction" "$T/server-files" Extinction > /dev/null
check "a manual snapshot removes nothing"  '[[ $(ls "$bk" | grep -c scheduled) == 20 ]]'
bash "$T/helper.sh" "$T/maps/Extinction" "$T/server-files" Extinction scheduled > /dev/null
check "14 scheduled snapshots remain"      '[[ $(ls "$bk" | grep -c scheduled) == 14 && ! -e "$bk/Extinction_scheduled_20260116_030000.tar.gz" && -e "$bk/Extinction_scheduled_20260117_030000.tar.gz" ]]'
check "other snapshots are untouched"      '[[ -e "$bk/Extinction_20250101_030000.tar.gz" && -e "$bk/Extinction_pre-restore_20250101_030000.tar.gz" ]]'

# Restore from the dashboard.
sed -n '/^const RESTORE_HELPER/,/^"#;/p' "$REPO/dashboard/server/src/ark.rs" | sed '1s/.*/#!\/bin\/bash/;$d' > "$T/restore.sh"
rm -rf "$saved" "$bk"; mkdir -p "$saved/Extinction/Extinction_WP"; echo v1 > "$world"
bash "$T/helper.sh" "$T/maps/Extinction" "$T/server-files" Extinction > /dev/null; archive=$(ls "$bk"/*.tar.gz)
echo v2 > "$world"; echo new > "$saved/Extinction/Extinction_WP/later.arkprofile"
auto="$saved/Extinction/Extinction_WP/Extinction_WP_21.12.2026_18.11.59.ark"; echo auto > "$auto"
dash() { bash "$T/restore.sh" "$1" "$T/maps/Extinction" "$T/server-files" Extinction "$2" 2>&1 | tail -1; }
undo() { ls "$bk"/*_pre-restore_* 2>/dev/null; }
last() { cat "$T/maps/Extinction/.last-restore" 2>/dev/null; }
v2() { [[ $(cat "$world") == v2 && -e "$saved/Extinction/Extinction_WP/later.arkprofile" ]]; }
check "check accepts a good snapshot"      '[[ $(dash check "$archive") == OK ]] && v2 && [[ -z "$(undo)" && -z "$(last)" ]]'
for bad in broken empty; do
  check "$bad snapshot is refused"         '[[ $(dash check "$T/$bad.tgz") == FAILED*"nothing changed" && $(dash apply "$T/$bad.tgz") == FAILED* ]] && v2'
done
# A tar that fails halfway while writing (disk full) or while unpacking.
mkdir -p "$T/bin"; real=$(command -v tar)
printf '#!/bin/bash\n[[ "$1" == "$FAIL" ]] && { [[ "$1" == -czf ]] && echo half > "$2"; %s "$@" > /dev/null 2>&1; [[ "$1" == -czf ]] && echo half > "$2"; exit 2; }\nexec %s "$@"\n' "$real" "$real" > "$T/bin/tar"; chmod +x "$T/bin/tar"
check "no safety copy, no restore"         '[[ $(FAIL=-czf PATH="$T/bin:$PATH" dash apply "$archive") == *"nothing changed" ]] && v2 && [[ -z "$(undo)" ]]'
check "failed unpacking puts it back"      '[[ $(FAIL=-xzf PATH="$T/bin:$PATH" dash apply "$archive") == *"previous world is back" ]] && v2 && [[ "$(last)" == FAILED* ]]'
rm -f "$bk"/*_pre-restore_*
check "dashboard restore works"            '[[ $(dash apply "$archive") == "OK restored"* && $(cat "$world") == v1 && "$(last)" == OK* ]]'
check "autosaves are kept, no leftovers"   '[[ -e "$auto" && ! -e "$saved/Extinction.before-restore" && ! -e "$saved/Extinction/Extinction_WP/later.arkprofile" ]]'
check "the copy before it undoes it"       '[[ $(dash apply "$(undo | head -1)") == OK* ]] && v2'
rm -rf "$saved" "$bk"; mkdir -p "$saved/SavedArks/Extinction"; echo v3 > "$saved/SavedArks/Extinction/w.ark"
bash "$T/ark-manager.sh" backup Extinction > /dev/null; archive=$(ls "$bk"/*.tar.gz | head -1); echo v4 > "$saved/SavedArks/Extinction/w.ark"
check "old layout, snapshot of the manager" '[[ $(dash apply "$archive") == OK* && $(cat "$saved/SavedArks/Extinction/w.ark") == v3 && ! -e "$saved/Extinction" ]]'
exit $((fails > 0))
