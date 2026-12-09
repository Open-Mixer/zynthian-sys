#!/bin/bash
#******************************************************************************
# tomita's update levels 20261203.1 and 20261204.1 reach every fork device:
# sbin/omx-rerun-levels.sh runs a skipped level's recipe once, and
# scripts/update_zynthian_recipes.sh calls it after tomita's own blocks. Over a
# scratch directory with stand-in recipes that record their runs.
#
#   tests/omx-rerun-levels-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
SYS=$HERE/..
RERUN=$SYS/sbin/omx-rerun-levels.sh
UPDATE=$SYS/scripts/update_zynthian_recipes.sh

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for r in jackrtpmidid jalv; do
	printf '#!/bin/sh\necho %s >>"%s/ran"\n' "$r" "$work" >"$work/$r.sh"
	chmod +x "$work/$r.sh"
done
printf '#!/bin/sh\necho broken >>"%s/ran"\nexit 1\n' "$work" >"$work/broken.sh"
chmod +x "$work/broken.sh"
ENTRIES=("20261203.1:arm:$work/jackrtpmidid.sh" "20261204.1:all:$work/jalv.sh")
rerun() { rm -f "$work/ran"; "$RERUN" "$1" "$2" "$work/markers" "${@:3}" >/dev/null 2>&1; }
ran() { [ "$(cat "$work/ran" 2>/dev/null | tr '\n' ' ')" = "$1" ]; }

echo "-- the update calls the re-run after tomita's own blocks, with both levels"
pos() { grep -n -F -- "$1" "$UPDATE" | head -1 | cut -d: -f1; }
check "update_zynthian_recipes.sh calls omx-rerun-levels.sh" grep -q 'sbin/omx-rerun-levels.sh' "$UPDATE"
check "with 20261203.1 (jackrtpmidid, aarch64 only)" grep -q '"20261203.1:arm:$ZYNTHIAN_RECIPE_DIR/install_jackrtpmidid.sh"' "$UPDATE"
check "with 20261204.1 (jalv, every architecture)" grep -q '"20261204.1:all:$ZYNTHIAN_RECIPE_DIR/install_lv2_just_jalv.sh"' "$UPDATE"
p_jalv=$(pos 'apply_patch "20261204.1"'); p_rerun=$(pos 'sbin/omx-rerun-levels.sh')
check "after tomita's block 20261204.1" test -n "$p_jalv" -a -n "$p_rerun" -a "${p_rerun:-0}" -gt "${p_jalv:-0}"

echo "-- a fork device past 20261203.1 (20261205.1) that lacks them gets both, once"
rerun 20261205.1 1 "${ENTRIES[@]}"
check "both recipes run" ran "jackrtpmidid jalv "
check "both levels marked" test -e "$work/markers/20261203.1" -a -e "$work/markers/20261204.1"
rerun 20261205.1 1 "${ENTRIES[@]}"
check "the next update runs nothing" ran ""

echo "-- a device at exactly 20261203.1 (the fork's own patch of that number) gets jackrtpmidid; jalv ran as tomita's block"
rm -rf "$work/markers"
rerun 20261203.1 1 "${ENTRIES[@]}"
check "jackrtpmidid runs again, jalv does not" ran "jackrtpmidid "

echo "-- a device below both levels ran tomita's blocks in this update: nothing again"
rm -rf "$work/markers"
rerun 20261201.1 1 "${ENTRIES[@]}"
check "no recipe runs" ran ""
check "both levels marked" test -e "$work/markers/20261203.1" -a -e "$work/markers/20261204.1"

echo "-- a device without the prebuilt binaries: the aarch64-only level is not run, as tomita's block"
rm -rf "$work/markers"
rerun 20261205.1 0 "${ENTRIES[@]}"
check "only jalv runs" ran "jalv "

echo "-- a recipe that fails leaves no marker, and the next update tries it again"
rm -rf "$work/markers"
rerun 20261205.1 1 "20261204.1:all:$work/broken.sh"; rc=$?
check "the re-run says it failed" test "$rc" = 1
check "no marker" test ! -e "$work/markers/20261204.1"
rerun 20261205.1 1 "20261204.1:all:$work/broken.sh"
check "tried again" ran "broken "

echo "$fails failed"
[ "$fails" = 0 ]
