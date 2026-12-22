#!/bin/bash
#******************************************************************************
# scripts/recipes/install_openmixer.sh on a device, with the package tools
# stubbed: a fresh install gets the defaults, and a config that already exists
# is not rewritten to match them. The recipe adds ZYNTHIAN_PLUGIN_ENGINE and
# ZYNTHIAN_MODHOST_BACKEND to a zynthian_envars.sh it finds (a stock device);
# it does not change a plugin-hostd.conf it finds, nor rewrite lv2_worker; it enables
# the qualification sync units whenever plugin-qualify is installed.
# A name on config/openmixer-packages that the channel does not serve yet is left
# out of the install and named; a real apt failure still fails.
#
# Container only (it writes /etc/tmpfiles.d), as root:
#
#   podman run --rm -v $PWD:/src:ro debian:trixie bash -c \
#     'cp -a /src /w && /w/tests/install-openmixer-check.sh'
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
SYS=$HERE/..
[ -f /run/.containerenv ] || [ -f /.dockerenv ] || [ -n "$OMX_CHECK_IN_CONTAINER" ] ||
	{ echo "container only: it writes /etc/tmpfiles.d"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run it as root"; exit 2; }

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
conf() { sed -n "s/^$2[[:space:]]\{1,\}//p" "$1" | tail -n 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" /var/lib/omx
stub() { printf '#!/bin/bash\n%s\n' "$2" >"$work/bin/$1"; chmod +x "$work/bin/$1"; }
stub dpkg "case \"\$1\" in --print-architecture) echo amd64 ;; --compare-versions) exec $(command -v dpkg) \"\$@\" ;; esac"
stub dpkg-query 'case "$*" in *Status*) printf "install ok installed" ;; *jackd2) printf "${JACKD2_VERSION:-1.0}" ;; *linuxsampler|*linuxsampler-lv2) printf "${LINUXSAMPLER_VERSION:-5:2.1.1-1kxstudio2}" ;; *omx-zynthian-gui) printf "${ZGUI_VERSION:-}" ;; *openmixer-release) printf "${RELEASE_VERSION:-1-11}" ;; -L*) ;; *) printf 1.0 ;; esac'
stub apt-get 'echo "$*" >>"$APT_LOG"; exit 0'
stub plugin-hostd 'exit 0'
stub omx-clap-scan 'exit 0'
stub systemctl 'echo "$*" >>"$SYSTEMCTL_LOG"; case "$1" in is-enabled) echo disabled; exit 1 ;; esac'

recipe() {
	PATH="$work/bin:$PATH" SYSTEMCTL_LOG="$work/systemctl.log" APT_LOG="$work/apt.log" APT_PIN="$work/apt-pin" LS_APT_PIN="$work/ls-apt-pin" \
		TESTING_SOURCE="$work/openmixer-testing.sources" \
		ZYNTHIAN_SYS_DIR=$SYS ZYNTHIAN_CONFIG_DIR=$work/config ZYNTHIAN_MY_DATA_DIR=$work/my-data \
		SYSTEM_UNIT_DIRS="$work/units-a $work/units-b" \
		QUALIFY_CONF=$work/qualify.conf OMX_PANEL_BASE=${OMX_PANEL_BASE:-$work/no-base} \
		"${RECIPE:-$SYS/scripts/recipes/install_openmixer.sh}" "$@" >"$work/recipe.log" 2>&1
	echo $? >"$work/recipe.rc"
}
fresh() {
	rm -rf "$work/config" "$work/my-data" "$work/qualify.conf" "$work/systemctl.log" "$work/apt.log" "$work/apt-pin" "$work/ls-apt-pin" "$work/openmixer-testing.sources" "$work/units-a" "$work/units-b"
	mkdir -p "$work/config"
}

echo "== a fresh install: no config yet"
fresh
recipe
check "plugin-hostd.conf is installed from config/plugin-hostd.conf" cmp -s "$SYS/config/plugin-hostd.conf" "$work/config/plugin-hostd.conf"
check "the packages step is marked done" grep -qx packages "$work/config/openmixer-defaults"

echo "== a config that already exists is left as it is"
fresh
printf 'export ZYNTHIAN_MODHOST_BACKEND="jack_load"\nexport LV2_PATH="/usr/lib/lv2"\n' >"$work/config/zynthian_envars.sh"
printf 'lv2_worker auto\nrequire_pins 0\nstate_root /run/plugin-hostd\n' >"$work/config/plugin-hostd.conf"
cp "$work/config/plugin-hostd.conf" "$work/phd.before"
recipe
check "lv2_worker auto is not rewritten" test "$(conf "$work/config/plugin-hostd.conf" lv2_worker)" = auto
check "require_pins 0 is not changed to 1" test "$(conf "$work/config/plugin-hostd.conf" require_pins)" = 0
check "no key is added to plugin-hostd.conf (only the plugin directories, written by omx-search-paths.sh)" \
	test "$(grep -c -e '^pin_mode' -e '^pin_file' -e '^qualification_dir' -e '^descriptor_dir' "$work/config/plugin-hostd.conf")" = 0
check "ZYNTHIAN_PLUGIN_ENGINE is added to the existing zynthian_envars.sh" grep -qx 'export ZYNTHIAN_PLUGIN_ENGINE="plugin-hostd"' "$work/config/zynthian_envars.sh"
check "ZYNTHIAN_MODHOST_BACKEND is set to plugin-hostd in it" grep -qx 'export ZYNTHIAN_MODHOST_BACKEND="plugin-hostd"' "$work/config/zynthian_envars.sh"
check "the other lines of zynthian_envars.sh stay" grep -qx 'export LV2_PATH="/usr/lib/lv2"' "$work/config/zynthian_envars.sh"
check "the envars step is recorded" grep -qx envars "$work/config/openmixer-defaults"
check "the report says mod-host was not restarted" grep -q "were not restarted" "$work/recipe.log"

echo "== a config naming pin_file: plugin-hostd 0.22.5 and later refuse the line and do not start"
fresh
printf 'require_pins 1\npin_mode first-use\npin_file /var/lib/omx/qualified.pins\nstate_root /run/plugin-hostd\n' >"$work/config/plugin-hostd.conf"
recipe
check "config/plugin-hostd.conf names no pin_file" test -z "$(conf "$SYS/config/plugin-hostd.conf" pin_file)"
check "the device's pin_file line is taken out" test -z "$(conf "$work/config/plugin-hostd.conf" pin_file)"
check "and kept as a comment saying why" grep -q '^# pin_file /var/lib/omx/qualified.pins' "$work/config/plugin-hostd.conf"
check "its other settings stay" test "$(conf "$work/config/plugin-hostd.conf" require_pins)" = 1 -a \
	"$(conf "$work/config/plugin-hostd.conf" pin_mode)" = first-use
check "the recipe says it" grep -q "pin_file" "$work/recipe.log"
recipe
check "a second run changes nothing more" test "$(grep -c '^# pin_file' "$work/config/plugin-hostd.conf")" = 1

echo "== a qualify.conf naming pin_file or hostd_port: plugin-qualify 0.23 refuses them and no sync runs"
fresh
printf 'hostd_conf /zynthian/config/plugin-hostd.conf\npin_file /var/lib/omx/qualified.pins\ndescriptor_dir /var/lib/omx/descriptors\nhostd_port 5555\n' >"$work/qualify.conf"
mkdir -p /var/lib/omx /etc/tmpfiles.d; : >/var/lib/omx/qualified.pins; : >/etc/tmpfiles.d/omx-qualified-pins.conf
recipe
check "config/qualify.conf names no pin_file and no hostd_port" \
	test -z "$(conf "$SYS/config/qualify.conf" pin_file)$(conf "$SYS/config/qualify.conf" hostd_port)"
check "the device's pin_file and hostd_port lines are taken out" \
	test -z "$(conf "$work/qualify.conf" pin_file)$(conf "$work/qualify.conf" hostd_port)"
check "and kept as comments saying why" test "$(grep -c '^# \(pin_file\|hostd_port\) .*refuses it' "$work/qualify.conf")" = 2
check "its other settings stay" test "$(conf "$work/qualify.conf" descriptor_dir)" = /var/lib/omx/descriptors
check "the old pin file and its tmpfiles line are removed" \
	sh -c '! [ -e /var/lib/omx/qualified.pins ] && ! [ -e /etc/tmpfiles.d/omx-qualified-pins.conf ]'
recipe
check "a second run changes nothing more" test "$(grep -c '^# \(pin_file\|hostd_port\) ' "$work/qualify.conf")" = 2

echo "== plugin-qualify installed: the sync units are enabled"
fresh
recipe
check "plugin-qualify-sync.timer is enabled" grep -qx 'enable plugin-qualify-sync.timer' "$work/systemctl.log"
check "plugin-qualify-sync.path is enabled" grep -qx 'enable plugin-qualify-sync.path' "$work/systemctl.log"
check "no message about a plugin-qualify with no sync" bash -c '! grep -q "no qualification sync" "$1"' _ "$work/recipe.log"
check "the step is marked done" grep -qx qualify-sync "$work/config/openmixer-defaults"

echo "== the spool's system unit: enabled when plugin-qualify ships it, nothing when it does not (plugin-qualify#241)"
fresh
recipe
check "an older plugin-qualify (no system unit): the unit is not enabled" bash -c '! grep -q "plugin-qualify-spool-system" "$1"' _ "$work/systemctl.log"
check "an older plugin-qualify: no linger" bash -c '! grep -q "linger" "$1"' _ "$work/systemctl.log"
check "an older plugin-qualify: the step is not marked, a later upgrade is picked up" bash -c '! grep -qx qualify-spool-system "$1"' _ "$work/config/openmixer-defaults"
check "an older plugin-qualify: the run still succeeds" test "$(cat "$work/recipe.rc")" = 0
mkdir -p "$work/units-b"
touch "$work/units-b/plugin-qualify-spool-system.service"
recipe
check "the unit present: it is enabled" grep -qx 'enable plugin-qualify-spool-system.service' "$work/systemctl.log"
check "the unit present: the report says so" grep -q "enabled plugin-qualify-spool-system.service" "$work/recipe.log"
check "the unit present: no linger, no user-unit change" bash -c '! grep -q "linger\|--user" "$1"' _ "$work/systemctl.log"
check "the unit present: the step is marked done" grep -qx qualify-spool-system "$work/config/openmixer-defaults"
rm -f "$work/systemctl.log"
recipe
check "a second run does not enable it again" bash -c '! grep -q "plugin-qualify-spool-system" "$1"' _ "$work/systemctl.log"

echo "== jackd2: the apt pin, and Debian's jackd2 replaced by the channel's"
fresh
recipe
check "the apt pin is installed from etc/apt/preferences.d/openmixer-jackd2" cmp -s "$SYS/etc/apt/preferences.d/openmixer-jackd2" "$work/apt-pin"
check "the pin prefers the OpenMixer channel's jackd2 and libjack" \
	grep -qx 'Pin: release o=OpenMixer' "$work/apt-pin"
check "Debian's jackd2 (no +omx) is replaced from the channel" grep -q 'install jackd2 libjack-jackd2-0$' "$work/apt.log"
check "a channel with no fixed jackd2 yet is said, not hidden" grep -q "serves no jackd2 with the metadata fix yet" "$work/recipe.log"
fresh
JACKD2_VERSION=1.9.22~dfsg-4+omx1 recipe
check "the channel's jackd2 (+omx) is not installed again" bash -c '! grep -qs "install jackd2" "$1"' _ "$work/apt.log"
echo junk >"$work/apt-pin"
recipe
check "a changed apt pin is put back" cmp -s "$SYS/etc/apt/preferences.d/openmixer-jackd2" "$work/apt-pin"

echo "== linuxsampler: the apt pin, and KXStudio's LinuxSampler replaced by the channel's"
fresh
recipe
check "the apt pin is installed from etc/apt/preferences.d/openmixer-linuxsampler" \
	cmp -s "$SYS/etc/apt/preferences.d/openmixer-linuxsampler" "$work/ls-apt-pin"
check "the pin prefers the OpenMixer channel's linuxsampler and linuxsampler-lv2" \
	bash -c 'grep -qx "Pin: release o=OpenMixer" "$1" && grep -qx "Package: linuxsampler linuxsampler-lv2" "$1"' _ "$work/ls-apt-pin"
check "KXStudio's linuxsampler and linuxsampler-lv2 (no +omx) are replaced from the channel" \
	grep -q 'install linuxsampler linuxsampler-lv2$' "$work/apt.log"
check "a channel with no fixed linuxsampler yet is said, not hidden" \
	grep -q "serves no linuxsampler with the SFZ fix r3593 yet" "$work/recipe.log"
fresh
LINUXSAMPLER_VERSION=5:2.1.1-1kxstudio2+omx1 recipe
check "the channel's linuxsampler (+omx) is not installed again" bash -c '! grep -qs "install linuxsampler" "$1"' _ "$work/apt.log"
check "jackd2 is still replaced when linuxsampler is the channel's" grep -q 'install jackd2 libjack-jackd2-0$' "$work/apt.log"
echo junk >"$work/ls-apt-pin"
recipe
check "a changed linuxsampler apt pin is put back" cmp -s "$SYS/etc/apt/preferences.d/openmixer-linuxsampler" "$work/ls-apt-pin"

echo "== omx-zynthian-gui: Zynthian's default plugins' GUIs staged from the base, installed when they change"
# one Zynthian plugin bundle, the base, and omx-panel gui-stage staging it (omx-panel's section 6)
mkdir -p "$work/lv2/zyn.lv2"
echo '<urn:zyn> a lv2:Plugin ; lv2:binary <zyn.so> .' >"$work/lv2/zyn.lv2/manifest.ttl"
echo binary >"$work/lv2/zyn.lv2/zyn.so"
echo base >"$work/panel.sqlite"
stub omx-panel '[ "$1" = gui-stage ] || exit 2
while [ $# -gt 0 ]; do case $1 in --out) out=$2 ;; esac; shift; done
sha=$(sha256sum "'"$work"'/lv2/zyn.lv2/zyn.so" | cut -d" " -f1)
mkdir -p "$out/$sha/modgui" "$out/$sha/lv2ui" && echo m >"$out/$sha/modgui/modgui.ttl" && echo u >"$out/$sha/lv2ui/manifest.ttl"
echo "{\"plugins\": [{\"sha256\": \"$sha\"}]}" >"$out/keys.json"'
zgui() { grep -o 'install [^ ]*omx-zynthian-gui_[^ ]*_all\.deb' "$work/apt.log" 2>/dev/null; }
fresh
printf 'export LV2_PATH="%s"\n' "$work/lv2" >"$work/config/zynthian_envars.sh"
OMX_PANEL_BASE=$work/panel.sqlite recipe
check "the recipe builds omx-zynthian-gui and installs it" test -n "$(zgui)"
version=$(zgui | sed 's/.*omx-zynthian-gui_\(.*\)_all\.deb/\1/')
check "the version installed is the base's and the key record's" bash -c '[[ $1 == 1.0+k[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f] ]]' _ "$version"
check "the report names it and how many were staged" grep -q "installed omx-zynthian-gui $version (1 of 1 plugins staged)" "$work/recipe.log"
: >"$work/apt.log"
ZGUI_VERSION=$version OMX_PANEL_BASE=$work/panel.sqlite recipe
check "the same set over the same base is not installed again" test -z "$(zgui)"
check "and the report does not name it" bash -c '! grep -q omx-zynthian-gui "$1"' _ "$work/recipe.log"
: >"$work/apt.log"
recipe
check "no base: no package is installed" test -z "$(zgui)"
check "no base: the report says why it was not built" grep -q "note: omx-zynthian-gui not built: .*no base at $work/no-base" "$work/recipe.log"
check "no base: the image build goes on (the recipe exits 0)" test "$(cat "$work/recipe.rc")" = 0

echo "== the testing source: openmixer-release brought to 1-11, the Enabled line left as it is"
fresh
RELEASE_VERSION=1-10 recipe
check "openmixer-release 1-10 is upgraded (1-11 adds the testing source)" grep -q 'install openmixer-release$' "$work/apt.log"
check "a release with no testing source yet is said, not hidden" grep -q "no OpenMixer testing source yet" "$work/recipe.log"
fresh
printf 'Enabled: no\nTypes: deb\n' >"$work/openmixer-testing.sources"
recipe
check "openmixer-release 1-11 is not installed again" bash -c '! grep -qs "install openmixer-release" "$1"' _ "$work/apt.log"
check "a disabled testing source stays disabled" grep -qx 'Enabled: no' "$work/openmixer-testing.sources"
check "a disabled testing source is not reported" bash -c '! grep -q "testing source" "$1"' _ "$work/recipe.log"
fresh
printf 'Enabled: yes\nTypes: deb\n' >"$work/openmixer-testing.sources"
recipe
check "an enabled testing source stays enabled" grep -qx 'Enabled: yes' "$work/openmixer-testing.sources"
check "an enabled testing source is reported" grep -q "testing source is enabled" "$work/recipe.log"

echo "== the example snapshots"
fresh
recipe
bank="$work/my-data/snapshots/001-OpenMixer examples"
n=0
for f in "$SYS"/examples/*/[0-9][0-9][0-9]-*.zss; do
	n=$((n + 1))
	check "the example $(basename "$f") is in the snapshot bank" cmp -s "$f" "$bank/$(basename "$f")"
done
check "there is an example to copy" test "$n" -gt 0
check "the examples step is recorded" grep -qx examples "$work/config/openmixer-defaults"
first=$(ls "$SYS"/examples/*/[0-9][0-9][0-9]-*.zss | head -n 1)
echo '{"edited": true}' >"$bank/$(basename "$first")"
sed -i '/^examples$/d' "$work/config/openmixer-defaults"
recipe
check "an example of that name already in the bank stays (the user's edit)" grep -q '"edited"' "$bank/$(basename "$first")"
check "and the report says it was kept" grep -q "kept: one of that name is in" "$work/recipe.log"

echo "== a name the channel does not serve yet: apt refuses a whole command for one such name"
# apt with a served list (one name per line) and an installed list; every other package tool answers as above
installed=$work/installed
served=$work/served
stub apt-cache '[ "$1" = policy ] || exit 2
if grep -qx "$2" "'"$installed"'"; then printf "%s:\n  Installed: 1.0\n  Candidate: 1.0\n" "$2"
elif grep -qx "$2" "'"$served"'"; then printf "%s:\n  Installed: (none)\n  Candidate: 1.0\n" "$2"
elif [ -n "$KNOWN_NOT_SERVED" ]; then printf "%s:\n  Installed: (none)\n  Candidate: (none)\n" "$2"; fi'
stub dpkg-query 'p=${!#}
case "$p" in openmixer-release|jackd2|fonts-inter) ;; *) grep -qx "$p" "'"$installed"'" || exit 1 ;; esac
case "$*" in *Status*) printf "install ok installed" ;; *openmixer-release*) printf 1-11 ;; *) printf 1.0 ;; esac'
stub apt-get 'echo "$*" >>"$APT_LOG"
case " $* " in
*" update "*) case "$UPDATE_FAILS $*" in "any "*Error-Mode=any*|"hard "*) exit 100 ;; esac; exit 0 ;;
*" install "*) ;;
*) exit 0 ;;
esac
names=$(sed "s/.* install //" <<<"$*")
for p in $names; do
	case "$p" in jackd2|libjack*|openmixer-release|/*) continue ;; esac
	grep -qx "$p" "'"$served"'" || { echo "E: Unable to locate package $p" >&2; exit 100; }
	[ "$p" = "$BROKEN" ] && { echo "E: Unable to correct problems, you have held broken packages." >&2; exit 100; }
done
for p in $names; do echo "$p" >>"'"$installed"'"; done'

names=$(sed 's/#.*//' "$SYS/config/openmixer-packages" | xargs)
# the last name of the list and one in its middle: a rule that knows only the last or the first is red
set -- $names
gone_last=${!#}
gone_mid=${7}
rest=$(tr ' ' '\n' <<<"$names" | grep -vx -e "$gone_last" -e "$gone_mid" | xargs)
channel() { fresh; : >"$installed"; tr ' ' '\n' <<<"$1" >"$served"; }
# the names of each install command of the list's packages, one command a line
list_installs() { grep ' install ' "$work/apt.log" | sed 's/.* install //' | grep -E "(^| )($(tr ' ' '|' <<<"$names"))( |\$)"; }
has_all() { local p; for p in $1; do grep -qx "$p" "$installed" || return 1; done; }
packages_done() { grep -qx packages "$work/config/openmixer-defaults"; }
note_of() { grep "^  note: .*$1" "$work/recipe.log"; }

channel "$names"
recipe
check "all served: one install command, the whole list" test "$(list_installs)" = "$names"
check "all served: one apt index update before it" test "$(sed '/ install .*'"${names%% *}"'/q' "$work/apt.log" | grep -c ' update$')" = 1
check "all served: exit 0, the step done, no name left out" \
	bash -c '[ "$1" = 0 ] && grep -qx packages "$2" && ! grep -q "left out\|no version of" "$3"' _ "$(cat "$work/recipe.rc")" "$work/config/openmixer-defaults" "$work/recipe.log"

# what the recipe does with two names missing, as a function: the sabotage arm runs it too
unserved_arm() {
	channel "$rest"
	recipe
	has_all "$rest" && [ "$(list_installs)" = "$rest" ] &&
		[ "$(note_of 'left out' | wc -l)" = 1 ] && note_of 'left out' | grep -q " $gone_mid $gone_last "
}
for known in "" 1; do
	export KNOWN_NOT_SERVED=$known
	what="$gone_mid and $gone_last ${known:+known to apt with no candidate}${known:-unknown to apt}"
	what=${what%1}
	check "$what: every other name is installed in one command, one note names both" unserved_arm
	check "$what: exit 0 (the image build stops on any other)" test "$(cat "$work/recipe.rc")" = 0
	check "$what: neither is reported as installed" bash -c '! grep -Eq "^  installed ($1|$2) " "$3"' _ "$gone_mid" "$gone_last" "$work/recipe.log"
	check "$what: the jackd2 pin step still runs" test -s "$work/apt-pin"
	check "$what: the step is not marked done" bash -c '! grep -qx packages "$1"' _ "$work/config/openmixer-defaults"
done
unset KNOWN_NOT_SERVED
: >"$work/apt.log"
recipe
check "run again, still not served: named again, no install command for them" \
	bash -c '[ -z "$1" ] && grep -q "left out: $2 $3 " "$4"' _ "$(list_installs)" "$gone_mid" "$gone_last" "$work/recipe.log"
tr ' ' '\n' <<<"$names" >"$served"
: >"$work/apt.log"
recipe
check "once served, the next run installs them, and only them" test "$(list_installs)" = "$gone_mid $gone_last"
check "and the step is done" packages_done
channel "$rest"
echo packages >"$work/config/openmixer-defaults"
recipe --upgrade
check "--upgrade: the others in one command, both named, exit 0" \
	bash -c '[ "$1" = "$2" ] && grep -q "left out: $3 $4 " "$5" && [ "$6" = 0 ]' _ "$(list_installs)" "$rest" "$gone_mid" "$gone_last" "$work/recipe.log" "$(cat "$work/recipe.rc")"
check "--upgrade: a step done before is open again, so a plain run asks too" bash -c '! grep -qx packages "$1"' _ "$work/config/openmixer-defaults"

echo "== a real failure is still a failure"
failed_as_before() { [ "$(cat "$work/recipe.rc")" = 1 ] && ! packages_done && [ ! -e "$work/apt-pin" ]; }
channel "$names"
BROKEN=$gone_mid recipe
check "a dependency error: exit 1, the step not done, the jackd2 step skipped" failed_as_before
check "and the report says it" note_of "the OpenMixer packages did not install"
channel "$rest"
BROKEN=${rest%% *} recipe
check "a dependency error with names not served too: exit 1, and they are named" \
	bash -c '[ "$1" = 1 ] && grep -q "note: .*left out: $2 $3" "$4"' _ "$(cat "$work/recipe.rc")" "$gone_mid" "$gone_last" "$work/recipe.log"
channel "$names"
UPDATE_FAILS=hard recipe
check "apt-get update fails: exit 1, no install command" bash -c '[ "$1" = 1 ] && [ -z "$2" ]' _ "$(cat "$work/recipe.rc")" "$(list_installs)"
channel ""
UPDATE_FAILS=any recipe
check "no answer from the channel and no index (apt-get update itself exits 0): exit 1, never 'not served'" \
	bash -c '[ "$1" = 1 ] && ! grep -q "not served by" "$2"' _ "$(cat "$work/recipe.rc")" "$work/recipe.log"
check "and the names are in the note" note_of "did not answer .*$gone_mid .*$gone_last "
channel "$names"
UPDATE_FAILS=any recipe
check "another source does not answer, the list has candidates: installed, exit 0, as before" \
	bash -c '[ "$1" = "$2" ] && [ "$3" = 0 ]' _ "$(list_installs)" "$names" "$(cat "$work/recipe.rc")"

echo "== sabotage: the recipe with every name taken as served"
sed 's/if has_candidate "$p"; then/if true; then/' "$SYS/scripts/recipes/install_openmixer.sh" >"$work/sabotaged.sh"
chmod +x "$work/sabotaged.sh"
check "the sabotage changed the recipe" bash -c '! cmp -s "$1" "$2"' _ "$SYS/scripts/recipes/install_openmixer.sh" "$work/sabotaged.sh"
sabotaged() { RECIPE=$work/sabotaged.sh unserved_arm; }
if sabotaged; then bad "sabotaged, the arm still passes: it proves nothing"; else ok "sabotaged, nothing of the list installs ($(wc -l <"$installed") names) and the arm is red"; fi

[ "$fails" = 0 ] && echo "install-openmixer: all checks passed" || echo "install-openmixer: $fails checks failed"
exit "$fails"
