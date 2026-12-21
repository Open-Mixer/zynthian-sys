#!/bin/bash
#******************************************************************************
# Check that OpenMixer is the default install: packages, repository, units,
# config keys, envars defaults and LV2_PATH, after a new image's setup, and
# that running the update again changes nothing.
#
# Container only: it rewrites /zynthian/config, /etc/omx and /etc/systemd.
# Needs debian:trixie (arm64 in CI; the refusal below is checked only where the machine is not arm64) with openmixer-release, the packages
# config/openmixer-packages lists and those of config/openmixer-packages-optional
# the cell serves (scripts/omx-packages.sh) installed, and this tree copied to
# /zynthian/zynthian-sys:
#
#   podman run --rm -v $PWD:/src:ro <image> bash -c \
#     'cp -a /src /zynthian/zynthian-sys && /zynthian/zynthian-sys/tests/default-install-check.sh'
#******************************************************************************

SYS_DIR=/zynthian/zynthian-sys
CONFIG_DIR=/zynthian/config
ENVARS="$CONFIG_DIR/zynthian_envars.sh"
PHD_CONF="$CONFIG_DIR/plugin-hostd.conf"
QUALIFY_CONF=/etc/omx/qualify.conf
# shellcheck source=../scripts/omx-packages.sh
. "$SYS_DIR/scripts/omx-packages.sh"
optional=$(omx_packages_optional_served)
PACKAGES="openmixer-release $(omx_packages_required)${optional:+ $optional}"
PIANOTEQ_DIR=/zynthian/zynthian-sw/pianoteq/arm-64bit

