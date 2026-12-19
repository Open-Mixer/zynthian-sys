#!/bin/bash
# ******************************************************************************
# Round-trip latency through a cable from the card's output 1 to its input 1, measured by jack_iodelay on both
# stacks, per rate and period: one CSV line per cell and stack with what jack_iodelay measured (frames and ms, the
# last stable reading of a 10 s window) and what the server reports for the same path.
#
#   ab-latency.sh CARD OUT.csv [CELLS]    CARD: an ALSA card id (hw:CARD); CELLS lines "rate frames"
#                                         (default 48/96/192 kHz x 128/256)
#   env: OUT_PORT (system:playback_1) IN_PORT (system:capture_1) SECS (10)
#
# Run with zynthian and jack2.service stopped, under /root/pi-busy (rme-run.sh does both). jack_iodelay needs the
# signal back above its threshold: with a microphone input, set its gain so the return is well above the noise.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CARD=$1 OUT=$2
OUT_PORT=${OUT_PORT:-system:playback_1} IN_PORT=${IN_PORT:-system:capture_1} SECS=${SECS:-10}
STACK=$HERE/ab-stack.sh
export AB_DIR=${AB_DIR:-/root/ab}

cells() {
	if [ -n "${1:-}" ]; then cat "$1"; return; fi
	for r in 48000 96000 192000; do for f in 128 256; do echo "$r $f"; done; done
}

[ -s "$OUT" ] || echo "stack,card,rate,frames,status,measured_frames,measured_ms,reported_out_frames,reported_in_frames,note" > "$OUT"
cells "${3:-}" | while read -r rate frames; do
	for stack in A B; do
		unset LD_LIBRARY_PATH XDG_RUNTIME_DIR PIPEWIRE_RUNTIME_DIR XDG_CONFIG_HOME
		if ! "$STACK" up "$stack" "$rate" "$frames" "$CARD" > /dev/null 2>&1; then
			echo "$stack,$CARD,$rate,$frames,no-server,,,,,the server did not start on hw:$CARD at $rate/$frames" >> "$OUT"
			"$STACK" down
			continue
		fi
		# shellcheck disable=SC2046 # one VAR=value per line, no spaces
		[ "$stack" = B ] && export $("$STACK" env B)
		log=$AB_DIR/run/iodelay-$stack-$rate-$frames.log
		timeout "$SECS" jack_iodelay > "$log" 2>&1 &
		p=$!
		for _ in $(seq 1 50); do jack_lsp 2>/dev/null | grep -q "^jack_delay:out" && break; sleep 0.1; done
		jack_connect jack_delay:out "$OUT_PORT" 2>/dev/null
		jack_connect "$IN_PORT" jack_delay:in 2>/dev/null
		rep_out=$(jack_lsp -l "$OUT_PORT" 2>/dev/null | sed -n 's/.*playback latency: *\[ *\([0-9]*\).*/\1/p; s/.*port playback latency = \[ *\([0-9]*\).*/\1/p' | head -1)
		rep_in=$(jack_lsp -l "$IN_PORT" 2>/dev/null | sed -n 's/.*capture latency: *\[ *\([0-9]*\).*/\1/p; s/.*port capture latency = \[ *\([0-9]*\).*/\1/p' | head -1)
		wait $p 2>/dev/null
		last=$(tr '\r' '\n' < "$log" | grep 'total roundtrip latency' | tail -1)
		if [ -n "$last" ]; then
			fr=$(echo "$last" | awk '{print $1}') ms=$(echo "$last" | awk '{print $3}')
			echo "$stack,$CARD,$rate,$frames,ok,$fr,$ms,$rep_out,$rep_in," >> "$OUT"
		else
			note=$(tr '\r' '\n' < "$log" | grep -v '^\s*$' | tail -1 | tr ',' ' ')
			echo "$stack,$CARD,$rate,$frames,no-reading,,,$rep_out,$rep_in,${note:-jack_iodelay printed no reading}" >> "$OUT"
		fi
		"$STACK" down
	done
done
