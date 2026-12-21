#!/bin/bash
#******************************************************************************
# The packages config/openmixer-packages lists install from the channel and
# carry what zynthian-ui imports at its start: plugin-hostd's Python client
# (plugin_hostd_protocol) and omx-contract's readers (omx_contract.scale,
# omx_contract.catalog). The control-surface libraries its Mackie Control
# driver loads (libsurface-mackie.so.0 over libmackie, libsurface-diginet.so.0
# over libdiginet) are config/openmixer-packages-optional: each installs and
# loads where this cell serves it, and is skipped, saying so, where it does not
# (owner 2026-12-22). The recipe and the install check read the two lists
# through scripts/omx-packages.sh, never a list of their own.
# The channel is added as the recipe adds it: the openmixer-release that
# scripts/omx-fetch-release.sh checks against the pinned archive key.
#
# Container only: it installs packages. Needs debian:trixie, root, gnupg,
# gpgv, curl and ca-certificates:
#
#   tests/omx-packages-check.sh
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../scripts/omx-packages.sh
. "$HERE/../scripts/omx-packages.sh"

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

[ -f /run/.containerenv ] || [ -f /.dockerenv ] || [ -n "$OMX_CHECK_IN_CONTAINER" ] ||
	{ echo "container only: it installs packages"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run it as root"; exit 2; }

for f in scripts/recipes/install_openmixer.sh tests/default-install-check.sh; do
	check "$f reads the lists through scripts/omx-packages.sh" grep -q 'scripts/omx-packages.sh' "$HERE/../$f"
	for p in $(omx_packages_required) $(omx_packages_optional); do
		check "$f names no $p in a list of its own" bash -c "! grep -Eq '^PACKAGES=.*[\" ]$p([\" ]|\$)' '$HERE/../$f'"
	done
done
for p in $(omx_packages_optional); do
	check "config/openmixer-packages does not also require the optional $p" bash -c "! grep -qx '$p' '$HERE/../config/openmixer-packages'"
done

packages=$(omx_packages_required)
w=$(mktemp -d)
chmod 755 "$w"
if env -u BASE_URL -u SUITE -u ARCHIVE_KEYS -u FETCH "$HERE/../scripts/omx-fetch-release.sh" "$w/openmixer-release.deb" &&
	apt-get install -y -qq --no-install-recommends "$w/openmixer-release.deb" >/dev/null && apt-get update -qq; then
	ok "the channel is added (openmixer-release checked against the pinned key)"
else
	bad "the channel is added (openmixer-release checked against the pinned key)"
	echo "-- 0/0 further checks: no channel"; exit 1
fi
# python3 is on every Zynthian; the list must bring the rest
apt-get install -y -qq --no-install-recommends python3 >/dev/null
# shellcheck disable=SC2086 # one word per package
check "the required list installs: $packages" apt-get install -y -qq --no-install-recommends $packages
# the optional ones this cell serves, one apt call each: a name not served is skipped and said, never a red
optional_served=$(omx_packages_optional_served)
for p in $optional_served; do
	check "the optional $p, served in this cell, installs" apt-get install -y -qq --no-install-recommends "$p"
done
dpkg-query -W $packages $optional_served 2>/dev/null | sed 's/^/   | /'
check "python3 -c 'import plugin_hostd_protocol'" python3 -c 'import plugin_hostd_protocol'
check "its Protocol reads the installed table" python3 -c 'import plugin_hostd_protocol; plugin_hostd_protocol.Protocol()'
check "python3 -c 'import omx_contract.scale, omx_contract.catalog'" python3 -c 'import omx_contract.scale, omx_contract.catalog'
# what zynthian-ui's Mackie Control driver loads through ctypes, by the sonames it names: checked for each
# optional package installed above (package -> soname), and said as skipped where the cell serves none
soname_of() { case "$1" in libsurface0) echo libsurface.so.0 ;; libsurface-mackie0) echo libsurface-mackie.so.0 ;; libsurface-diginet0) echo libsurface-diginet.so.0 ;; esac; }
for p in $(omx_packages_optional); do
	so=$(soname_of "$p")
	[ -n "$so" ] || continue
	case " $optional_served " in
	*" $p "*) check "python3 ctypes loads $so" python3 -c "import ctypes; ctypes.CDLL('$so')" ;;
	*) echo "skip optional $p not served in this cell: ctypes $so not checked" ;;
	esac
done
case " $optional_served " in
*" libsurface-mackie0 "*) check "libsurface-mackie.so.0 exports surface_mackie_open" python3 -c "import ctypes; ctypes.CDLL('libsurface-mackie.so.0').surface_mackie_open" ;;
esac

[ "$fails" = 0 ] && echo "-- all checks passed" || echo "-- $fails checks failed"
[ "$fails" = 0 ]
