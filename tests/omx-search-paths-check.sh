#!/bin/bash
#******************************************************************************
# sbin/omx-search-paths.sh writes Zynthian's plugin directories into
# plugin-hostd's settings, has qualify.conf name that file, and writes the
# folders plugin-qualify-sync.path watches: those directories and the unit's
# own, without the generated bundles' folder (#76). It does not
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
GENERATED=$("$HERE/../sbin/omx-modgui-look.sh" --dir)
LV2=$LV2:$GENERATED

# a device: Zynthian's envars, plugin-hostd.conf as installed, and qualify.conf as the Pi had it
setup() {
	rm -rf "$work/d"; mkdir -p "$work/d/systemd/plugin-qualify-sync.path.d"
	# the unit as plugin-qualify ships it, and the drop-in an older image installed
	printf '%s\n' '[Path]' PathChanged=/usr/lib/lv2 PathChanged=/usr/lib64/lv2 PathChanged=/usr/local/lib/lv2 \
		PathChanged=/usr/lib/clap Unit=plugin-qualify-sync.service >"$work/d/plugin-qualify-sync.path"
	printf '%s\n' '[Path]' PathChanged=/usr/lib/aarch64-linux-gnu/lv2 >"$work/d/systemd/plugin-qualify-sync.path.d/zynthian.conf"
	echo "export LV2_PATH=\"$LV2\"" >"$work/d/zynthian_envars.sh"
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
	env -u LV2_PATH -u MODGUI_DIR ZYNTHIAN_CONFIG_DIR="$work/d" QUALIFY_CONF="$work/d/qualify.conf" \
		WATCH_UNIT="$work/d/plugin-qualify-sync.path" WATCH_DROPIN="$WATCH" bash "$SCRIPT"
}
WATCH=$work/d/systemd/plugin-qualify-sync.path.d/zynthian.conf
# the folders systemd ends up watching: the unit's lines, then the generator's drop-in (50-qualify-conf.conf: every
# folder plugin-hostd searches, here its lv2_path and clap_path), then ours, read in that order (file names sort
# so); an empty PathChanged= empties the list, as systemd.path(5) says
watched() {
	{
		grep '^PathChanged=' "$work/d/plugin-qualify-sync.path"
		{ conf "$work/d/plugin-hostd.conf" lv2_path; conf "$work/d/plugin-hostd.conf" clap_path; } | tr ':' '\n' | sed 's/^/PathChanged=/'
		grep '^PathChanged=' "$WATCH"
	} | awk '{ sub(/^PathChanged=/, "") } $0 == "" { n = 0; delete seen; next } !seen[$0]++ { d[n++] = $0 } END { for (i = 0; i < n; i++) print d[i] }'
}
# the run writes plugin-hostd.conf and names it in qualify.conf, and nothing else
setup
SEARCH_LINES="^(lv2_path|lv2_extra|clap_path|clap_extra)[[:space:]]"
grep -E "$SEARCH_LINES" "$work/d/qualify.conf" >"$work/search.before"
out=$(run); rc=$?
check "the run succeeds ($rc): $out" test "$rc" = 0
check "plugin-hostd.conf: lv2_path is Zynthian's LV2_PATH" test "$(conf "$work/d/plugin-hostd.conf" lv2_path)" = "$LV2"
check "plugin-hostd.conf: clap_path is Zynthian's CLAP directories" test "$(conf "$work/d/plugin-hostd.conf" clap_path)" = "$CLAP"
check "plugin-hostd.conf: no lv2_extra carried over from qualify.conf" test -z "$(conf "$work/d/plugin-hostd.conf" lv2_extra)"
check "qualify.conf: hostd_conf names plugin-hostd.conf, with no plugin-qualify version known" \
	test "$(conf "$work/d/qualify.conf" hostd_conf)" = "$work/d/plugin-hostd.conf"
check "qualify.conf: its search path lines are left as they were" \
	sh -c "[ -s '$work/search.before' ] && grep -E '$SEARCH_LINES' '$work/d/qualify.conf' | cmp -s '$work/search.before' -"
check "qualify.conf: its other settings stay" test "$(conf "$work/d/qualify.conf" descriptor_dir)" = /var/lib/omx/descriptors
check "plugin-hostd.conf: its other settings stay" test "$(conf "$work/d/plugin-hostd.conf" lv2_worker)" = omx-clap-host
# the watched folders (#76)
check "plugin-hostd searches the generated bundles' folder ($GENERATED): the hosts read its bundles" \
	sh -c "conf() { sed -n \"s/^\$2[[:space:]]\{1,\}//p\" \"\$1\" | tail -n 1; }; case \":\$(conf '$work/d/plugin-hostd.conf' lv2_path):\" in *':$GENERATED:'*) true ;; *) false ;; esac"
check "plugin-qualify-sync.path does NOT watch it, though the generator's drop-in names it" \
	sh -c "! echo '$(watched | tr '\n' ' ')' | tr ' ' '\n' | grep -qxF '$GENERATED'"
check "  ... and watches every other folder plugin-hostd searches" \
	test -z "$({ conf "$work/d/plugin-hostd.conf" lv2_path; conf "$work/d/plugin-hostd.conf" clap_path; } | tr ':' '\n' | grep -vxF "$GENERATED" | grep -vxFf <(watched))"
check "  ... the folders the unit itself names (/usr/lib64/lv2), the user's plugins from their parent, and Pianoteq" \
	test "$(watched | grep -cxF -e /usr/lib64/lv2 -e /zynthian/zynthian-my-data/plugins -e /zynthian/zynthian-sw/pianoteq/arm-64bit)" = 3
check "  ... /usr/local/lib/lv2, where plugins are installed, is still watched" sh -c "echo '$(watched | tr '\n' ' ')' | tr ' ' '\n' | grep -qxF /usr/local/lib/lv2"
check "  ... and the run said the drop-in was written" sh -c "echo '$out' | grep -q '^watched folders written in $WATCH'"
check "no drop-in of the sync starts another sync (the circle of #76): no ExecStartPost in ours" \
	sh -c "! grep -rq '^ExecStartPost' '$HERE/../etc/systemd/plugin-qualify-sync.service.d' '$HERE/../etc/systemd/omx-panel-sync.service.d'"
check "the static drop-in is gone from etc/systemd (update_zynthian_sys.sh would copy it over the written one)" \
	test ! -e "$HERE/../etc/systemd/plugin-qualify-sync.path.d/zynthian.conf"
cp "$work/d/plugin-hostd.conf" "$work/phd.1"; cp "$work/d/qualify.conf" "$work/q.1"; cp "$WATCH" "$work/w.1"
out=$(run)
check "a second run changes nothing and says nothing: $out" \
	sh -c "[ -z '$out' ] && cmp -s '$work/phd.1' '$work/d/plugin-hostd.conf' && cmp -s '$work/q.1' '$work/d/qualify.conf' && cmp -s '$work/w.1' '$WATCH'"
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
