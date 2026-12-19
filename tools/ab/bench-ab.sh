#!/bin/bash
# ******************************************************************************
# The jack2 vs PipeWire A/B on OUR benchmark: plugin-hostd's bench/run.sh (the matrix behind the published
# benchmarks), once per stack per cell, the stacks interleaved (A then B on even cells, B then A on odd ones), every
# document and log under OUT. A = jack2 (jackd, as Zynthian runs it), B = --stack pipewire (PipeWire + WirePlumber,
# the clients on pipewire-jack's libjack). Run on the Pi as root under /root/pi-busy (ab-pi.sh prepare).
#
#   bench-ab.sh BENCH OUT PASS       BENCH: plugin-hostd's bench/ (with run.sh --stack); PASS: one of
#     wide      every scenario x H1..H4, 48 kHz on the card (128, 256) and 96/192 kHz on the dummy driver (128, 256),
#               one repeat, no stress
#     deep      48 kHz/256 on the card, the scenarios that load the Pi most, repeats 3, stress both
#     floor     48 kHz on the card, pedal7 on H2 at 64 and 32 frames: the lowest buffer each stack holds
#     rates     the wide pass's scenarios and hosts on the CARD at 48, 96 and 192 kHz (128, 256): for a card that runs
#               the high rates itself, where wide had to use the dummy driver
#
#   env: CARD (hw:M2) PERIODS (3) SCENARIOS HOSTS WINDOW (10)
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
BENCH=$1 OUT=$2 PASS=$3
CARD=${CARD:-hw:M2} PERIODS=${PERIODS:-3} WINDOW=${WINDOW:-10}
SCENARIOS=${SCENARIOS:-idle,cvc3,cvc8,cvc16,cvp8,cvp16,pianoteq,pedal7}
HOSTS=${HOSTS:-H1,H2,H3,H4}
DOCS=$OUT/docs-$PASS  # one set of documents per pass and stack: $DOCS-jack2, $DOCS-pipewire
[ "$PASS" = wide ] && DOCS=$OUT/docs
mkdir -p "$DOCS-jack2" "$DOCS-pipewire" "$OUT/logs"
export HOME=/root
set -a; . /zynthian/config/zynthian_envars.sh; set +a
export CLAP_PATH=/usr/lib/clap

cells() {
	case $PASS in
	wide) printf '%s\n' "48000 128 card" "48000 256 card" "96000 128 dummy" "96000 256 dummy" "192000 128 dummy" "192000 256 dummy" ;;
	deep) echo "48000 256 card" ;;
	floor) printf '%s\n' "48000 64 card" "48000 32 card" ;;
	rates) printf '%s\n' "48000 128 card" "48000 256 card" "96000 128 card" "96000 256 card" "192000 128 card" "192000 256 card" ;;
	esac
}

case $PASS in
wide | rates) extra=(--scenarios "$SCENARIOS" --hosts "$HOSTS" --repeats 1 --stress none) ;;
deep) extra=(--scenarios "${DEEP_SCENARIOS:-idle,cvp16,cvc16,pianoteq,pedal7}" --hosts "${DEEP_HOSTS:-H2,H3}" --repeats 3 --stress both) ;;
floor) extra=(--scenarios pedal7 --hosts H2 --repeats 1 --stress none) ;;
*) echo "usage: $0 BENCH OUT wide|deep|floor|rates" >&2; exit 2 ;;
esac

n=0
cells | while read -r rate frames dev; do
	if [ $((n % 2)) = 0 ]; then order="jack2 pipewire"; else order="pipewire jack2"; fi
	n=$((n + 1))
	for stack in $order; do
		tag=$PASS-$stack-$rate-$frames
		[ -e "$OUT/$tag.done" ] && continue
		dev_args=()
		[ "$dev" = card ] && dev_args=(--alsa "$CARD" --periods "$PERIODS")
		echo "$(date -u +%FT%TZ) start $tag" >> "$OUT/progress"
		"$BENCH/run.sh" --class rpi5 --out "$DOCS-$stack" --stack "$stack" --jack-priority 70 "${dev_args[@]}" \
			--rates "$rate" --frames "$frames" --window "$WINDOW" "${extra[@]}" --logs "$OUT/logs/$tag" \
			> "$OUT/$tag.log" 2>&1 < /dev/null
		rc=$?
		echo "$(date -u +%FT%TZ) end $tag rc=$rc" >> "$OUT/progress"
		touch "$OUT/$tag.done"
	done
done
