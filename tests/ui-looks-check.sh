#!/bin/bash
#******************************************************************************
# The UI looks in config/ui-looks and sbin/set_ui_look.sh. stock.sh is
# zynthian-ui's own defaults (read from the zynthian_gui_config.py given in
# ZYNTHIAN_GUI_CONFIG; a default that names another colour is that colour's
# default), so choosing it draws as Zynthian always has. vintage.sh sets the
# sixteen colours first, ZYNTHIAN_UI_LOOK last, and every token the vintage
# drawing reads between (the same config file's TK_DRAWING_TOKENS).
# set_ui_look.sh is run on copies of zynthian_envars.sh, so this runs anywhere.
#
#   ZYNTHIAN_GUI_CONFIG=<zynthian-ui>/zyngui/zynthian_gui_config.py tests/ui-looks-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
LOOKS=$HERE/../config/ui-looks
SCRIPT=${SCRIPT:-$HERE/../sbin/set_ui_look.sh}

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

keys() { sed -n 's/^export \([A-Z0-9_]*\)=.*/\1/p' "$1"; }
val() { sed -n "s/^export $2=\"\([^\"]*\)\"$/\1/p" "$1" | tail -n 1; }

COLOURS="ZYNTHIAN_UI_COLOR_BG ZYNTHIAN_UI_COLOR_TX ZYNTHIAN_UI_COLOR_TX_OFF ZYNTHIAN_UI_COLOR_ON ZYNTHIAN_UI_COLOR_OFF
ZYNTHIAN_UI_COLOR_LOW_ON ZYNTHIAN_UI_COLOR_HL ZYNTHIAN_UI_COLOR_ML ZYNTHIAN_UI_COLOR_PANEL_BG ZYNTHIAN_UI_COLOR_PANEL_HL
ZYNTHIAN_UI_COLOR_INFO ZYNTHIAN_UI_COLOR_MIDI ZYNTHIAN_UI_COLOR_ALT ZYNTHIAN_UI_COLOR_ALT2 ZYNTHIAN_UI_COLOR_ERROR
ZYNTHIAN_UI_COLOR_WARN"
STOCK_KEYS="$COLOURS ZYNTHIAN_UI_FONT_FAMILY ZYNTHIAN_UI_LOOK"
V=$LOOKS/vintage.sh
S=$LOOKS/stock.sh

# --- the files
check "stock.sh sets the sixteen colours, the font and ZYNTHIAN_UI_LOOK, in order, and nothing else" \
	test "$(keys "$S" 2>/dev/null)" = "$(echo $STOCK_KEYS | tr ' ' '\n')"
check "vintage.sh sets the sixteen colours first and ZYNTHIAN_UI_LOOK last" \
	test "$(keys "$V" 2>/dev/null | head -n 16)" = "$(echo $COLOURS | tr ' ' '\n')" -a "$(keys "$V" 2>/dev/null | tail -n 1)" = ZYNTHIAN_UI_LOOK
check "stock.sh draws stock and vintage.sh draws vintage" test "$(val "$S" ZYNTHIAN_UI_LOOK)" = stock -a "$(val "$V" ZYNTHIAN_UI_LOOK)" = vintage
check "every look names itself on its first line" \
	bash -c 'for f in "$1"/*.sh; do head -n 1 "$f" | grep -q "^# $(basename "$f" .sh):" || exit 1; done' _ "$LOOKS"

