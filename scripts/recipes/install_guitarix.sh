#!/bin/bash

set -x

# guitarix.lv2
#REQUIRE: liblrdf-dev libboost-system-dev libzita-convolver-dev libzita-resampler-dev fonts-roboto

#dowload, compile and install guitarix
cd $ZYNTHIAN_PLUGINS_SRC_DIR

if [ -d "guitarix" ]; then
	rm -rf "guitarix"
fi

git clone https://github.com/brummer10/guitarix.git
# Gx Tape Stereo includes the mono noiser and calls its stereo entry (0) without SSE: a crash on its first block
git -C guitarix apply "$ZYNTHIAN_RECIPE_DIR/patches/guitarix-gxtape_st-noiser.patch" || exit 1
cd guitarix/trunk
./waf configure --no-standalone --no-lv2-gui --disable-sse --lv2dir=$ZYNTHIAN_PLUGINS_DIR/lv2 --no-avahi --no-bluez --no-faust --mod-lv2
./waf build -j 3
./waf install
./waf clean
cd ../..
