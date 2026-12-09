#!/bin/bash
#******************************************************************************
# sbin/omx-modgui-look.sh over a stub omx-modgui-sync, a stub omx-panel and a
# stub dpkg-query: the MOD GUI look (omx-panel's modgui-look setting) is
# recorded once, in /etc/omx/modgui-look, and omx-modgui-sync (omx-panel) writes
# the MOD GUI bundles in it, in MODGUI_DIR (omx-modgui-<name>.lv2, marker
# .omx-modgui-sync); omx-plugins ships no MOD GUI (omx-plugins#122) and the
# package's own bundles in /usr/lib/lv2 are never written. The looks are the
# ones omx-panel declares (schema/modgui-looks.json), never a list of our own;
# an unknown look writes nothing; a sync that fails leaves the setting as it
# was; --apply (the apt hook) runs the sync only when omx-plugins changed since
# the look was applied. Runs anywhere: every path is a temporary directory.
#
#   tests/modgui-look-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=${SCRIPT:-$HERE/../sbin/omx-modgui-look.sh}
RECIPE=$HERE/../scripts/recipes/install_openmixer.sh

fails=0
FAILED_ONCE="${TMPDIR:-/tmp}/modgui-look-failed-once.$$"; export FAILED_ONCE
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/lv2/a.lv2" "$T/lv2/b.lv2" "$T/lv2/c.lv2" "$T/modgui" "$T/etc" "$T/var" "$T/schema"
# the package's own bundles, as omx-plugins-lv2 installs them: never written
for b in a b c; do echo packaged > "$T/lv2/$b.lv2/manifest.ttl"; done
packaged() { cat "$T"/lv2/*.lv2/* | tr '\n' ' '; find "$T/lv2" -mindepth 2 | wc -l; }
PACKAGED=$(packaged)

# omx-panel's declaration, as its package installs it
cat > "$T/schema/modgui-looks.json" <<'EOF'
{"setting": {"name": "modgui-look", "values": ["vintage", "console", "3d"], "default": "vintage",
 "env": "OMX_MODGUI_LOOK", "flag": "--look"}, "looks": {}}
EOF

# omx-panel: any call is logged; `modgui ... --out <dir>` writes there (as the real one does)
cat > "$T/bin/omx-panel" <<'EOF'
#!/bin/bash
echo "omx-panel $*" >> "$CALLS"
while [ $# -gt 0 ]; do
	case $1 in --look) look=$2; shift 2 ;; --out) out=$2; shift 2 ;; *) shift ;; esac
done
[ -n "${out:-}" ] && mkdir -p "$out" && echo "${look:-}" > "$out/look"
exit 0
EOF

# omx-modgui-sync (omx-panel#140): reads the look from $MODGUI_LOOK_FILE (first line) and writes
# $MODGUI_DIR/omx-modgui-<name>.lv2 with the marker; SYNC_FAIL=1 makes it fail to start
cat > "$T/bin/omx-modgui-sync" <<'EOF'
#!/bin/bash
[ -n "${SYNC_SLEEP:-}" ] && sleep "$SYNC_SLEEP"
echo "omx-modgui-sync $* MODGUI_LOOK_FILE=${MODGUI_LOOK_FILE:-} MODGUI_DIR=${MODGUI_DIR:-} LV2_PATH=${LV2_PATH:-}" >> "$CALLS"
[ "${SYNC_FAIL:-}" = 1 ] && { echo "omx-modgui-sync: python3-lilv is not installed" >&2; exit 1; }
look=$(head -n 1 "${MODGUI_LOOK_FILE:-/etc/omx/modgui-look}" 2>/dev/null)
for n in a b c; do
	d=$MODGUI_DIR/omx-modgui-$n.lv2
	mkdir -p "$d" && printf 'urn:%s\n--installed omx-plugins/%s --look %s\n' "$n" "$n" "$look" > "$d/.omx-modgui-sync"
	echo "${look:-default}" > "$d/look"
	# SYNC_FAIL_AFTER=1: the FIRST call dies after one bundle (the later ones are fine)
	if [ "${SYNC_FAIL_AFTER:-}" = 1 ] && [ ! -e "$FAILED_ONCE" ]; then
		: > "$FAILED_ONCE"; echo "omx-modgui-sync: no space left on device" >&2; exit 1
	fi
done
echo "omx-modgui-sync: 3 written, 0 up to date, 0 ship their own, 0 without a descriptor, 0 without controls, 0 with nothing to draw, 0 removed, 0 could not be drawn"
EOF

# dpkg-query: omx-plugins-lv2's file list (its bundles, and a file inside one) and its version
cat > "$T/bin/dpkg-query" <<'EOF'
#!/bin/bash
case "$*" in
"-L omx-plugins-lv2") printf '%s\n' /. "$LV2_DIR" "$LV2_DIR/a.lv2" "$LV2_DIR/a.lv2/manifest.ttl" "$LV2_DIR/b.lv2" "$LV2_DIR/c.lv2" ;;
"-W -f=\${Version} omx-plugins-lv2") printf '%s' "$PKGVER" ;;
*) exit 1 ;;
esac
EOF
chmod +x "$T/bin/omx-panel" "$T/bin/omx-modgui-sync" "$T/bin/dpkg-query"

export PATH=$T/bin:$PATH CALLS=$T/calls LV2_DIR=$T/lv2 MODGUI_DIR=$T/modgui PKGVER=1.0 \
	OMX_PANEL_LOOKS=$T/schema/modgui-looks.json OMX_MODGUI_LOOK_FILE=$T/etc/modgui-look \
	OMX_MODGUI_LOOK_STAMP=$T/var/modgui-look.applied OMX_MODGUI_SYNC_LOCK=$T/sync.lock \
	OMX_MODGUI_OLD_DIRS=$T/old ENVARS=$T/zynthian_envars.sh
unset LV2_PATH
run() { : > "$CALLS"; "$SCRIPT" "$@" > "$T/out" 2>&1; echo $? > "$T/rc"; }
rc() { test "$(cat "$T/rc")" = "$1"; }
looks() { cat "$T"/modgui/omx-modgui-{a,b,c}.lv2/look 2>/dev/null | tr '\n' ' '; }
nsync() { grep -c '^omx-modgui-sync' "$CALLS"; }
npanel() { grep -c '^omx-panel modgui' "$CALLS"; }
untouched() { test "$(packaged)" = "$PACKAGED"; }

# --- what the settings entry offers and shows
run --list
check "--list prints omx-panel's declared looks, in its order" test "$(cat "$T/out")" = "$(printf 'vintage\nconsole\n3d')"
run --show
check "--show with nothing recorded is the declared default" test "$(cat "$T/out")" = vintage

# --- setting a look
run console
check "setting console exits 0" rc 0
check "  ... runs omx-modgui-sync once" test "$(nsync)" = 1
check "  ... which reads the look from the recorded file (MODGUI_LOOK_FILE)" \
	grep -q "^omx-modgui-sync  MODGUI_LOOK_FILE=$T/etc/modgui-look MODGUI_DIR=$T/modgui LV2_PATH=\$" "$CALLS"
check "  ... the MODGUI_DIR bundles wear console" test "$(looks)" = "console console console "
check "  ... the package's own bundles in LV2_DIR are not written" untouched
check "  ... and omx-panel modgui is never run on them" test "$(npanel)" = 0
check "  ... the look is recorded" test "$(cat "$T/etc/modgui-look")" = console
check "  ... --show reads it back" bash -c '"$1" --show | grep -qx console' _ "$SCRIPT"
check "  ... the output names the look and the sync's summary" \
	bash -c 'grep -q "modgui-look console: applied" "$1" && grep -q "3 written" "$1"' _ "$T/out"

# --- an undeclared look writes nothing
run neon
check "an undeclared look exits 2" rc 2
check "  ... naming it and the declared ones" grep -q "neon.*vintage console 3d" "$T/out"
check "  ... no sync, no bundle touched" test "$(looks) $(nsync)" = "console console console  0"
check "  ... the recorded look stays" test "$(cat "$T/etc/modgui-look")" = console

# --- a sync that fails: the setting stays
SYNC_FAIL=1 run 3d
check "a sync that fails exits 1" rc 1
check "  ... naming omx-modgui-sync's reason" grep -q "python3-lilv" "$T/out"
check "  ... the recorded look stays" test "$(cat "$T/etc/modgui-look")" = console
check "  ... the package's own bundles are not written" untouched

# --- a sync that fails PART WAY: the bundles it already rewrote wear the new look, so it is put back
rm -f "$FAILED_ONCE"; SYNC_FAIL_AFTER=1 FAILED_ONCE=$FAILED_ONCE run 3d
check "a sync that fails after one bundle exits 1" rc 1
check "  ... the recorded look is back to console" test "$(cat "$T/etc/modgui-look")" = console
check "  ... a second sync ran in the old look (two calls)" test "$(nsync)" = 2
check "  ... every bundle wears console again" test "$(looks)" = "console console console "
check "  ... the restore left no .tmp file" test ! -e "$T/etc/modgui-look.tmp"

# --- --apply after a package update (the apt hook)
run --apply
check "--apply with omx-plugins unchanged exits 0 and calls nothing" test "$(cat "$T/rc") $(nsync)" = "0 0"
PKGVER=1.1 run --apply
check "--apply after an omx-plugins update runs omx-modgui-sync in the recorded look" \
	test "$(cat "$T/rc") $(nsync) $(looks)" = "0 1 console console console "
check "  ... and writes nothing in the package's bundles" bash -c 'test "$1" = 0' _ "$(npanel)"
untouched || bad "  ... the package's bundles changed under --apply"
PKGVER=1.1 run --apply
check "  ... and once done, a second --apply calls nothing" test "$(nsync)" = 0

# --- nothing recorded, no declaration
rm -f "$T/etc/modgui-look" "$T/var/modgui-look.applied"
run --apply
check "--apply with no look recorded runs omx-modgui-sync (its default look), writes no look, exit 0" \
	test "$(cat "$T/rc") $(nsync) $(test -e "$T/etc/modgui-look" && echo written)" = "0 1 "
OMX_PANEL_LOOKS=$T/none.json run console
check "no omx-panel looks declaration: refused, exit 1, naming where it looked" \
	bash -c 'test "$(cat "$1/rc")" = 1 && grep -q "$1/none.json" "$1/out"' _ "$T"
check "  ... nothing recorded, no sync" test ! -e "$T/etc/modgui-look" -a "$(nsync)" = 0
check "the package's own bundles were never written, through every run" untouched

# --- the recipe keeps a package update from undoing the look, without holding apt (#75)
# the hook command the recipe writes, as apt would run it (sh -c), with the recipe's ZYNTHIAN_SYS_DIR
HOOKCMD=$(grep '^hook=' "$RECIPE" | sed -e 's/^hook="DPkg::Post-Invoke { \\"//' -e 's/\\"; };"$//' -e "s|\$ZYNTHIAN_SYS_DIR|$HERE/..|g")
check "install_openmixer.sh writes an apt hook that runs the look script and never fails apt" \
	bash -c 'case "$1" in *omx-modgui-look.sh*"|| true"*) true ;; *) false ;; esac' _ "$HOOKCMD"

# systemd-run stub: logs each start; a unit name already running is refused (as systemd does); the
# command (its last two words) runs detached, as the unit would
cat > "$T/bin/systemd-run" <<'EOF'
#!/bin/bash
echo "systemd-run $*" >> "$SRUNS"
for a in "$@"; do case $a in --unit=*) unit=${a#--unit=} ;; esac; done
mkdir "$UNITS/$unit" 2>/dev/null || { echo "Unit $unit.service was already loaded" >&2; exit 1; }
cmd=${*: -2:1}; arg=${*: -1}
( "$cmd" "$arg" >/dev/null 2>&1; rmdir "$UNITS/$unit" ) >/dev/null 2>&1 </dev/null &
exit 0
EOF
chmod +x "$T/bin/systemd-run"
mkdir -p "$T/units" "$T/sysd"
export SRUNS=$T/sruns UNITS=$T/units OMX_SYSTEMD_DIR=$T/sysd OMX_MODGUI_LOOK_LOCK=$T/look.lock
: > "$SRUNS"; rm -f "$T/var/modgui-look.applied"; echo console > "$T/etc/modgui-look"; : > "$CALLS"
t0=$(date +%s%N)
SYNC_SLEEP=3 sh -c "$HOOKCMD"; hrc=$?
took=$(( ($(date +%s%N) - t0) / 1000000 ))   # milliseconds; no bc, which the CI image lacks
check "the apt hook returns at once (under 1 s) while the sync would take 3 s, exit 0" \
	test "$hrc" = 0 -a "$took" -lt 1000
check "  ... and asked systemd-run exactly once" test "$(grep -c '^systemd-run' "$SRUNS")" = 1
check "  ... low priority (Nice, idle CPU class) and --no-block" \
	bash -c 'grep -q -- "--no-block" "$1" && grep -q "Nice=19" "$1" && grep -q "CPUSchedulingPolicy=idle" "$1"' _ "$SRUNS"
sleep 0.5
SYNC_SLEEP=3 sh -c "$HOOKCMD"
check "a second hook while a refresh runs starts no second sync (the unit name is taken)" \
	bash -c 'test "$(grep -c "^omx-modgui-sync" "$1")" -le 1' _ "$CALLS"
sleep 4
check "  ... the one refresh ran to its end and wrote the stamp" \
	test "$(nsync) $(cat "$T/var/modgui-look.applied")" = "1 console 1.0"
sh -c "$HOOKCMD"; sleep 0.5
check "with the stamp current the hook starts nothing more" test "$(nsync)" = 1

# without systemd (chroot, image build): detached under flock, apt still returns at once
OMX_SYSTEMD_DIR=$T/nosystemd; export OMX_SYSTEMD_DIR
: > "$CALLS"; : > "$SRUNS"; rm -f "$T/var/modgui-look.applied"
t0=$(date +%s%N)
SYNC_SLEEP=3 sh -c "$HOOKCMD"; SYNC_SLEEP=3 sh -c "$HOOKCMD"
took=$(( ($(date +%s%N) - t0) / 1000000 ))   # milliseconds; no bc, which the CI image lacks
check "without systemd the hook still returns at once, and ran no systemd-run" \
	test "$took" -lt 1000 -a "$(grep -c "^systemd-run" "$SRUNS")" = 0
sleep 5
check "  ... two hooks, one refresh (flock)" test "$(nsync)" = 1

# --- the generated bundles have a folder of their own, declared once (#76)
OMX_SYSTEMD_DIR=$T/sysd; export OMX_SYSTEMD_DIR
DECLARED=$(env -u MODGUI_DIR "$SCRIPT" --dir)
check "--dir names the generated bundles' folder, and it is not /usr/local/lib/lv2 (where plugins are installed)" \
	bash -c 'case "$1" in /usr/local/lib/lv2 | "") false ;; /*) true ;; *) false ;; esac' _ "$DECLARED"
check "update_zynthian_sys.sh puts on LV2_PATH the folder --dir names, not one of its own" \
	bash -c 'grep -q "^OMX_GENERATED_LV2=.*omx-modgui-look.sh\" --dir" "$1" && grep -q "^LV2_PATH=.*\${OMX_GENERATED_LV2:+\$OMX_GENERATED_LV2:}" "$1" && ! grep -q "$2" "$1"' \
	_ "$HERE/../scripts/update_zynthian_sys.sh" "$DECLARED"
DROPIN=$HERE/../etc/systemd/omx-panel-sync.service.d/zynthian.conf
check "omx-panel-sync.service writes there too (MODGUI_DIR, filled by update_zynthian_sys.sh)" \
	bash -c 'grep -qx "Environment=MODGUI_DIR=#OMX_GENERATED_LV2#" "$1" && grep -q "s/#OMX_GENERATED_LV2#/" "$2"' _ "$DROPIN" "$HERE/../scripts/update_zynthian_sys.sh"

# a sync here reads Zynthian's LV2_PATH (apt and a transient unit have none of their own) and writes in the folder
echo "export LV2_PATH=\"/usr/lib/lv2:$T/modgui:/zynthian/zynthian-plugins/lv2\"" > "$T/zynthian_envars.sh"
rm -f "$T/var/modgui-look.applied"; run --apply
check "a sync gets Zynthian's LV2_PATH from zynthian_envars.sh and MODGUI_DIR" \
	grep -q "MODGUI_DIR=$T/modgui LV2_PATH=/usr/lib/lv2:$T/modgui:/zynthian/zynthian-plugins/lv2\$" "$CALLS"
echo 'export LV2_PATH="/usr/lib/lv2:/usr/local/lib/lv2"' > "$T/zynthian_envars.sh"
rm -f "$T/var/modgui-look.applied"; run --apply
check "an LV2_PATH without the folder: refused (exit 1) saying so, no sync, no stamp" \
	bash -c 'test "$(cat "$1/rc")" = 1 && grep -q "is not on LV2_PATH" "$1/out" && test "$2" = 0 && test ! -e "$1/var/modgui-look.applied"' _ "$T" "$(nsync)"
rm -f "$T/zynthian_envars.sh"

# --- the bundles an older image generated in /usr/local/lib/lv2 move as they are; a plugin stays
rm -rf "$T/modgui" "$T/old"; mkdir -p "$T/old/omx-modgui-x.lv2" "$T/old/omx-complement-y.lv2" "$T/old/plugin.lv2" "$T/old/omx-modgui-notours.lv2"
echo urn:x > "$T/old/omx-modgui-x.lv2/.omx-modgui-sync"; echo gui > "$T/old/omx-modgui-x.lv2/modgui.ttl"
echo urn:y > "$T/old/omx-complement-y.lv2/.omx-complement-sync"
echo plugin > "$T/old/plugin.lv2/manifest.ttl"; echo theirs > "$T/old/omx-modgui-notours.lv2/manifest.ttl"
touch -d '2026-01-02 03:04:05' "$T/old/omx-modgui-x.lv2/modgui.ttl"
run --migrate
check "--migrate moves the two marked bundles and says so: $(cat "$T/out")" \
	bash -c 'test -f "$1/modgui/omx-modgui-x.lv2/.omx-modgui-sync" -a -f "$1/modgui/omx-complement-y.lv2/.omx-complement-sync" && grep -q "2 generated bundles moved" "$1/out"' _ "$T"
check "  ... as they are: the file's time is kept, so the sync finds it up to date and draws nothing" \
	test "$(date -r "$T/modgui/omx-modgui-x.lv2/modgui.ttl" +%F_%T)" = 2026-01-02_03:04:05
check "  ... a plugin, and a bundle without our marker, stay where they are" \
	bash -c 'test "$(ls "$1/old" | tr "\n" " ")" = "omx-modgui-notours.lv2 plugin.lv2 "' _ "$T"
run --migrate
check "  ... a second --migrate moves nothing and says nothing" test ! -s "$T/out"
check "  ... and it called no sync and no omx-panel" test "$(nsync) $(npanel)" = "0 0"

# --- one sync at a time, whoever starts it: the lock omx-panel-sync.service holds too (#75)
check "omx-panel-sync.service runs under flock on the lock this script's default names" \
	bash -c 'lock=$(env -u OMX_MODGUI_SYNC_LOCK sed -n "s/^SYNC_LOCK=\${OMX_MODGUI_SYNC_LOCK:-\(.*\)}$/\1/p" "$2"); test -n "$lock" && grep -qx "ExecStart=/usr/bin/flock $lock /usr/bin/omx-panel-sync" "$1" && grep -qx "ExecStart=" "$1"' \
	_ "$DROPIN" "$SCRIPT"
rm -f "$T/var/modgui-look.applied"; : > "$CALLS"
flock "$T/sync.lock" sleep 2 &
sleep 0.3
"$SCRIPT" --apply > "$T/out" 2>&1 &
sleep 1
check "while another sync holds the lock (as omx-panel-sync.service would), --apply has started none" test "$(grep -c '^omx-modgui-sync' "$CALLS")" = 0
wait
check "  ... and runs its own once the lock is free, then writes the stamp" \
	bash -c 'test "$(grep -c "^omx-modgui-sync" "$1")" = 1 && test -s "$2"' _ "$CALLS" "$T/var/modgui-look.applied"

# --- on a running system the recipe starts the refresh as apt does; an image build (no systemd) runs it there
check "install_openmixer.sh: --apply-background where systemd runs, --apply in the foreground only where it does not" \
	bash -c 'awk "/^if \\[ -d \"\\\$SYSTEMD_RUNNING\" \\]; then\$/ {a=NR} a && NR==a+1 && /--apply-background\$/ {b=1} a && NR==a+2 && /^elif out=.*--apply 2>&1\\); then\$/ {c=1} END {exit !(b && c)}" "$1" && test "$(grep -c -- "omx-modgui-look.sh\" --apply 2>&1" "$1")" = 1' _ "$RECIPE"

echo "modgui-look-check: $fails failed"
[ "$fails" = 0 ]