if [ -f "${ZYNTHIAN_GUI_CONFIG:-}" ]; then
	# zynthian-ui's default of a key: its literal, or the default of the colour it names
	default() {
		local d n
		d=$(sed -n "s/^[a-z0-9_]* = os.environ.get('$1', \"\([^\"]*\)\").*/\1/p" "$ZYNTHIAN_GUI_CONFIG" | head -n 1)
		[ -n "$d" ] && { echo "$d"; return; }
		n=$(sed -n "s/^[a-z0-9_]* = os.environ.get('$1', \(color_[a-z0-9_]*\)).*/\1/p" "$ZYNTHIAN_GUI_CONFIG" | head -n 1)
		[ -n "$n" ] && default "$(sed -n "s/^$n = os.environ.get('\([A-Z0-9_]*\)'.*/\1/p" "$ZYNTHIAN_GUI_CONFIG" | head -n 1)"
	}
	same=1
	for k in $STOCK_KEYS; do
		d=$(default "$k")
		[ -n "$d" ] && [ "$d" = "$(val "$S" "$k")" ] || { same=0; echo "     $k: zynthian-ui '${d}' stock.sh '$(val "$S" "$k")'"; }
	done
	check "stock.sh is zynthian-ui's own defaults" test $same = 1
	# every token the vintage drawing reads (TK_DRAWING_TOKENS: seven colours and ZYNTHIAN_UI_ + each TK_GEOMETRY name)
	tokens=$(python3 - "$ZYNTHIAN_GUI_CONFIG" <<-'EOF'
		import ast, sys
		tree = ast.parse(open(sys.argv[1]).read())
		found = {}
		for n in tree.body:
		    if isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "TK_GEOMETRY":
		        found["geometry"] = ["ZYNTHIAN_UI_" + e.elts[0].value for e in n.value.elts]
		    if isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "TK_DRAWING_TOKENS":
		        found["colours"] = [e.value for e in n.value.left.elts]
		print("\n".join(found.get("colours", []) + found.get("geometry", [])))
	EOF
	)
	check "vintage.sh sets every token the vintage drawing reads ($(echo "$tokens" | grep -c .)), between the colours and the look" \
		test -n "$tokens" -a "$(keys "$V" | sed '1,16d;$d' | sort)" = "$(echo "$tokens" | sort)"
else
	bad "against zynthian-ui: ZYNTHIAN_GUI_CONFIG names no file"
fi

# --- set_ui_look.sh on copies of the envars
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
E=$work/zynthian_envars.sh
envars() { # a config with the stock look, one colour changed by hand
	sed 's/^export ZYNTHIAN_UI_COLOR_INFO=.*/export ZYNTHIAN_UI_COLOR_INFO="#123456"/' "$S" > "$E"
	echo 'export ZYNTHIAN_UI_POWER_SAVE_MINUTES="60"' >> "$E"
}
look() { ZYNTHIAN_SYS_DIR=$HERE/.. bash "$SCRIPT" "$@" > "$work/out" 2>&1; }

envars
look --keep-changed vintage "$E"
check "--keep-changed applies the look where the value is stock or unset" \
	test -n "$(val "$V" ZYNTHIAN_UI_COLOR_BG)" -a "$(val "$E" ZYNTHIAN_UI_COLOR_BG)" = "$(val "$V" ZYNTHIAN_UI_COLOR_BG)" -a "$(val "$E" ZYNTHIAN_UI_LOOK)" = vintage
check "--keep-changed leaves a colour changed by hand, and names it" \
	test "$(val "$E" ZYNTHIAN_UI_COLOR_INFO)" = "#123456" -a "$(grep -c ZYNTHIAN_UI_COLOR_INFO "$work/out")" -ge 1
check "other settings stay" grep -qx 'export ZYNTHIAN_UI_POWER_SAVE_MINUTES="60"' "$E"
cp "$E" "$work/once"
look --keep-changed vintage "$E"
check "a second run changes nothing" cmp -s "$E" "$work/once"

look vintage "$E"
same=1
for k in $(keys "$V"); do [ "$(val "$E" "$k")" = "$(val "$V" "$k")" ] && [ "$(grep -c "^export $k=" "$E")" = 1 ] || same=0; done
check "a look chosen by name sets every key it has, a hand change included, each once" test $same = 1

look stock "$E"
check "back to stock: the drawing is stock and the colours are stock's" \
	test "$(val "$E" ZYNTHIAN_UI_LOOK)" = stock -a "$(val "$E" ZYNTHIAN_UI_COLOR_BG)" = "$(val "$S" ZYNTHIAN_UI_COLOR_BG)"

envars; cp "$E" "$work/before"
look no-such-look "$E"; rc=$?
check "an unknown look is refused by name, exit 2, nothing written" \
	test $rc = 2 -a "$(grep -c no-such-look "$work/out")" -ge 1 -a -z "$(cmp "$E" "$work/before")"
look; rc=$?
check "no look: usage, exit 2" test $rc = 2

[ $fails = 0 ] && echo "ui-looks: all checks pass" || echo "ui-looks: $fails failed"
[ $fails = 0 ]
