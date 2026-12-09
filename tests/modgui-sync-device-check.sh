#!/bin/bash
#******************************************************************************
# On a Zynthian, as root, after update_zynthian_sys.sh of this tree: the MOD
# GUI sync never holds apt, one sync runs at a time, a sync cut short is taken
# up, and a plugin installed while it writes is qualified (#75, #76). The real
# apt, systemd, omx-modgui-sync and plugin-qualify-sync; nothing is stubbed.
#
#   tests/modgui-sync-device-check.sh
#
# It gives the sync real work by deleting N of the generated MOD GUI bundles
# (they are made again), installs and removes one small package (PKG), and
# installs a copy of one small LV2 plugin under a URI of its own (SRC_BUNDLE,
# SRC_URI), which it removes at the end. It takes about N x 15 s plus the
# qualification of one plugin. It starts only when no sync and no qualification
# runs or is queued, and nothing of an earlier run is left (it waits 15 minutes).
#
#   N           bundles deleted to give the sync work     24
#   PKG         the package apt installs and removes      sl
#   APT_MAX     seconds one apt run may take              120
#   SRC_BUNDLE  the plugin copied                         /usr/lib/lv2/bentdelay.lv2
#   SRC_URI     its URI
#   SABOTAGE=watched   put the generated folder back on plugin-hostd's list for
#                      the run, and keep sbin/omx-search-paths.sh from taking it
#                      off again when plugin-qualify-sync starts: the
#                      qualification arm must then FAIL (the defect), and with
#                      it the arm of omx-panel-sync.service at the lock, whose
#                      start is ordered after a qualification that never begins
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
LOOK=$HERE/../sbin/omx-modgui-look.sh
N=${N:-24}
PKG=${PKG:-sl}
APT_MAX=${APT_MAX:-120}
SRC_BUNDLE=${SRC_BUNDLE:-/usr/lib/lv2/bentdelay.lv2}
SRC_URI=${SRC_URI:-http://ssj71.github.io/infamousPlugins/plugs.html#bentdelay}
PROOF_URI=${SRC_URI}-omx-proof-76
PROOF_BUNDLE=/usr/local/lib/lv2/omx-proof-76.lv2
UNIT=omx-modgui-look-apply
STAMP=/var/lib/omx/modgui-look.applied
STATE=/var/lib/omx/qualify-sync.json
PHD_CONF=/zynthian/config/plugin-hostd.conf
ENVARS=/zynthian/config/zynthian_envars.sh
SABOTAGE_DROPIN=/run/systemd/system/plugin-qualify-sync.service.d/zz-sabotage-76.conf
SABOTAGE_DIR=/run/omx-sabotage-76

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
say() { echo "   | $(date -u +%T) $*"; }

[ "$(id -u)" = 0 ] && [ -d /run/systemd/system ] && [ -f "$ENVARS" ] || { echo "a Zynthian, as root, with systemd running" >&2; exit 2; }
GEN=$("$LOOK" --dir)
lv2_path=$(sed -n "s/^export LV2_PATH=[\"']\{0,1\}\([^\"']*\).*/\1/p" "$ENVARS" | tail -n 1)
conf() { sed -n "s/^$2[[:space:]]\{1,\}//p" "$1" | tail -n 1; }
on_list() { case ":$1:" in *":$2:"*) true ;; *) false ;; esac; }
# the syncs running: each omx-modgui-sync that is not a child of another (the script forks itself)
syncs() { ps -eo pid=,ppid=,comm= | awk '$3 == "omx-modgui-sync" { p[$1] = $2 } END { for (i in p) if (!(p[i] in p)) n++; print n + 0 }'; }
sync_pid() { ps -eo pid=,ppid=,comm= | awk '$3 == "omx-modgui-sync" { p[$1] = $2 } END { for (i in p) if (!(p[i] in p)) print i }' | head -n 1; }
bundles() { find "$GEN" -maxdepth 2 -name .omx-modgui-sync 2>/dev/null | wc -l; }
qualified() { python3 -c 'import json, sys; sys.exit(0 if "lv2:" + sys.argv[2] in json.load(open(sys.argv[1]))["entries"] else 1)' "$STATE" "$PROOF_URI" 2>/dev/null; }
qualify_runs() { journalctl -u plugin-qualify-sync.service --since "$1" --no-pager -o cat 2>/dev/null | grep -c '^Starting plugin-qualify-sync.service'; }
wait_for() { local t=$1; shift; while [ "$t" -gt 0 ]; do "$@" && return 0; sleep 5; t=$((t - 5)); done; return 1; }
one_sync() { [ "$(syncs)" = 1 ]; }
# is-active is false for a oneshot unit while it runs (it is "activating"), and a start that waits for another unit
# is only a job: both are read here, or the run starts in the middle of a pass
resting() {
	local u
	for u in "$UNIT.service" omx-panel-sync.service plugin-qualify-sync.service; do
		case "$(systemctl show -p ActiveState --value "$u")" in active | activating | deactivating | reloading) return 1 ;; esac
		systemctl list-jobs --no-legend --no-pager | grep -qF "$u" && return 1
	done
	return 0
}
idle() { [ "$(syncs)" = 0 ] && resting; }
# what an earlier run leaves until the passes after it have ended: the copy's entry and the MOD GUI made for it
proof_gui() { grep -qsxF "$PROOF_URI" "$GEN"/*.lv2/.omx-modgui-sync; }
clean() { [ ! -e "$PROOF_BUNDLE" ] && ! qualified && ! proof_gui; }
settled() { idle && clean && sleep 15 && idle && clean; }

cleanup() {
	rm -rf "$PROOF_BUNDLE"
	rm -rf "${work:-}"
	if [ "${SABOTAGE:-}" = watched ] && [ -n "${saved_lv2_path:-}" ]; then
		rm -f "$SABOTAGE_DROPIN"; rmdir "${SABOTAGE_DROPIN%/*}" "$SABOTAGE_DIR" 2>/dev/null
		sed -i "s|^lv2_path[[:space:]].*|lv2_path $saved_lv2_path|" "$PHD_CONF"
		systemctl daemon-reload
	fi
	dpkg-query -W -f='${Status}' "$PKG" 2>/dev/null | grep -q '^install ok installed' && apt-get remove -y -qq "$PKG" >/dev/null 2>&1
}
trap cleanup EXIT

echo "-- the device as update_zynthian_sys.sh of this tree leaves it"
check "the generated bundles' folder ($GEN) is on Zynthian's LV2_PATH" on_list "$lv2_path" "$GEN"
check "plugin-hostd does not search it" bash -c '! plugin-hostd -c "$1" --search-path | awk -F "\t" "\$2 == \"effective\" { print \$3 }" | tr ":" "\n" | grep -qxF "$2"' _ "$PHD_CONF" "$GEN"
check "plugin-qualify-sync.path, as systemd loaded it, does not watch it, and watches /usr/local/lib/lv2" bash -c \
	'p=$(systemctl show -p Paths --value plugin-qualify-sync.path | tr " " "\n"); ! grep -qxF "$1" <<<"$p" && grep -qxF /usr/local/lib/lv2 <<<"$p"' _ "$GEN"
check "the apt hook starts the refresh in the background" grep -q -- '--apply-background' /etc/apt/apt.conf.d/90omx-modgui-look
check "omx-panel-sync.service, as systemd loaded it, runs under the lock and writes in the folder" bash -c \
	'systemctl show -p ExecStart --value omx-panel-sync.service | grep -q "flock /run/lock/omx-modgui-sync.lock /usr/bin/omx-panel-sync" && systemctl show -p Environment --value omx-panel-sync.service | grep -q "MODGUI_DIR=$1"' _ "$GEN"
check "no generated bundle is left in /usr/local/lib/lv2" bash -c '! ls /usr/local/lib/lv2/*.lv2/.omx-modgui-sync /usr/local/lib/lv2/*.lv2/.omx-complement-sync >/dev/null 2>&1'
before=$(bundles)
check "the folder holds generated MOD GUIs ($before), more than the $N this run deletes" test "$before" -gt "$N"
check "MOD-UI's lilv finds a generated GUI there for a plugin on Zynthian's LV2_PATH" env LV2_PATH="$lv2_path" python3 -c '
import lilv, sys, glob
w = lilv.World(); w.load_all()
gui = w.new_uri("http://moddevices.com/ns/modgui#gui")
uri = open(sorted(glob.glob(sys.argv[1] + "/omx-modgui-*.lv2/.omx-modgui-sync"))[0]).readline().strip()
p = w.get_all_plugins().get_by_uri(w.new_uri(uri))
sys.exit(0 if p is not None and p.get_value(gui) is not None and len(p.get_value(gui)) > 0 else 1)' "$GEN"
[ "$fails" = 0 ] || { echo "modgui-sync-device-check: $fails failed before the run: nothing was changed"; exit 1; }
wait_for 900 settled || { echo "after 15 minutes a sync or a qualification still runs, or an earlier run's copy is still there: not started" >&2; exit 2; }
before=$(bundles)

if [ "${SABOTAGE:-}" = watched ]; then
	saved_lv2_path=$(conf "$PHD_CONF" lv2_path)
	# the unit's ExecStartPre (sbin/omx-search-paths.sh) takes the folder named by MODGUI_DIR off the list at every
	# start: given another folder to take off, it leaves this one on, as the script before the fix did
	mkdir -p "$SABOTAGE_DIR" "${SABOTAGE_DROPIN%/*}"
	printf '[Service]\nEnvironment=MODGUI_DIR=%s\n' "$SABOTAGE_DIR" >"$SABOTAGE_DROPIN"
	sed -i "s|^lv2_path[[:space:]].*|lv2_path $saved_lv2_path:$GEN|" "$PHD_CONF" && systemctl daemon-reload
	say "SABOTAGE: $GEN is back on plugin-hostd's list and stays there, as before the fix"
fi

echo "-- apt returns while the refresh runs in the background (#75)"
find "$GEN" -maxdepth 2 -name .omx-modgui-sync | sort | head -n "$N" | while read -r m; do rm -rf "${m%/*}"; done
rm -f "$STAMP"
say "$N bundles deleted ($(bundles) left), stamp removed"
t0=$(date +%s)
apt-get install -y -qq "$PKG" >/dev/null 2>&1; rc=$?
took=$(($(date +%s) - t0))
check "apt-get install $PKG returned in $took s (limit $APT_MAX), exit $rc" test "$rc" = 0 -a "$took" -lt "$APT_MAX"
wait_for 30 one_sync
pid=$(sync_pid)
check "  ... and the refresh runs meanwhile, in the unit $UNIT" bash -c 'systemctl -q is-active "$1" && [ -n "$2" ] && grep -q "$1" "/proc/$2/cgroup"' _ "$UNIT" "$pid"
# ps prints "-" for the nice value of a process in the idle class: the value is read from /proc
prio="nice $(awk '{ print $19 }' "/proc/$pid/stat" 2>/dev/null), class $(ps -o cls= -p "${pid:-0}" 2>/dev/null | xargs)"
check "  ... at the lowest priority: $prio (nice 19, class IDL)" test "$prio" = "nice 19, class IDL"
check "  ... apt's locks are free" bash -c 'flock -n /var/lib/dpkg/lock-frontend true'

echo "-- one sync at a time"
t0=$(date +%s)
apt-get remove -y -qq "$PKG" >/dev/null 2>&1
check "a second apt meanwhile returned in $(($(date +%s) - t0)) s and started no second sync ($(syncs) running)" test "$(syncs)" = 1 -a "$(($(date +%s) - t0))" -lt "$APT_MAX"
systemctl start --no-block omx-panel-sync.service; sleep 20
check "omx-panel-sync.service started meanwhile waits for the lock: its pass has not begun, still one sync" bash -c \
	'pgrep -f "^/usr/bin/flock /run/lock/omx-modgui-sync.lock /usr/bin/omx-panel-sync" >/dev/null && ! pgrep -x omx-panel-sync >/dev/null && [ "$1" = 1 ]' _ "$(syncs)"

echo "-- a plugin installed while the sync writes is qualified (#76)"
w0=$(bundles); q0=$(date '+%F %T')
mkdir -p "$PROOF_BUNDLE.tmp" && cp -a "$SRC_BUNDLE"/. "$PROOF_BUNDLE.tmp/" && sed -i "s|<$SRC_URI>|<$PROOF_URI>|g" "$PROOF_BUNDLE.tmp"/*.ttl && mv "$PROOF_BUNDLE.tmp" "$PROOF_BUNDLE"
check "the copy is a plugin of its own on plugin-hostd's list ($PROOF_URI)" bash -c 'grep -rqF "<$1>" "$2"' _ "$PROOF_URI" "$PROOF_BUNDLE"
say "installed $PROOF_BUNDLE with $w0 bundles written, the sync running"
# the run is started by the path unit; its line "Qualifying"/"plugins N" comes only after its minute of quiet
wait_for 300 qualified; got=$?
w1=$(bundles); still=$(syncs)
check "plugin-qualify-sync recorded it in its state within 5 minutes" test "$got" = 0
check "  ... and the sync was writing all that time: $((w1 - w0)) bundles more, $still sync running when it was qualified" test "$((w1 - w0))" -gt 0 -a "$still" = 1
check "  ... by a run of plugin-qualify-sync.service started after the install" test "$(qualify_runs "$q0")" -ge 1
journalctl -u plugin-qualify-sync.service --since "$q0" --no-pager -o cat | grep -E 'quiet|plugins [0-9]' | tail -n 4 | sed 's/^/   | /'

echo "-- a refresh cut short is taken up, not started again (#75)"
# the pass queued above goes first: left waiting, it takes the lock the stopped refresh frees and writes the missing
# bundles itself, and the refresh apt starts next finds nothing to write
systemctl stop omx-panel-sync.service
systemctl stop "$UNIT"; sleep 2
cut=$(bundles)
# the bundles there at the cut, and the moment: one written again has a marker newer than it
work=$(mktemp -d); find "$GEN" -maxdepth 2 -name .omx-modgui-sync | sort >"$work/kept"; touch "$work/cut"; sleep 1
check "stopped mid-run: $cut of $before bundles there, no stamp, no sync" test "$cut" -lt "$before" -a ! -e "$STAMP" -a "$(syncs)" = 0
t0=$(date +%s); r0=$(date '+%F %T')
apt-get install -y -qq "$PKG" >/dev/null 2>&1
check "the next apt returned in $(($(date +%s) - t0)) s and started the refresh again in the background" bash -c '[ "$1" -lt "$2" ] && systemctl -q is-active "$3"' _ "$(($(date +%s) - t0))" "$APT_MAX" "$UNIT"
wait_for $((N * 40 + 600)) test -e "$STAMP"
summary=$(journalctl -u "$UNIT" --since "$r0" --no-pager -o cat | grep -E '[0-9]+ written, [0-9]+ up to date' | tail -n 1)
[ -n "$summary" ] || summary=$(journalctl --since "$r0" --no-pager -o cat | grep -E 'omx-modgui-sync: [0-9]+ written, [0-9]+ up to date' | tail -n 1)
say "its summary: $summary"
written=$(sed -n 's/.*[^0-9]\([0-9]\{1,\}\) written.*/\1/p' <<<"$summary"); fresh=$(sed -n 's/.*[^0-9]\([0-9]\{1,\}\) up to date.*/\1/p' <<<"$summary")
# "up to date" is not the count of the bundles left alone: a bundle whose descriptor was replaced and that cannot be
# drawn from the new one stays where it is, counted with the ones with nothing to draw. The bundles themselves are read.
again=0; gone=0
while read -r m; do if [ ! -e "$m" ]; then gone=$((gone + 1)); elif [ "$m" -nt "$work/cut" ]; then again=$((again + 1)); fi; done <"$work/kept"
check "it wrote only what was missing (${written:-?} written, at most $((before - cut + 5))) and left the $cut that were there ($again written again, $gone gone; ${fresh:-?} up to date)" \
	test -n "$written" -a "${written:-999999}" -le "$((before - cut + 5))" -a "$again" = 0 -a "$gone" = 0
check "the stamp is written and every bundle is back ($(bundles) of $before)" test -s "$STAMP" -a "$(bundles)" -ge "$before"

echo "modgui-sync-device-check: $fails failed"
[ "$fails" = 0 ]
