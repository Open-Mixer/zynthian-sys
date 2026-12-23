#!/bin/bash
# If a download fails or breaks off, the recipe must end with an error and keep the installed plugins. Then
# update_zynthian_recipes.sh doesn't save the patch level, and the next update installs the new ones.
#
# Uses a temporary folder, small made-up archives and stand-ins for wget and unzip: nothing is downloaded or installed.

recipes=$(realpath "$(dirname "$0")/../scripts/recipes")
export W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export ZYNTHIAN_PLUGINS_DIR="$W/plugins" MACHINE_HW_NAME="aarch64"
failed=0

# Like wget: -O empties the file first, without it a second file gets the name FILE.1. An error is code 4.
# Download number $BAD of the recipe fails: $HOW is "fails" (nothing arrives) or "breaks off" (a part of the file stays)
function wget {
	local out="" archive
	if [ "$1" == "-O" ]; then out="$2"; : > "$out"; shift 2; fi
	archive=$(basename "$1")
	[ "$out" ] || { out="$archive"; [ ! -e "$out" ] || out="$archive.1"; }
	case "$archive" in ob-xf-assets-*) archive="ob-xf-assets.zip";; ob-xf-*) archive="ob-xf.zip";; esac
	echo "$archive" >> "$W/downloads"
	if [ "$(wc -l < "$W/downloads")" == "$BAD" ]; then
		[ "$HOW" == "fails" ] || head -c 60 "$W/archives/$archive" > "$out"
		return 4
	fi
	cp "$W/archives/$archive" "$out"
}
function unzip { python3 -m zipfile -e "$1" . ; }
export -f wget unzip

# check RECIPE NUMBER-OF-DOWNLOADS FOLDER...: the folders are what the recipe installs
function check {
	local recipe=$1 downloads=$2 rc result folder; shift 2
	# The only path that isn't in the plugins folder
	sed "s|/usr/local/share|$W/share|" "$recipes/install_${recipe}_prebuilt.sh" > "$W/recipe.sh"
	for BAD in $(seq "$downloads"); do for HOW in "fails" "breaks off"; do
		export BAD HOW
		result=""
		rm -rf "$W/plugins" "$W/share"; mkdir -p "$W/plugins/lv2-presets" "$W/share"
		for folder in "$@" plugins/lv2/other.lv2; do mkdir -p "$W/$folder"; echo "old" > "$W/$folder/version"; done

		rm -f "$W/downloads"
		bash "$W/recipe.sh" &> /dev/null && result+=" no error,"
		for folder in "$@" plugins/lv2/other.lv2; do [ -f "$W/$folder/version" ] || result+=" $(basename "$folder") is gone,"; done

		BAD=0 bash "$W/recipe.sh" &> /dev/null || result+=" the next update fails,"
		for folder in "$@"; do grep -qs "new" "$W/$folder/version" || result+=" $(basename "$folder") isn't updated afterwards,"; done

		echo "$recipe, download $BAD $HOW: ${result:-OK}"
		[ "$result" ] && failed=1
	done; done
}

# The archives, with the folders of the real ones
mkdir -p "$W/archives" "$W/new"; cd "$W/new" || exit 1
for folder in guitarix/gx_amp.lv2 dexed/dexed.lv2 dexed/dexed-DCDCollection.lv2 samplv1.lv2 faust-plugins/granulator.lv2 \
	obxf_products/OB-Xf.lv2 "Surge Synth Team/OB-Xf/Themes" "Surge Synth Team/OB-Xf/Patches"; do
	mkdir -p "$folder"; echo "new" > "$folder/version"
done
touch obxf_products/LICENSE obxf_products/Readme.txt
for name in guitarix dexed samplv1.lv2 faust-plugins; do tar cJf "$W/archives/$name.tar.xz" "$name"; done
python3 -m zipfile -c "$W/archives/ob-xf.zip" obxf_products
python3 -m zipfile -c "$W/archives/ob-xf-assets.zip" "Surge Synth Team"

check guitarix 1 plugins/lv2/gx_amp.lv2
check dexed 1 plugins/lv2/dexed.lv2 plugins/lv2-presets/dexed-DCDCollection.lv2
check samplv1 1 plugins/lv2/samplv1.lv2
check faust-plugins 1 plugins/lv2/granulator.lv2
check OB-Xf 2 plugins/lv2/OB-Xf.lv2 "share/Surge Synth Team/OB-Xf/Themes" "share/Surge Synth Team/OB-Xf/Patches"
exit $failed
