#!/bin/bash
#******************************************************************************
# install_dexed_lv2.sh's patch, on Dexed's own source: a Controllers built in
# memory that holds a stale pointer starts with no engine (core == NULL), so
# Dexed's first setEngineType picks one. Unpatched, core keeps the stale
# pointer and the first note renders through it (omx-clap-core#298).
#
# Both arms run here: the unpatched source must read the stale pointer (else
# this probe cannot see the defect and proves nothing), the patched one NULL.
#
#   tests/dexed-core-null-check.sh [dexed.lv2 checkout]   (default: a fresh clone)
#******************************************************************************

set -u
HERE=$(cd "$(dirname "$0")" && pwd)
PATCH=$HERE/../scripts/recipes/patches/dexed-controllers-core-null.patch
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }

if [ -n "${1:-}" ]; then
	cp -a "$1" "$WORK/dexed.lv2"
else
	git clone -q https://github.com/dcoredump/dexed.lv2 "$WORK/dexed.lv2" || { echo "FAIL clone"; exit 1; }
fi
cp -a "$WORK/dexed.lv2" "$WORK/patched"
git -C "$WORK/patched" apply "$PATCH" && ok "the patch applies to dexed.lv2 $(git -C "$WORK/dexed.lv2" rev-parse --short HEAD)" \
	|| bad "the patch does not apply"

# The probe builds a Controllers where the heap held the qword 0x18 (the stale word gdb read on a Pi 5) and prints
# whether core is NULL.
cat > "$WORK/probe.cpp" <<'CPP'
#include <new>
#include <stdint.h>
#include "controllers.h"
int main() {
    alignas(Controllers) static unsigned char mem[sizeof(Controllers)];
    for (size_t i = 0; i + 8 <= sizeof mem; i += 8)
        *(uint64_t *)(mem + i) = 0x18;
    Controllers *c = new (mem) Controllers();
    return c->core == NULL ? 0 : 3;
}
CPP
probe() {
	${CXX:-g++} -std=c++11 -I"$1/src" -I"$1/src/msfa" -o "$WORK/probe-$2" "$WORK/probe.cpp" || return 2
	"$WORK/probe-$2"
}

probe "$WORK/dexed.lv2" unpatched
rc=$?
if [ $rc = 3 ]; then ok "unpatched: core keeps the stale pointer (the defect, seen)"; else bad "unpatched: rc $rc, the probe does not see the defect"; fi
probe "$WORK/patched" patched
rc=$?
if [ $rc = 0 ]; then ok "patched: core starts NULL"; else bad "patched: rc $rc, core is not NULL"; fi

[ $fails = 0 ] || { echo "$fails failed"; exit 1; }
