#!/bin/bash
#******************************************************************************
# The install recipe on a device whose channel cell does not serve every
# control-surface library (today: every arm64 cell; libsurface was never
# released as a Debian package, zynthian-sys#113): apt installs a list in ONE
# call and fails it whole on the first unknown name, so one unserved optional
# name in config/openmixer-packages installed NOTHING, and every later check
# (the Python client, the contract readers) failed as a cascade. Owner ruling
# 2026-12-22: the surface libraries are config/openmixer-packages-optional,
# installed only where served, each skip said in one line.
#
# The recipe runs against a stubbed apt that behaves as apt does: a name not in
# the cell's SERVED set fails the whole install call. Three cells:
#   production today   none of the optional set served   -> the required list installs, 4 skips said
#   devel/rolling      libmackie0 served                 -> libmackie0 installs too, 3 skips said
#   a future cell      all four served                   -> all install, nothing skipped
# Red before the split: the first cell's install failed on libmackie0 and the
# recipe installed nothing. Sabotage: put libsurface0 back in the required
# list and the first two cells go red again.
#
# Container only (the recipe writes /etc/tmpfiles.d), as root:
#
#   podman run --rm -v $PWD:/src:ro debian:trixie bash -c \
#     'cp -a /src /w && /w/tests/omx-packages-optional-check.sh'
#******************************************************************************

HERE=$(cd "$(dirname "$0")" && pwd)
SYS=$HERE/..
[ -f /run/.containerenv ] || [ -f /.dockerenv ] || [ -n "$OMX_CHECK_IN_CONTAINER" ] ||
	{ echo "container only: the recipe writes /etc/tmpfiles.d"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run it as root"; exit 2; }

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

# shellcheck source=../scripts/omx-packages.sh
. "$SYS/scripts/omx-packages.sh"
REQUIRED=$(omx_packages_required)
OPTIONAL=$(omx_packages_optional)
# what the production channel serves for trixie arm64 (its Packages index, 2026-12-22): the cell a device installs
# from, as a FACT of its own, never derived from the list under test. devel/rolling adds libmackie0 0.1.2; no cell
# serves libsurface (its Debian build was never released, zynthian-sys#113 §8).
PRODUCTION_SERVED="plugin-hostd omx-clap-host omx-plugins omx-panel plugin-qualify python3-plugin-hostd-protocol python3-omx-contract libomxdsp-view0 omx-rta-read libdiginet0 libdiginet-transport0"
DEVEL_SERVED="$PRODUCTION_SERVED libmackie0"

echo "== the two lists"
check "config/openmixer-packages-optional names the four control-surface libraries" \
	test "$OPTIONAL" = "libmackie0 libsurface0 libsurface-mackie0 libsurface-diginet0"
for p in $OPTIONAL; do
	check "config/openmixer-packages does not require the optional $p" bash -c "! grep -qx '$p' '$SYS/config/openmixer-packages'"
done
check "the required list is not empty" test -n "$REQUIRED"
for p in $REQUIRED; do
	check "the required $p is served in production (one unknown name fails the whole apt call)" bash -c "case ' $PRODUCTION_SERVED ' in *' $p '*) exit 0 ;; *) exit 1 ;; esac"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" /var/lib/omx
stub() { printf '#!/bin/bash\n%s\n' "$2" >"$work/bin/$1"; chmod +x "$work/bin/$1"; }
# apt as it behaves: policy answers a candidate for a served name and "N: Unable to locate" for the rest (exit 0);
# install fails the WHOLE call (exit 100) on the first name not served, else records each name installed
stub apt-cache 'case "$1" in policy) if grep -qx "$2" "$SERVED"; then printf "%s:\n  Installed: (none)\n  Candidate: 1.0\n  Version table:\n" "$2"; else echo "N: Unable to locate package $2" >&2; fi ;; esac'
stub apt-get 'echo "$*" >>"$APT_LOG"
case "$*" in *" install "*) ;; *) exit 0 ;; esac
seen=0
for a in "$@"; do
	[ "$seen" = 1 ] || { [ "$a" = install ] && seen=1; continue; }
	case "$a" in -*|*.deb) continue ;; esac
	grep -qx "$a" "$SERVED" || { echo "E: Unable to locate package $a" >&2; exit 100; }
done
for a in "$@"; do
	case "$a" in -*|*.deb|install|update) continue ;; esac
	echo "$a" >>"$INSTALLED"
done'
stub dpkg "case \"\$1\" in --print-architecture) echo arm64 ;; --compare-versions) exec $(command -v dpkg) \"\$@\" ;; esac"
stub dpkg-query 'p=${!#}
case "$*" in
*Status*) grep -qx "$p" "$INSTALLED" && printf "install ok installed" || exit 1 ;;
*Version*) case "$p" in openmixer-release) printf 1-11 ;; *) grep -qx "$p" "$INSTALLED" && printf 1.0 || exit 1 ;; esac ;;
*) exit 1 ;;
esac'
stub plugin-hostd 'exit 0'
stub omx-clap-scan 'exit 0'
stub systemctl 'case "$1" in is-enabled) echo disabled; exit 1 ;; esac'

