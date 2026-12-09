#!/bin/bash
#******************************************************************************
# The native engines' LV2 forms reach an image (zynthian-sys#92). The update
# patch 20261204.2 of scripts/update_zynthian_recipes.sh, run as written in a
# sandbox (apt-get and apt-mark are stand-ins that log their arguments):
#   - installs zynaddsubfx-lv2 from Debian's trixie, named by release, so
#     KXStudio's 5:3.0.5 cannot win by its epoch, and holds it;
#   - puts setBfree's b_synth bundle in the LV2 folder from the build tree,
#     and a second run leaves one bundle, not one inside the other;
#   - with no build tree, runs install_setbfree.sh, and that recipe installs
#     b_synth beside b_whirl.
#
#   tests/native-engines-lv2-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
UPDATE=$HERE/../scripts/update_zynthian_recipes.sh
SETBFREE=$HERE/../scripts/recipes/install_setbfree.sh
PATCH=20261204.2

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# the patch's block, from its apply_patch line to the fi that closes it
BLOCK=$T/block.sh
awk -v p="$PATCH" '
	$0 ~ "^if apply_patch \"" p "\"" { on = 1 }
	on { print }
	on && /^fi$/ { exit }
' "$UPDATE" >"$BLOCK"
if grep -q "apt-get" "$BLOCK" && tail -n 1 "$BLOCK" | grep -qx "fi"; then
	ok "patch $PATCH is in the update recipes"
else
	bad "patch $PATCH is not in $UPDATE"; exit 1
fi

mkdir -p "$T/bin"
for tool in apt-get apt-mark; do
	printf '#!/bin/bash\necho "%s $*" >>"%s/calls.log"\n' "$tool" "$T" >"$T/bin/$tool"
	chmod +x "$T/bin/$tool"
done

# run the block as the updater does, every patch applied
run_block() {
	(
		export PATH="$T/bin:$PATH"
		export ZYNTHIAN_SW_DIR=$1 ZYNTHIAN_PLUGINS_DIR=$T/plugins ZYNTHIAN_RECIPE_DIR=$T/recipes
		apply_patch() { return 0; }
		set -euo pipefail
		# shellcheck source=/dev/null
		source "$BLOCK"
	)
}

mkdir -p "$T/sw/setBfree/lv2/b_synth" "$T/plugins/lv2" "$T/recipes"
echo "<http://gareus.org/oss/lv2/b_synth> a <http://lv2plug.in/ns/lv2core#Plugin> ." >"$T/sw/setBfree/lv2/b_synth/manifest.ttl"
printf '#!/bin/bash\necho "install_setbfree.sh" >>"%s/calls.log"\n' "$T" >"$T/recipes/install_setbfree.sh"
chmod +x "$T/recipes/install_setbfree.sh"

if run_block "$T/sw" && run_block "$T/sw"; then ok "the patch runs, twice"; else bad "the patch failed"; fi

if grep -qx "apt-get -y install zynaddsubfx-lv2/trixie" "$T/calls.log"; then
	ok "zynaddsubfx-lv2 comes from trixie, by release"
else
	bad "zynaddsubfx-lv2 is not installed from trixie: $(grep install "$T/calls.log")"
fi
if grep -qx "apt-mark hold zynaddsubfx-lv2" "$T/calls.log"; then
	ok "zynaddsubfx-lv2 is held"
else
	bad "zynaddsubfx-lv2 is not held"
fi
inst=$(grep -n "install zynaddsubfx-lv2" "$T/calls.log" | head -1 | cut -d: -f1)
hold=$(grep -n "hold zynaddsubfx-lv2" "$T/calls.log" | head -1 | cut -d: -f1)
if [ -n "$inst" ] && [ -n "$hold" ] && [ "$inst" -lt "$hold" ]; then ok "held after it is installed"; else bad "the hold comes before the install"; fi

if [ -f "$T/plugins/lv2/b_synth.lv2/manifest.ttl" ] && ! [ -e "$T/plugins/lv2/b_synth.lv2/b_synth" ]; then
	ok "b_synth.lv2 is copied from the build tree, one bundle after two runs"
else
	bad "b_synth.lv2: $(find "$T/plugins/lv2" | tr '\n' ' ')"
fi
if grep -q "install_setbfree.sh" "$T/calls.log"; then bad "setBfree was rebuilt though its build tree is there"; else ok "no rebuild with a build tree"; fi

: >"$T/calls.log"
rm -rf "$T/plugins/lv2/b_synth.lv2"
if run_block "$T/none" && grep -qx "install_setbfree.sh" "$T/calls.log"; then
	ok "with no build tree the setBfree recipe runs"
else
	bad "with no build tree the setBfree recipe did not run"
fi

if grep -qx 'cp -a lv2/b_synth $ZYNTHIAN_PLUGINS_DIR/lv2/b_synth.lv2' "$SETBFREE" &&
	grep -qx 'cp -a lv2/b_whirl $ZYNTHIAN_PLUGINS_DIR/lv2/b_whirl.lv2' "$SETBFREE"; then
	ok "install_setbfree.sh installs b_synth beside b_whirl"
else
	bad "install_setbfree.sh does not install b_synth"
fi

[ "$fails" = 0 ] && echo "native-engines-lv2-check: all passed" || echo "native-engines-lv2-check: $fails failed"
[ "$fails" = 0 ]
