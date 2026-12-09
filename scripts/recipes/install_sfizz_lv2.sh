#!/bin/bash
# Sfizz's LV2 plugin, so that a chain can run Sfizz as a plugin beside the native engine (sfizz_jack).
# Since sfizz 1.2 the plugins are built from sfizz-ui, not from the library's repository that install_sfizz.sh
# builds: its release tarball carries the library and the plugin sources. LV2 only, without its UI, and with the
# library linked in, so the bundle needs nothing installed beside it.

sfizz_ui_version="1.2.3"
sfizz_ui_sha256="ae1a0ea014eae9923b2b8e7b90d35dcebc309301fd82abaf13cbb55f01581c76"
sfizz_ui_tarball="sfizz-$sfizz_ui_version.tar.gz"

cd $ZYNTHIAN_PLUGINS_SRC_DIR
rm -rf "sfizz-$sfizz_ui_version" "$sfizz_ui_tarball"
wget "https://github.com/sfztools/sfizz-ui/releases/download/$sfizz_ui_version/$sfizz_ui_tarball"
if ! echo "$sfizz_ui_sha256  $sfizz_ui_tarball" | sha256sum -c -; then
	rm -f "$sfizz_ui_tarball"
	exit 1
fi
if ! tar xzf "$sfizz_ui_tarball"; then
	rm -rf "$sfizz_ui_tarball" "sfizz-$sfizz_ui_version"
	exit 1
fi
rm -f "$sfizz_ui_tarball"

cd "sfizz-$sfizz_ui_version"
if ! cmake -B build -DCMAKE_BUILD_TYPE=Release \
	-DPLUGIN_LV2=ON -DPLUGIN_LV2_UI=OFF -DPLUGIN_VST3=OFF -DPLUGIN_PUREDATA=OFF \
	-DSFIZZ_JACK=OFF -DSFIZZ_RENDER=OFF -DSFIZZ_SHARED=OFF -DSFIZZ_TESTS=OFF -DSFIZZ_DEMOS=OFF -DSFIZZ_BENCHMARKS=OFF ||
	! cmake --build build -j 4; then
	echo "Sfizz LV2 could not be built"
	exit 1
fi
bundle=build/sfizz.lv2
if [ ! -f "$bundle/manifest.ttl" ] || [ ! -f "$bundle/Contents/Binary/sfizz.so" ]; then
	echo "Sfizz LV2 was not built"
	exit 1
fi
rm -rf "$ZYNTHIAN_PLUGINS_DIR/lv2/sfizz.lv2"
cp -a "$bundle" "$ZYNTHIAN_PLUGINS_DIR/lv2/sfizz.lv2"
cd ..

rm -rf "sfizz-$sfizz_ui_version"