# recipe <cell name> <served names...>: the recipe on a fresh device whose cell serves exactly those names
recipe() {
	local cell=$1
	shift
	rm -rf "${work:?}/$cell"
	mkdir -p "$work/$cell/config"
	printf '%s\n' "$@" >"$work/$cell/served"
	echo openmixer-release >"$work/$cell/installed"
	: >"$work/$cell/apt.log"
	PATH="$work/bin:$PATH" SERVED="$work/$cell/served" INSTALLED="$work/$cell/installed" APT_LOG="$work/$cell/apt.log" \
		APT_PIN="$work/$cell/apt-pin" LS_APT_PIN="$work/$cell/ls-apt-pin" APT_HOOK="$work/$cell/apt-hook" \
		TESTING_SOURCE="$work/$cell/openmixer-testing.sources" \
		ZYNTHIAN_SYS_DIR=$SYS ZYNTHIAN_CONFIG_DIR=$work/$cell/config ZYNTHIAN_MY_DATA_DIR=$work/$cell/my-data \
		SYSTEM_UNIT_DIRS="$work/$cell/units" QUALIFY_CONF=$work/$cell/qualify.conf OMX_PANEL_BASE=$work/$cell/no-base \
		"$SYS/scripts/recipes/install_openmixer.sh" >"$work/$cell/recipe.log" 2>&1
	echo $? >"$work/$cell/recipe.rc"
	# a failed run says why: the recipe's notes and the apt calls it made
	[ "$(cat "$work/$cell/recipe.rc")" = 0 ] || { grep -E 'note:|Installing|^E:' "$work/$cell/recipe.log"; sed 's/^/   apt-get /' "$work/$cell/apt.log"; } | sed 's/^/   | /' | head -20
}
installed() { grep -qx "$2" "$work/$1/installed"; }
not_installed() { ! grep -qx "$2" "$work/$1/installed"; }
said_skipped() { grep -qx "optional $2: not served in this cell, skipped" "$work/$1/recipe.log"; }
# the apt install calls naming a package of the list (the recipe's font and GUI installs are its own calls)
# shellcheck disable=SC2086 # one -e per name
list_install_calls() { grep ' install ' "$work/$1/apt.log" | grep -c -w -e ${REQUIRED// / -e }; }

# shellcheck disable=SC2086 # one word per package
echo "== a production cell today: none of the optional set served"
recipe production $PRODUCTION_SERVED
check "the recipe succeeds (rc 0)" test "$(cat "$work/production/recipe.rc")" = 0
check "the packages step is marked done" grep -qx packages "$work/production/config/openmixer-defaults"
for p in $REQUIRED; do
	check "$p is installed" installed production "$p"
done
for p in $OPTIONAL; do
	check "$p is not installed" not_installed production "$p"
	check "the skip of $p is said in one line" said_skipped production "$p"
done
check "the required list went in one apt install call" test "$(list_install_calls production)" = 1
check "no apt call named an optional package" bash -c "! grep ' install ' '$work/production/apt.log' | grep -q -w -e ${OPTIONAL// / -e }"
sed -n 's/^/   | /p' "$work/production/recipe.log" | grep -E 'optional |Installing|did not install' | head -8

# shellcheck disable=SC2086
echo "== devel/rolling: libmackie0 served too"
recipe devel $DEVEL_SERVED
check "the recipe succeeds (rc 0)" test "$(cat "$work/devel/recipe.rc")" = 0
check "libmackie0 is installed" installed devel libmackie0
check "libmackie0 is not said skipped" bash -c "! grep -q 'optional libmackie0' '$work/devel/recipe.log'"
for p in libsurface0 libsurface-mackie0 libsurface-diginet0; do
	check "$p is skipped, said" said_skipped devel "$p"
done
check "the recipe's summary reports libmackie0 installed" grep -q 'installed libmackie0' "$work/devel/recipe.log"

# shellcheck disable=SC2086
echo "== a cell serving the whole optional set"
recipe full $PRODUCTION_SERVED $OPTIONAL
check "the recipe succeeds (rc 0)" test "$(cat "$work/full/recipe.rc")" = 0
for p in $OPTIONAL; do
	check "$p is installed" installed full "$p"
done
check "nothing is said skipped" bash -c "! grep -q 'not served in this cell' '$work/full/recipe.log'"

echo "== the reader run as a command (what ci.yml's default-install job calls)"
check "optional-served with nothing served answers no name" \
	test -z "$(PATH="$work/bin:$PATH" SERVED=/dev/null "$SYS/scripts/omx-packages.sh" optional-served 2>/dev/null)"
check "optional-served with libmackie0 served answers it alone" \
	test "$(PATH="$work/bin:$PATH" SERVED="$work/devel/served" "$SYS/scripts/omx-packages.sh" optional-served 2>/dev/null)" = libmackie0
check "optional-served says each skip on stderr" \
	test "$(PATH="$work/bin:$PATH" SERVED="$work/devel/served" "$SYS/scripts/omx-packages.sh" optional-served 2>&1 >/dev/null | grep -c 'not served in this cell, skipped')" = 3
check "required answers the list" test "$("$SYS/scripts/omx-packages.sh" required)" = "$REQUIRED"

[ "$fails" = 0 ] && echo "-- all checks passed" || echo "-- $fails checks failed"
[ "$fails" = 0 ]
