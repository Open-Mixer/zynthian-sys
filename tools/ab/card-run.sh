#!/bin/bash
# ******************************************************************************
# The A/B on one more card, by its own scripts, in one command: the plugin benchmark at 48, 96 and 192 kHz x 128 and
# 256 frames on the card (bench-ab.sh rates), the round trip through a loop cable (ab-latency.sh), Zynthian's start
# to sound (ab-features.sh zynthian), then the comparison (bench-compare.py). The Pi is left as found: lock taken
# and released, zynthian, jack2, a2jmidid and mod-ttymidi back as they were, /etc compared file by file.
#
#   card-run.sh BENCH OUT [CARD]     BENCH: plugin-hostd's bench/ (run.sh --stack); CARD: an ALSA card id, by default
#                                    the first card whose name says Babyface
#   env: SKIP (space-separated: bench latency start)
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
BENCH=$1 OUT=$2
CARD=${3:-$(awk -F'[][]' 'tolower($0) ~ /babyface/ {gsub(/ /, "", $2); print $2; exit}' /proc/asound/cards)}
LOCK=/root/pi-busy
UNITS="jack2 a2jmidid zynthian mod-ttymidi"
export AB_DIR=$OUT/ab

[ -n "$CARD" ] && [ -e "/proc/asound/$CARD" ] || { echo "no card '$CARD' (cat /proc/asound/cards)" >&2; exit 2; }
( set -C; printf 'holder: card-run.sh %s\nsince: %s\nby: tools/ab/card-run.sh, restores %s on release\n' \
	"$CARD" "$(date -u +%FT%TZ)" "$UNITS" > "$LOCK" ) 2>/dev/null || { echo "BUSY: $(cat $LOCK)" >&2; exit 75; }
mkdir -p "$OUT" "$AB_DIR"
exec > >(tee -a "$OUT/card-run.log") 2>&1
echo "card-run $(date -u +%FT%TZ): card $CARD ($(sed -n "s/^ *[0-9]* \[$CARD *\]: //p" /proc/asound/cards))"

# as found
find /etc -xdev -type f -print0 2>/dev/null | sort -z | xargs -0 md5sum > "$OUT/etc-before.md5" 2>/dev/null
for u in $UNITS; do echo "$u $(systemctl is-active "$u")"; done > "$OUT/units-before"
for t in arecord aplay; do timeout 5 $t -D "hw:$CARD" --dump-hw-params -d 1 /dev/zero 2>&1 | grep -E '^(RATE|CHANNELS|PERIOD_SIZE)'; done > "$OUT/card-params.txt"
cat "$OUT/card-params.txt"
systemctl stop zynthian mod-ttymidi a2jmidid jack2

case " ${SKIP:-} " in *" bench "*) ;; *)
	CARD=hw:$CARD PERIODS=3 "$HERE/bench-ab.sh" "$BENCH" "$OUT/bench" rates
	python3 "$HERE/bench-compare.py" "$OUT/bench/docs-jack2" "$OUT/bench/docs-pipewire" --csv "$OUT/bench.csv" --md "$OUT/bench.md"
	echo "bench: $(($(wc -l < "$OUT/bench.csv") - 1)) rows in $OUT/bench.csv" ;;
esac
case " ${SKIP:-} " in *" latency "*) ;; *)
	"$HERE/ab-latency.sh" "$CARD" "$OUT/latency.csv"
	column -s, -t < "$OUT/latency.csv" ;;
esac
case " ${SKIP:-} " in *" start "*) ;; *)
	CARD=$CARD "$HERE/ab-features.sh" zynthian | tee "$OUT/start.txt" ;;
esac

# back as found
"$HERE/ab-stack.sh" down 2>/dev/null
systemctl start jack2
sleep 3
systemctl start a2jmidid zynthian mod-ttymidi
sleep 20
bad=0
for u in $UNITS; do echo "$u $(systemctl is-active "$u")"; done > "$OUT/units-after"
diff "$OUT/units-before" "$OUT/units-after" || bad=1
find /etc -xdev -type f -print0 2>/dev/null | sort -z | xargs -0 md5sum > "$OUT/etc-after.md5" 2>/dev/null
diff "$OUT/etc-before.md5" "$OUT/etc-after.md5" > "$OUT/etc.diff" || { echo "DIFF /etc:"; cat "$OUT/etc.diff"; bad=1; }
if [ $bad = 0 ]; then rm -f "$LOCK"; echo "card-run DONE $(date -u +%FT%TZ): Pi as found, lock released; results in $OUT"
else echo "card-run DONE with differences: lock kept ($LOCK)"; exit 1; fi