fails=0
checks=0
ok() { checks=$((checks + 1)); echo "ok   $*"; }
bad() { checks=$((checks + 1)); fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

[ -f /run/.containerenv ] || [ -f /.dockerenv ] || [ -n "$OMX_CHECK_IN_CONTAINER" ] ||
	{ echo "container only: it rewrites /zynthian/config and /etc"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run it as root"; exit 2; }
[ -x "$SYS_DIR/scripts/update_zynthian_sys.sh" ] || { echo "copy this tree to $SYS_DIR"; exit 2; }
for p in $PACKAGES; do
	dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "ok installed" || { echo "missing package: $p"; exit 2; }
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The package's qualify.conf sets nothing: every line a comment
sed 's/^\([[:space:]]*[^#[:space:]]\)/#\1/' "$QUALIFY_CONF" >"$work/qualify.conf.package"
mkdir -p /zynthian/zynthian-my-data /zynthian/zynthian-data /zynthian/zynthian-ui /zynthian/zynthian-plugins/lv2

# shellcheck disable=SC1090
envar() { (set +u; . "$1" >/dev/null 2>&1; eval "echo \"\${$2}\""); }
conf() { sed -n "s/^$2[[:space:]]\{1,\}//p" "$1" | tail -n 1; }
dirs_of() { tr ':' '\n' | sed -e 's|//*|/|g' -e 's|/$||' | awk 'NF && !seen[$0]++'; }
update() {
	(cd "$SYS_DIR/scripts" && ZYNTHIAN_SYS_DIR=$SYS_DIR ./update_zynthian_sys.sh) >"$work/update.log" 2>&1
	sed -n '/^OpenMixer defaults/,$p' "$work/update.log" | sed 's/^/   | /'
}
state_sum() {
	sha256sum "$ENVARS" "$PHD_CONF" "$QUALIFY_CONF" "$CONFIG_DIR/openmixer-defaults" \
		/etc/tmpfiles.d/omx-qualified-pins.conf /var/lib/omx/qualified.pins \
		/etc/systemd/system/mod-host.service /etc/systemd/system/plugin-qualify-sync.*.d/* 2>&1
	for u in plugin-qualify-sync.timer plugin-qualify-sync.path omx-panel-sync; do
		echo "$u $(systemctl is-enabled "$u" 2>&1)"
	done
}

# Every item of the default install
assert_defaults() {
	local p d
	for p in $PACKAGES; do
		check "package $p is installed" dpkg-query -W "$p"
	done
	check "omx-clap-scan is installed (omx-clap-host)" test -x "$(command -v omx-clap-scan)"
	check "an apt source names the OpenMixer repository" \
		grep -Rqs 'openmixer.org/deb' /etc/apt/sources.list.d/
	# openmixer-release 1-11 and later: the testing source (the staging channel), installed disabled
	check "the OpenMixer testing source is installed and disabled" \
		grep -qx 'Enabled: no' /etc/apt/sources.list.d/openmixer-testing.sources

	check "fonts-inter is installed" dpkg-query -W fonts-inter
	check "fontconfig knows Inter, the family the look names" bash -c 'fc-list : family | grep -qx "Inter"'
	check "the UI look is OpenMixer vintage" bash -c \
		'grep -qx "$(grep "^export ZYNTHIAN_UI_COLOR_BG=" "$1")" "$2"' _ \
		"$SYS_DIR/config/ui-looks/vintage.sh" "$ENVARS"

	check "plugin-qualify-sync.timer is enabled" test "$(systemctl is-enabled plugin-qualify-sync.timer)" = enabled
	check "plugin-qualify-sync.path is enabled" test "$(systemctl is-enabled plugin-qualify-sync.path)" = enabled
	check "omx-panel-sync is enabled" test "$(systemctl is-enabled omx-panel-sync)" = enabled
	check "the path unit also watches Pianoteq and the user's plugins" \
		grep -qx "PathChanged=$PIANOTEQ_DIR" /etc/systemd/system/plugin-qualify-sync.path.d/zynthian.conf
	check "a sync run starts omx-panel's sync pass (its own drop-in)" \
		grep -q 'start --no-block omx-panel-sync.service' /usr/lib/systemd/system/plugin-qualify-sync.service.d/omx-panel-sync.conf
	check "omx-panel-sync looks on Zynthian's LV2_PATH" \
		grep -q "^Environment=LV2_PATH=/" /etc/systemd/system/omx-panel-sync.service.d/zynthian.conf

	# plugin-hostd.conf: Zynthian's directories (sbin/omx-search-paths.sh); qualify.conf names it
	local lv2_path
	lv2_path=$(sed -n "s/^export LV2_PATH=[\"']\{0,1\}\([^\"']*\).*/\1/p" "$ENVARS" | tail -n 1)
	# the generated bundles' folder (#76): on LV2_PATH, written by omx-panel-sync under the one lock, NOT searched by
	# plugin-hostd (what it searches, plugin-qualify-sync waits on and plugin-qualify-sync.path watches)
	local generated
	generated=$("$SYS_DIR/sbin/omx-modgui-look.sh" --dir)
	check "the generated bundles' folder ($generated) is on Zynthian's LV2_PATH" \
		bash -c 'case ":$1:" in *":$2:"*) true ;; *) false ;; esac' _ "$lv2_path" "$generated"
	check "plugin-hostd.conf: lv2_path is Zynthian's LV2_PATH without that folder" \
		test "$(conf "$PHD_CONF" lv2_path)" = "$(tr ':' '\n' <<<"$lv2_path" | grep -vxF "$generated" | paste -sd:)"
	check "plugin-hostd itself answers a search list without it" bash -c \
		'! plugin-hostd -c "$1" --search-path | awk -F "\t" "\$2 == \"effective\" { print \$3 }" | tr ":" "\n" | grep -qxF "$2"' _ "$PHD_CONF" "$generated"
	check "omx-panel-sync writes its bundles there, under the one lock" bash -c \
		'grep -qx "Environment=MODGUI_DIR=$1" "$2" && grep -qx "ExecStart=/usr/bin/flock /run/lock/omx-modgui-sync.lock /usr/bin/omx-panel-sync" "$2" && test -x /usr/bin/flock' \
		_ "$generated" /etc/systemd/system/omx-panel-sync.service.d/zynthian.conf
	check "plugin-hostd.conf: clap_path holds /usr/local/lib/clap" grep -q '^clap_path .*/usr/local/lib/clap' "$PHD_CONF"
	mkdir -p "$work/empty"
	check "qualify.conf: hostd_conf is plugin-hostd.conf" test "$(conf "$QUALIFY_CONF" hostd_conf)" = "$PHD_CONF"
	printf 'lv2_path %s\nclap_path %s\n' "$work/empty" "$work/empty" >"$work/phd.conf"
	check "plugin-qualify-sync takes qualify.conf" plugin-qualify-sync --system --config "$QUALIFY_CONF" \
		--hostd-conf "$work/phd.conf" \
		--state-file "$work/s.json" --descriptor-dir "$work/d" --host-class rpi5
	check "qualify.conf: no pin_file, hostd_port or hostd_feedback_port (plugin-qualify 0.23 refuses them; the pins are the store's)" \
		sh -c "! grep -qE '^[[:space:]]*(pin_file|hostd_port|hostd_feedback_port)([[:space:]]|\$)' '$QUALIFY_CONF'"
	check "no pin file and no tmpfiles line for one" \
		sh -c '! [ -e /var/lib/omx/qualified.pins ] && ! [ -e /etc/tmpfiles.d/omx-qualified-pins.conf ]'
	check "qualify.conf: no qualification_dir (plugin-qualify 0.21.2 refuses the key; the records are the store's)" \
		test -z "$(conf "$QUALIFY_CONF" qualification_dir)"

	# plugin-hostd.conf: pins required, first-use for what is not qualified yet, the pins from the store
	check "plugin-hostd.conf: require_pins 1" test "$(conf "$PHD_CONF" require_pins)" = 1
	check "plugin-hostd.conf: pin_mode first-use" test "$(conf "$PHD_CONF" pin_mode)" = first-use
	# a plugin the LV2 adapter refuses is reported, never handed to mod-host behind the user's back
	check "plugin-hostd.conf: lv2_worker omx-clap-host, never auto" test "$(conf "$PHD_CONF" lv2_worker)" = omx-clap-host
	check "config/plugin-hostd.conf: lv2_worker omx-clap-host" test "$(conf "$SYS_DIR/config/plugin-hostd.conf" lv2_worker)" = omx-clap-host
	# plugin-hostd reads the pins from the qualification store and refuses a pin_file line (0.22.5 and later)
	check "plugin-hostd.conf: no pin_file" test -z "$(conf "$PHD_CONF" pin_file)"
	check "plugin-hostd.conf: no qualification_dir (plugin-hostd-protocol 0.7.0 refuses the key)" \
		test -z "$(conf "$PHD_CONF" qualification_dir)"
	check "plugin-hostd.conf: descriptor_dir is the sync's" \
		test "$(conf "$PHD_CONF" descriptor_dir)" = "$(conf "$QUALIFY_CONF" descriptor_dir)"
	check "plugin-hostd starts before the first sync" phd_starts

	# envars, in the config and in the defaults a new config is made from
	check "config: ZYNTHIAN_MODHOST_BACKEND=plugin-hostd" test "$(envar "$ENVARS" ZYNTHIAN_MODHOST_BACKEND)" = plugin-hostd
	check "config: ZYNTHIAN_PLUGIN_ENGINE=plugin-hostd" test "$(envar "$ENVARS" ZYNTHIAN_PLUGIN_ENGINE)" = plugin-hostd
	check "defaults: ZYNTHIAN_MODHOST_BACKEND=plugin-hostd" \
		test "$(envar "$SYS_DIR/scripts/zynthian_envars.sh" ZYNTHIAN_MODHOST_BACKEND)" = plugin-hostd
	check "defaults: ZYNTHIAN_PLUGIN_ENGINE=plugin-hostd" \
		test "$(envar "$SYS_DIR/scripts/zynthian_envars.sh" ZYNTHIAN_PLUGIN_ENGINE)" = plugin-hostd
	check "defaults: ZYNTHIAN_PLUGIN_HOSTD_PORT is declared, next to ZYNTHIAN_MODHOST_BACKEND" \
		test "$(envar "$SYS_DIR/scripts/zynthian_envars.sh" ZYNTHIAN_PLUGIN_HOSTD_PORT)" = 5570
	check "mod-host-backend.sh picks plugin-hostd" \
		grep -qx 'setting: plugin-hostd' <(ZYNTHIAN_CONFIG_DIR=$CONFIG_DIR "$SYS_DIR/sbin/mod-host-backend.sh" status)
	sed '/ZYNTHIAN_MODHOST_BACKEND/d' "$ENVARS" >"$work/no-backend/zynthian_envars.sh"
	check "mod-host-backend.sh picks plugin-hostd when the variable is unset" \
		grep -qx 'setting: plugin-hostd' <(ZYNTHIAN_CONFIG_DIR=$work/no-backend "$SYS_DIR/sbin/mod-host-backend.sh" status)

	# LV2_PATH: what MOD-UI's plugin-hostd searches, and the sync searches it in the same order
	local lv2 unit
	lv2=$(envar "$ENVARS" LV2_PATH | dirs_of)
	unit=$(sed -n 's/^Environment=LV2_PATH=//p' /etc/systemd/system/mod-host.service | dirs_of)
	for d in /usr/lib/lv2 /usr/local/lib/lv2 /zynthian/zynthian-plugins/lv2 /zynthian/zynthian-my-data/plugins/lv2; do
		check "LV2_PATH has $d" grep -qx "$d" <<<"$lv2"
	done
	check "mod-host.service runs with the same LV2_PATH" test "$unit" = "$lv2"
	check "the Pianoteq recipe links its bundles into a directory on LV2_PATH" \
		grep -q 'ln -s $ZYNTHIAN_SW_DIR/pianoteq/$armdir/\*.lv2 $ZYNTHIAN_PLUGINS_DIR/lv2' \
		"$SYS_DIR/scripts/recipes/install_pianoteq_binary.sh"
}

phd_starts() {
	local pid i rc=1
	plugin-hostd -n -p 5590 -f 5591 -c "$PHD_CONF" >"$work/phd.log" 2>&1 &
	pid=$!
	for ((i = 0; i < 50; i++)); do
		if ss -Hltn 'sport = :5590' | grep -q .; then rc=0; break; fi
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
	done
	kill -TERM "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
	[ "$rc" = 0 ] || sed 's/^/   | /' "$work/phd.log"
	return "$rc"
}

assert_idempotent() {
	local before
	before=$(state_sum)
	echo "-- update again"
	update
	check "the second update reports nothing to change" grep -qx 'OpenMixer defaults: nothing to change' "$work/update.log"
	check "the second update leaves every file and unit as it was" test "$before" = "$(state_sum)"
}

reset() {
	rm -rf "$CONFIG_DIR"
	mkdir -p "$CONFIG_DIR" "$work/no-backend"
	cp "$work/qualify.conf.package" "$QUALIFY_CONF"
	rm -rf /etc/systemd/system/plugin-qualify-sync.path.d /etc/systemd/system/plugin-qualify-sync.service.d \
		/etc/tmpfiles.d/omx-qualified-pins.conf /var/lib/omx/qualified.pins
	systemctl disable plugin-qualify-sync.timer plugin-qualify-sync.path omx-panel-sync >/dev/null 2>&1
}

recipe() {
	(cd "$SYS_DIR/scripts" && ZYNTHIAN_SYS_DIR=$SYS_DIR ZYNTHIAN_CONFIG_DIR=$CONFIG_DIR recipes/install_openmixer.sh) \
		>"$work/recipe.log" 2>&1
	sed -n '/^OpenMixer defaults/,$p' "$work/recipe.log" | sed 's/^/   | /'
}

echo "== a new image: the recipe of the setup script, then update_zynthian_sys.sh"
reset
# One package the recipe installs from the repository
apt-get -qq remove -y omx-panel >/dev/null 2>&1
check "before: omx-panel is not installed" test -z "$(dpkg-query -W -f='${Status}' omx-panel 2>/dev/null | grep 'ok installed')"
recipe
check "the recipe installed omx-panel from the repository" grep -q '^  installed omx-panel ' "$work/recipe.log"
update
assert_defaults
assert_idempotent

echo "== the image hook, scripts/omx_prequalify_image.sh"
HOOK="$SYS_DIR/scripts/omx_prequalify_image.sh"
before=$(find /var/lib/omx -type f -exec sha256sum {} + 2>/dev/null | sort)
"$HOOK" >"$work/hook.log" 2>&1
rc=$?
sed 's/^/   | /' "$work/hook.log"
if [ "$(dpkg --print-architecture)" != arm64 ]; then
  check "it refuses to run on $(dpkg --print-architecture) (exit 2)" test "$rc" = 2
  check "and writes nothing" test "$before" = "$(find /var/lib/omx -type f -exec sha256sum {} + 2>/dev/null | sort)"
else
  echo "   (arm64 machine: the refusal is not reachable here; the arm64 path is run below with the probes stubbed)"
fi
# The arm64 path, with the architecture probes stubbed, over one CLAP. The runner is no Pi: a Pi's host class comes
# from its device tree (rpi5), the runner has none and plugin-qualify 0.21.2 refuses a run with no class, so the
# stand-in Pi names it in its qualify.conf
mkdir -p "$work/arm/bin" "$work/arm/clap" "$work/arm/lv2"
printf '#!/bin/sh\necho arm64\n' >"$work/arm/bin/dpkg"
printf '#!/bin/sh\necho aarch64\n' >"$work/arm/bin/uname"
chmod +x "$work/arm/bin/dpkg" "$work/arm/bin/uname"
printf 'processor\t: 0\nCPU implementer\t: 0x41\n' >"$work/arm/cpuinfo"
cp /usr/lib/clap/omx-drive.clap "$work/arm/clap/"
printf '%s\n' "clap_path $work/arm/clap" "lv2_path $work/arm/lv2" >"$work/arm/plugin-hostd.conf"
printf '%s\n' "hostd_conf $work/arm/plugin-hostd.conf" \
	"descriptor_dir $work/arm/descriptors" "host_class rpi5" \
	"state_file $work/arm/qualify-sync.json" >"$work/arm/qualify.conf"
PATH="$work/arm/bin:$PATH" CPUINFO="$work/arm/cpuinfo" QUALIFY_CONF="$work/arm/qualify.conf" "$HOOK" >"$work/hook.log" 2>&1
rc=$?
sed 's/^/   | /' "$work/hook.log"
check "on arm64 it runs the sync (exit 0)" test "$rc" = 0
check "it writes no pin file (the pins are the store's)" test ! -e "$work/arm/qualified.pins"
check "it writes a qualification record to the system scope's store" bash -c \
	'plugin-qualification-db query --scope system --layer user --format clap --json --records | grep -q omx-drive'
check "it writes the sync's state" test -s "$work/arm/qualify-sync.json"
plugin-qualify-sync --system --config "$work/arm/qualify.conf" >"$work/boot.log" 2>&1
check "the first boot's sync then qualifies nothing again" grep -q '^qualified 0, skipped 1,' "$work/boot.log"

echo "-- $((checks - fails))/$checks checks passed"
[ "$fails" = 0 ]
