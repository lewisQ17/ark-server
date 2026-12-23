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
exit $((fails > 0))
