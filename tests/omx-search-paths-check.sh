#!/bin/bash
#******************************************************************************
# sbin/omx-search-paths.sh writes Zynthian's plugin directories into
# plugin-hostd's settings, without the generated bundles' folder (#76), and
# has qualify.conf name that file. It does not
# read or rewrite any search path line qualify.conf holds, and does not look
# at which plugin-qualify is installed. Run on copies of the files, so it runs
# anywhere.
#
#   tests/omx-search-paths-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=${SCRIPT:-$HERE/../sbin/omx-search-paths.sh}
CONFIG=$HERE/../config

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }
conf() { sed -n "s/^$2[[:space:]]\{1,\}//p" "$1" | tail -n 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
LV2=/usr/lib/lv2:/usr/lib/aarch64-linux-gnu/lv2:/usr/local/lib/lv2:/zynthian/zynthian-plugins/lv2:/zynthian/zynthian-my-data/plugins/lv2
CLAP=/usr/local/lib/clap:/usr/lib/clap
# Zynthian's LV2_PATH holds the generated bundles' folder (update_zynthian_sys.sh), in the middle as there
GENERATED=$("$HERE/../sbin/omx-modgui-look.sh" --dir)
ZYN_LV2=/usr/lib/lv2:/usr/lib/aarch64-linux-gnu/lv2:/usr/local/lib/lv2:$GENERATED:/zynthian/zynthian-plugins/lv2:/zynthian/zynthian-my-data/plugins/lv2

# a device: Zynthian's envars, plugin-hostd.conf as installed, and qualify.conf as the Pi had it
setup() {
	rm -rf "$work/d"; mkdir -p "$work/d"
	echo "export LV2_PATH=\"$ZYN_LV2\"" >"$work/d/zynthian_envars.sh"
	cp "$CONFIG/plugin-hostd.conf" "$work/d/plugin-hostd.conf"
	cat >"$work/d/qualify.conf" <<-EOF
	# the device's own
	lv2_path $LV2:/zynthian/zynthian-data/presets/lv2
	lv2_extra /zynthian/zynthian-my-data/plugins/lv2:/opt/mine/lv2
	clap_path /usr/lib/clap
	clap_extra /opt/mine/clap
	descriptor_dir /var/lib/omx/descriptors
	state_file /var/lib/omx/qualify-sync.json
	EOF
}
run() {
	env -u LV2_PATH -u MODGUI_DIR ZYNTHIAN_CONFIG_DIR="$work/d" QUALIFY_CONF="$work/d/qualify.conf" bash "$SCRIPT"
}
# the run writes plugin-hostd.conf and names it in qualify.conf, and nothing else
setup
SEARCH_LINES="^(lv2_path|lv2_extra|clap_path|clap_extra)[[:space:]]"
grep -E "$SEARCH_LINES" "$work/d/qualify.conf" >"$work/search.before"
out=$(run); rc=$?
check "the run succeeds ($rc): $out" test "$rc" = 0
check "the generated bundles' folder ($GENERATED) is on the device's LV2_PATH" sh -c "case ':$ZYN_LV2:' in *':$GENERATED:'*) true ;; *) false ;; esac"
check "plugin-hostd.conf: lv2_path is Zynthian's LV2_PATH, in its order, WITHOUT that folder (the sync waits on and watches what plugin-hostd searches)" \
	test "$(conf "$work/d/plugin-hostd.conf" lv2_path)" = "$LV2"
check "the path unit's static drop-in does not name it either" \
	sh -c "! grep -rqF '$GENERATED' '$HERE/../etc/systemd/plugin-qualify-sync.path.d/' && test -f '$HERE/../etc/systemd/plugin-qualify-sync.path.d/zynthian.conf'"
check "no drop-in of ours starts a sync after a sync (the circle of #76): no ExecStartPost" \
	sh -c "! grep -rq '^ExecStartPost' '$HERE/../etc/systemd/plugin-qualify-sync.service.d' '$HERE/../etc/systemd/omx-panel-sync.service.d'"
check "plugin-hostd.conf: clap_path is Zynthian's CLAP directories" test "$(conf "$work/d/plugin-hostd.conf" clap_path)" = "$CLAP"
check "plugin-hostd.conf: no lv2_extra carried over from qualify.conf" test -z "$(conf "$work/d/plugin-hostd.conf" lv2_extra)"
check "qualify.conf: hostd_conf names plugin-hostd.conf, with no plugin-qualify version known" \
	test "$(conf "$work/d/qualify.conf" hostd_conf)" = "$work/d/plugin-hostd.conf"
check "qualify.conf: its search path lines are left as they were" \
	sh -c "[ -s '$work/search.before' ] && grep -E '$SEARCH_LINES' '$work/d/qualify.conf' | cmp -s '$work/search.before' -"
check "qualify.conf: its other settings stay" test "$(conf "$work/d/qualify.conf" descriptor_dir)" = /var/lib/omx/descriptors
check "plugin-hostd.conf: its other settings stay" test "$(conf "$work/d/plugin-hostd.conf" lv2_worker)" = omx-clap-host
cp "$work/d/plugin-hostd.conf" "$work/phd.1"; cp "$work/d/qualify.conf" "$work/q.1"
out=$(run)
check "a second run changes nothing and says nothing: $out" \
	sh -c "[ -z '$out' ] && cmp -s '$work/phd.1' '$work/d/plugin-hostd.conf' && cmp -s '$work/q.1' '$work/d/qualify.conf'"
check "the script holds no plugin-qualify version branch" sh -c "! grep -q -e QUALIFY_VERSION -e compare-versions -e MOVED_KEYS '$SCRIPT'"

# no LV2_PATH: nothing written
setup
cp "$work/d/plugin-hostd.conf" "$work/phd.0"
: >"$work/d/zynthian_envars.sh"
run >/dev/null 2>&1; rc=$?
check "no LV2_PATH: exit 1 and plugin-hostd.conf untouched ($rc)" sh -c "[ $rc = 1 ] && cmp -s '$work/phd.0' '$work/d/plugin-hostd.conf'"

# the template qualify.conf names no search path: the script is the one writer
check "config/qualify.conf sets no search path key" sh -c "! grep -qE '^(lv2_path|lv2_extra|clap_path|clap_extra)[[:space:]]' '$CONFIG/qualify.conf'"

[ "$fails" = 0 ] && echo "omx-search-paths: all checks passed" || echo "omx-search-paths: $fails checks failed"
exit "$fails"
