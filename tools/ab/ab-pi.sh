#!/bin/bash
# ******************************************************************************
# The A/B experiment's frame on a Zynthian: everything it touches is snapshotted first and given back after.
#
#   ab-pi.sh prepare     take /root/pi-busy (atomically, refused when held), snapshot what is touched (zynthian_envars.sh,
#                        the systemd units, /etc/pipewire*, the dpkg selections, the JACK ports and connections while
#                        jack2 runs), install PipeWire beside jack2 (nothing replaced: pipewire-jack's libjack lives in
#                        its own directory and is only used through LD_LIBRARY_PATH), mask the login PipeWire units,
#                        stop zynthian and jack2
#   ab-pi.sh restore     purge exactly the packages prepare added, unmask, start jack2 and zynthian, and PROVE the device
#                        is back: same dpkg selections, same envars and units, jack2 + zynthian active and the same JACK
#                        ports as before; then release the lock. Exit 1 (lock kept) when any of that differs.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
AB_DIR=${AB_DIR:-/root/ab}
SNAP=$AB_DIR/snapshot
LOCK=/root/pi-busy
PKGS="pipewire pipewire-jack wireplumber pipewire-alsa pipewire-bin libspa-0.2-bluetooth"
USER_UNITS="pipewire.socket pipewire.service wireplumber.service pipewire-pulse.socket pipewire-pulse.service filter-chain.service"

ports() { jack_lsp 2>/dev/null | sort; }

wait_ports() { # zynthian's own clients are up when its mixer registers
	local i
	for i in $(seq 1 120); do
		jack_lsp 2>/dev/null | grep -q '^zynmixer' && return 0
		sleep 1
	done
	return 1
}

case "${1:-}" in
prepare)
	( set -C; printf 'holder: L7 zynthian-on-pipewire A/B (%s)\nsince: %s\nby: ab-pi.sh, restores jack2 + zynthian on release\n' \
		"${HOLDER:-lane}" "$(date -u +%FT%TZ)" > "$LOCK" ) 2>/dev/null || { echo "BUSY: $(cat $LOCK)"; exit 75; }
	mkdir -p "$SNAP"
	cp -a /zynthian/config/zynthian_envars.sh "$SNAP/"
	tar -C / -cf "$SNAP/units.tar" etc/systemd/system 2>/dev/null
	ls -d /etc/pipewire* 2>/dev/null > "$SNAP/etc-pipewire.list"
	tar -C / -cf "$SNAP/etc-pipewire.tar" $(sed 's|^/||' "$SNAP/etc-pipewire.list") 2>/dev/null
	dpkg --get-selections | sort > "$SNAP/selections"
	systemctl is-active jack2 zynthian > "$SNAP/active" 2>&1
	ports > "$SNAP/ports"
	jack_lsp -c 2>/dev/null > "$SNAP/connections"
	cp -a /zynthian/zynthian-my-data/snapshots/last_state.zss "$SNAP/" 2>/dev/null
	echo "snapshot: $(wc -l < "$SNAP/ports") JACK ports, $(wc -l < "$SNAP/selections") packages"
	DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $PKGS > "$SNAP/apt-install.log" 2>&1 \
		|| { echo "FAIL apt install (see $SNAP/apt-install.log)"; exit 1; }
	dpkg --get-selections | sort > "$SNAP/selections.after"
	comm -13 "$SNAP/selections" "$SNAP/selections.after" | awk '{print $1}' > "$SNAP/added"
	systemctl --global mask $USER_UNITS 2>/dev/null
	echo "installed: $(tr '\n' ' ' < "$SNAP/added")"
	systemctl stop zynthian jack2
	echo "PREPARED: zynthian and jack2 stopped, lock held"
	;;
restore)
	"$(dirname "$0")/ab-stack.sh" down 2>/dev/null
	pkill -x jackd; pkill -x pipewire; pkill -x wireplumber
	systemctl --global unmask $USER_UNITS 2>/dev/null
	[ -s "$SNAP/added" ] && DEBIAN_FRONTEND=noninteractive apt-get purge -y $(cat "$SNAP/added") > "$SNAP/apt-purge.log" 2>&1
	cp -a "$SNAP/zynthian_envars.sh" /zynthian/config/zynthian_envars.sh
	tar -C / -xf "$SNAP/units.tar"
	for d in /etc/pipewire*; do [ -e "$d" ] && ! grep -qx "$d" "$SNAP/etc-pipewire.list" && rm -rf "$d"; done
	[ -s "$SNAP/etc-pipewire.tar" ] && tar -C / -xf "$SNAP/etc-pipewire.tar"
	systemctl daemon-reload
	systemctl start jack2 zynthian
	bad=0
	dpkg --get-selections | sort | cmp -s - "$SNAP/selections" || { echo "DIFF dpkg selections"; bad=1; }
	cmp -s "$SNAP/zynthian_envars.sh" /zynthian/config/zynthian_envars.sh || { echo "DIFF envars"; bad=1; }
	tar -C / -df "$SNAP/units.tar" >/dev/null 2>&1 || { echo "DIFF systemd units"; bad=1; }
	wait_ports || { echo "FAIL zynthian's clients did not register"; bad=1; }
	sleep 5
	[ "$(systemctl is-active jack2 zynthian | tr '\n' ' ')" = "active active " ] || { echo "FAIL jack2/zynthian not active"; bad=1; }
	ports | diff "$SNAP/ports" - > "$SNAP/ports.diff" || { echo "DIFF JACK ports (see $SNAP/ports.diff)"; cat "$SNAP/ports.diff"; bad=1; }
	if [ $bad = 0 ]; then
		rm -f "$LOCK"
		echo "RESTORED: packages, envars, units as before; jack2 + zynthian active; $(wc -l < "$SNAP/ports") JACK ports as before; lock released"
	else
		echo "NOT RESTORED: lock kept"
		exit 1
	fi
	;;
*)
	echo "usage: $0 prepare|restore" >&2
	exit 2
	;;
esac
