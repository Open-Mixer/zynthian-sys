#!/bin/bash
# ******************************************************************************
# The A/B matrix: A = jack2 as shipped, B = PipeWire + pipewire-jack + WirePlumber. For every cell (card x rate x
# frames x chain) the stacks run INTERLEAVED (A B A B ..., the first stack alternating per round), RUNS rounds, each
# run a fresh server + chain, WARM seconds of warm-up, then DUR seconds measured by ab-load.py. One CSV row per run.
#
#   ab-run.sh OUT.csv [CELLS]       CELLS lines "card rate frames chain" (default: Dummy x 48/96/192 kHz x 128/256
#                                   x idle/rack/instr, then M2 at 48 kHz x 128/256 x the three chains)
#   env: RUNS (5) DUR (60) WARM (10)
#
# Run on the Pi as root with Zynthian and jack2.service stopped (ab-pi.sh does that under /root/pi-busy). A row is
# appended as soon as its run ends, so a stopped matrix keeps what it measured; a cell/stack/round already in OUT.csv
# is not run again.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$1
RUNS=${RUNS:-5} DUR=${DUR:-60} WARM=${WARM:-10}
export AB_DIR=${AB_DIR:-/root/ab}

cells() {
	if [ -n "${2:-}" ]; then cat "$2"; return; fi
	for r in 48000 96000 192000; do for f in 128 256; do for c in idle rack instr; do echo "Dummy $r $f $c"; done; done; done
	for f in 128 256; do for c in idle rack instr; do echo "M2 48000 $f $c"; done; done
}

[ -s "$OUT" ] || echo "utc,stack,card,rate,frames,chain,round,dur_s,governor,$(python3 "$HERE/ab-load.py" --chain idle --header)" > "$OUT"
mkdir -p "$AB_DIR/run"
gov=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)

cells "$@" | while read -r card rate frames chain; do
	for round in $(seq 1 "$RUNS"); do
		if [ $((round % 2)) = 1 ]; then order="A B"; else order="B A"; fi
		for stack in $order; do
			grep -q ",$stack,$card,$rate,$frames,$chain,$round," "$OUT" && continue
			unset LD_LIBRARY_PATH XDG_RUNTIME_DIR PIPEWIRE_RUNTIME_DIR XDG_CONFIG_HOME
			export AB_T0=$(date +%s%N)
			if ! "$HERE/ab-stack.sh" up "$stack" "$rate" "$frames" "$card" 2> "$AB_DIR/run/up.err"; then
				echo "$(date -u +%FT%TZ),$stack,$card,$rate,$frames,$chain,$round,$DUR,$gov,UP-FAILED $(tr '\n,' '  ' < "$AB_DIR/run/up.err")" >> "$OUT"
				"$HERE/ab-stack.sh" down
				continue
			fi
			[ "$stack" = B ] && export $("$HERE/ab-stack.sh" env B)
			row=$(timeout $((DUR + WARM + 120)) python3 "$HERE/ab-load.py" --chain "$chain" --dur "$DUR" --warm "$WARM" \
				--server-pids "$(cat "$AB_DIR/run/server.pids")" < /dev/null 2> "$AB_DIR/run/load.err" | tail -1)
			[ -n "$row" ] || row="LOAD-FAILED $(tail -3 "$AB_DIR/run/load.err" | tr '\n,' '  ')"
			echo "$(date -u +%FT%TZ),$stack,$card,$rate,$frames,$chain,$round,$DUR,$gov,$row" >> "$OUT"
			echo "$stack $card $rate/$frames $chain r$round: $row"
			"$HERE/ab-stack.sh" down
			sleep 2
		done
	done
done
