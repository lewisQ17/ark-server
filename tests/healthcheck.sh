#!/usr/bin/env bash
# Which worlds does the health check start again? Both versions: healthcheck.sh and the one ark-manager.sh writes for cron.
set -u
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }
mkdir -p "$T/bin" "$T/maps" "$T/hc"
# maps/<name>/state is what systemd says about that world.
cat > "$T/bin/systemctl" <<E
#!/bin/bash
u="\${2#ark-}"; u="\${u%.service}"; d=\$(ls -d "$T"/maps/* | grep -i "/\$u\$")
case "\$1" in
  is-enabled) [[ ! -e "\$d/off" ]];;
  is-active) s=\$(cat "\$d/state"); [[ "\$s" == "" ]] && s=inactive; echo "\$s"; [[ "\$s" == active ]];;
  restart) echo "\$u" >> "$T/restarted";;
esac
E
chmod +x "$T/bin/systemctl"
world() { mkdir -p "$T/maps/$1"; : > "$T/maps/$1/map.conf"; echo "$2" > "$T/maps/$1/state"; [[ -z "${3:-}" ]] || echo "$3" > "$T/maps/$1/.hold"; }
world Up active; world Crashed inactive; world Failed failed; world Booting activating; world Stopping deactivating
world ByHand inactive stop; touch -d '3 days ago' "$T/maps/ByHand/.hold"
world Updating inactive update; world Stuck inactive restore; touch -d '3 hours ago' "$T/maps/Stuck/.hold"
world Off inactive; : > "$T/maps/Off/off"

cp "$REPO/healthcheck.sh" "$T/"
{ echo "MAPS_DIR=$T/maps; hc_dir=$T/hc"; sed -n '/tee "$hc_script" > \/dev\/null <<HCEOF/,/^HCEOF/p' "$REPO/ark-manager.sh" | sed "1s/.*/cat > $(printf %s "$T/hc/cron.sh" | sed 's/[\/&]/\\&/g') <<HCEOF/"; } > "$T/write.sh"
bash "$T/write.sh"
for f in "$T/healthcheck.sh" "$T/hc/cron.sh"; do
  rm -f "$T/restarted"; PATH="$T/bin:$PATH" bash "$f"
  check "$(basename "$f") heals only what should be up" '[[ "$(sort "$T/restarted" | xargs)" == "crashed failed stuck" ]]'
done

# Who writes and removes the mark: a person who stops a world does, systemd (ExecStop) does not, every start removes it.
sed '/^#  MAIN ENTRY POINT/,$d' "$REPO/ark-manager.sh" > "$T/lib.sh"
call() { MAPS="$T/maps" bash -c 'source "$1"; MAPS_DIR="$MAPS"; is_map_running() { [[ "$2" == start_map ]]; }; shift; "$@"' _ "$T/lib.sh" "$@" > /dev/null 2>&1; }
call stop_map Crashed;                   check "stop by hand leaves a mark"   '[[ $(cat "$T/maps/Crashed/.hold") == stop ]]'
SERVICE_RESULT=exit-code call stop_map Failed; check "stop by systemd leaves none"  '[[ ! -e "$T/maps/Failed/.hold" ]]'
call start_map Crashed;                  check "a start removes it"           '[[ ! -e "$T/maps/Crashed/.hold" ]]'
exit $((fails > 0))
