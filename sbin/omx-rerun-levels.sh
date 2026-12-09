#!/bin/bash
#******************************************************************************
# omx-rerun-levels.sh: run, once, the tomita update levels a fork device skipped.
#
# scripts/update_zynthian_recipes.sh runs a patch only when its level is above
# the device's. The fork once numbered its own patches 20261203.1 and
# 20261205.1, so a fork device already past 20261203.1 skips tomita's
# 20261203.1 (jackrtpmidid) and 20261204.1 (jalv). Tomita's blocks stay as
# tomita writes them; this runs their recipe once on such a device, so every
# fork Pi ends in the same state.
#
#   omx-rerun-levels.sh <start level> <prebuilt 0|1> <marker dir> <level>:<all|arm>:<recipe>...
#
# Pre:  <start level> is the device's level when the update began
#       (current_patchlevel); <recipe> is an executable path.
# Post: for each entry, <marker dir>/<level> exists. A level at or above
#       <start level> ran in this update as tomita's own block, so only its
#       marker is written. A level below <start level> with no marker was
#       skipped: its recipe runs (an "arm" entry only when <prebuilt> is 1, as
#       tomita's block would), and the marker is written when it succeeds. A
#       failed recipe leaves no marker and the next update tries it again;
#       the exit status is then 1.
#******************************************************************************

start=${1:?start level}; prebuilt=${2:?prebuilt 0|1}; markers=${3:?marker dir}
shift 3
mkdir -p "$markers" || exit 1
rc=0
for entry in "$@"; do
	IFS=: read -r level arch recipe <<<"$entry"
	[ -e "$markers/$level" ] && continue
	if [[ "$start" < "$level" ]]; then
		echo "level $level ran in this update" >"$markers/$level"
		continue
	fi
	if [ "$arch" != all ] && [ "$prebuilt" != 1 ]; then
		echo "level $level: aarch64 only, not run here" >"$markers/$level"
		continue
	fi
	echo "Re-running tomita's patch $level, skipped on this device ($start): $recipe"
	if "$recipe"; then
		echo "level $level run again from $start" >"$markers/$level"
	else
		echo "tomita's patch $level failed: the next update tries it again" >&2
		rc=1
	fi
done
exit $rc
