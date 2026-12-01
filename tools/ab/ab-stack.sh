#!/bin/bash
# ******************************************************************************
# The audio server of one A/B run: A = jack2 as Zynthian ships it (jackd, the options of jack2.service), B = PipeWire
# with pipewire-jack's libjack and WirePlumber, as the OpenMixer console runs. Same device, rate and period for both.
#
#   ab-stack.sh up A|B RATE FRAMES DEVICE     DEVICE is an ALSA card name: Dummy (snd-dummy) or M2 (the Mbox 2)
#   ab-stack.sh down
#   ab-stack.sh env B                         prints the environment a JACK client needs to reach B
#
# Zynthian's own jack2.service must be stopped by the caller. Nothing here is installed or enabled: B runs from a
# private XDG_CONFIG_HOME and XDG_RUNTIME_DIR under $AB_DIR, so a login's PipeWire never sees it.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
AB_DIR=${AB_DIR:-/root/ab}
RUN=$AB_DIR/run
PWJACK=$(ls -d /usr/lib/*/pipewire-0.3/jack 2>/dev/null | head -1)
mkdir -p "$RUN"

pw_env() {
	echo "XDG_RUNTIME_DIR=$RUN/xdg-runtime"
	echo "PIPEWIRE_RUNTIME_DIR=$RUN/xdg-runtime"
	echo "XDG_CONFIG_HOME=$AB_DIR/xdg-config"
	echo "LD_LIBRARY_PATH=$PWJACK"
}

wait_port() { # the server answers a JACK client
	local i
	for i in $(seq 1 100); do
		jack_lsp >/dev/null 2>&1 && return 0
		sleep 0.1
	done
	return 1
}

pw_config() { # $1 rate $2 frames $3 card
	local c=$AB_DIR/xdg-config
	mkdir -p "$c/pipewire" "$c/wireplumber/wireplumber.conf.d"
	# the shipped pipewire.conf, RT priority set to jackd's -P 70 so both stacks run at the same priority
	sed -e 's/rt\.prio *= *[0-9]*/rt.prio = 70/' /usr/share/pipewire/pipewire.conf > "$c/pipewire/pipewire.conf"
	mkdir -p "$c/pipewire/pipewire.conf.d"
	cat > "$c/pipewire/pipewire.conf.d/10-ab.conf" <<-EOF
	context.properties = {
	    default.clock.rate = $1
	    default.clock.allowed-rates = [ 48000 96000 192000 ]
	    default.clock.quantum = $2
	    default.clock.min-quantum = $2
	    default.clock.max-quantum = $2
	    default.clock.force-quantum = $2
	    default.clock.force-rate = $1
	}
	EOF
	# JACK clients see the default device as system:capture_N / system:playback_N, the names zynautoconnect wires
	mkdir -p "$c/pipewire/jack.conf.d"
	printf 'jack.properties = {\n    jack.default-as-system = true\n}\n' > "$c/pipewire/jack.conf.d/10-ab.conf"
	# only the device under test; pro-audio profile (all channels, no mixing), period as jackd's -p, no suspend
	cat > "$c/wireplumber/wireplumber.conf.d/10-ab.conf" <<-EOF
	monitor.alsa.rules = [
	  { matches = [ { device.name = "~alsa_card.*" } ] actions = { update-props = { device.disabled = true } } }
	  { matches = [ { api.alsa.card = "$(readlink -f "/proc/asound/$3" | sed 's/.*card//')" } ]
	    actions = { update-props = { device.disabled = false, device.profile = "pro-audio" } } }
	  { matches = [ { node.name = "~alsa_.*" } ]
	    actions = { update-props = { api.alsa.period-size = $2, api.alsa.period-num = 3,
	                                 session.suspend-timeout-seconds = 0, node.pause-on-idle = false } } }
	]
	monitor.bluez.enabled = false
	wireplumber.profiles = { main = { monitor.libcamera = disabled, monitor.v4l2 = disabled } }
	EOF
}

case "${1:-}" in
up)
	stack=$2 rate=$3 frames=$4 card=$5
	"$0" down
	if [ "$stack" = A ]; then
		# jack2.service's options, device/rate/period of the cell
		setsid jackd -P 70 -s -S -d alsa -d "hw:$card" -r "$rate" -p "$frames" -n 3 -X raw \
			> "$RUN/server.log" 2>&1 < /dev/null &
		echo $! > "$RUN/server.pids"
		wait_port || { echo "FAIL jackd did not answer" >&2; tail -5 "$RUN/server.log" >&2; exit 1; }
	else
		pw_config "$rate" "$frames" "$card"
		mkdir -p "$RUN/xdg-runtime"
		chmod 700 "$RUN/xdg-runtime"
		export $(pw_env)
		unset LD_LIBRARY_PATH
		setsid pipewire > "$RUN/server.log" 2>&1 < /dev/null &
		p1=$!
		for i in $(seq 1 50); do [ -S "$RUN/xdg-runtime/pipewire-0" ] && break; sleep 0.1; done
		setsid wireplumber > "$RUN/wireplumber.log" 2>&1 < /dev/null &
		echo "$p1 $!" > "$RUN/server.pids"
		export LD_LIBRARY_PATH=$PWJACK
		# the device node is up when a physical playback port shows
		for i in $(seq 1 100); do
			jack_lsp -p 2>/dev/null | grep -q physical && break
			sleep 0.1
		done
		jack_lsp -p 2>/dev/null | grep -q physical || { echo "FAIL no physical port under PipeWire" >&2; exit 1; }
	fi
	;;
down)
	# a run's engines that outlived it (zynthian is stopped while the experiment holds the Pi: none are its own)
	pkill -x mod-host; pkill -x setBfree
	if [ -s "$RUN/server.pids" ]; then
		for p in $(cat "$RUN/server.pids"); do kill "$p" 2>/dev/null; done
		for i in $(seq 1 50); do
			alive=0
			for p in $(cat "$RUN/server.pids"); do kill -0 "$p" 2>/dev/null && alive=1; done
			[ $alive = 0 ] && break
			sleep 0.1
		done
		for p in $(cat "$RUN/server.pids"); do kill -9 "$p" 2>/dev/null; done
		rm -f "$RUN/server.pids"
	fi
	rm -rf "$RUN/xdg-runtime"
	;;
env)
	[ "${2:-}" = B ] && pw_env
	;;
*)
	echo "usage: $0 up A|B RATE FRAMES CARD | down | env B" >&2
	exit 2
	;;
esac
