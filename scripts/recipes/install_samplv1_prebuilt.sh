#!/bin/bash
set -e  # a failed download must not remove the installed plugin

BASE_URL_DOWNLOAD="https://os.zynthian.org/plugins/aarch64"

cd "$ZYNTHIAN_PLUGINS_DIR/lv2"

wget -O "samplv1.lv2.tar.xz" "$BASE_URL_DOWNLOAD/samplv1.lv2.tar.xz"
tar xfv "samplv1.lv2.tar.xz"
rm -f "samplv1.lv2.tar.xz"
