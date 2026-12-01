#!/bin/bash
# pipewire-jack with upstream's jack_client_close fix, for the PipeWire option (sbin/zynthian_pipewire.sh)
#
# Since PipeWire 1.3.81 jack_client_close() frees its ports' memory maps twice (PipeWire #5455): a JACK client that
# closes with linked ports, as mod-host removing a plugin does, can crash. Upstream fixed it in 3aa4cf18f, first
# released in 1.6.10; Debian trixie and Raspberry Pi OS ship 1.4.2. This rebuilds the installed PipeWire source
# package with that commit, as version <installed>+zynthian1, and installs the rebuilt packages that are installed.
# Nothing is done when the installed pipewire-jack already has the fix.
#
# Needs the deb-src line of the archive the installed pipewire comes from.

set -e

PIPEWIRE_SH=${ZYNTHIAN_SYS_DIR:-/zynthian/zynthian-sys}/sbin/zynthian_pipewire.sh
FIX_COMMIT=3aa4cf18f752cddbfaab2eaacb90da63fad577a2
FIX_URL=https://gitlab.freedesktop.org/pipewire/pipewire/-/commit/$FIX_COMMIT.patch

if "$PIPEWIRE_SH" jack-fix; then
	echo "pipewire-jack $(dpkg-query -W -f '${Version}' pipewire-jack) has the jack_client_close fix"
	exit 0
fi

version=$(dpkg-query -W -f '${Version}' pipewire-jack)
if ! apt-get source --print-uris "pipewire=$version" 2>/dev/null | grep -q "\.dsc'"; then
	echo "No source for pipewire $version: add the deb-src line of the archive it comes from, then apt-get update" >&2
	exit 1
fi

apt-get -y build-dep "pipewire=$version"

build_dir=${ZYNTHIAN_SW_DIR:-/zynthian/zynthian-sw}/pipewire-jack-build
rm -rf "$build_dir"
mkdir -p "$build_dir"
cd "$build_dir"
apt-get source "pipewire=$version"
cd pipewire-*/

curl -fsSL "$FIX_URL" -o debian/patches/zynthian-jack-client-close-5455.patch
echo zynthian-jack-client-close-5455.patch >>debian/patches/series
{
	echo "pipewire ($version+zynthian1) UNRELEASED; urgency=medium"
	echo
	echo "  * pipewire-jack: free port and clear buffers before disconnect (PipeWire #5455, upstream ${FIX_COMMIT:0:9})"
	echo
	echo " -- Zynthian <info@zynthian.org>  $(date -R)"
	echo
	cat debian/changelog
} >debian/changelog.new
mv debian/changelog.new debian/changelog

DEB_BUILD_OPTIONS="nocheck nodoc parallel=$(nproc)" dpkg-buildpackage -b -uc -us

# the rebuilt packages that are installed, together: they depend on each other at the same version
cd ..
debs=()
for deb in ./*.deb; do
	pkg=$(dpkg-deb -f "$deb" Package)
	if dpkg-query -W -f '${Status}' "$pkg" 2>/dev/null | grep -q "ok installed"; then
		debs+=("$deb")
	fi
done
apt-get install -y "${debs[@]}"

"$PIPEWIRE_SH" jack-fix
echo "pipewire-jack $(dpkg-query -W -f '${Version}' pipewire-jack) has the jack_client_close fix"
cd /
rm -rf "$build_dir"
