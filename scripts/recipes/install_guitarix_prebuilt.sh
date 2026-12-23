#!/bin/bash
set -e  # a failed download must not remove the installed plugin

BASE_URL_DOWNLOAD="https://os.zynthian.org/plugins/aarch64"

cd $ZYNTHIAN_PLUGINS_DIR

wget -O "guitarix.tar.xz" "$BASE_URL_DOWNLOAD/guitarix.tar.xz"
tar xfv "guitarix.tar.xz"
rm -f "guitarix.tar.xz"

pushd guitarix
for lv2_dir in *; do
	rm -rf "../lv2/$lv2_dir"
	mv "$lv2_dir" "../lv2"
done
popd
rm -rf "guitarix"
