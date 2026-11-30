#!/bin/bash
# ******************************************************************************
# The feature checks of the A/B: what Zynthian uses of JACK, and what PipeWire adds, each a tested PASS/FAIL line
# with how it was measured. Run on the Pi as root after ab-pi.sh prepare (zynthian and jack2 stopped, lock held).
#
#   ab-features.sh [TEST...]     default: all; one line per check on stdout, details in $AB_DIR/features/
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
export AB_DIR=${AB_DIR:-/root/ab}
D=$AB_DIR/features
mkdir -p "$D"
STACK=$HERE/ab-stack.sh
PROBE="python3 $HERE/ab-probe.py"
MBOX_USB=$(basename "$(dirname "$(readlink -f /sys/class/sound/card*/device 2>/dev/null | grep -m1 -- "$(readlink -f /proc/asound/M2/../ 2>/dev/null | xargs basename 2>/dev/null)" )")" 2>/dev/null)

say() { echo "$*"; }
upA() { unset LD_LIBRARY_PATH XDG_RUNTIME_DIR PIPEWIRE_RUNTIME_DIR XDG_CONFIG_HOME; $STACK up A "$@"; }
upB() { unset LD_LIBRARY_PATH XDG_RUNTIME_DIR PIPEWIRE_RUNTIME_DIR XDG_CONFIG_HOME; $STACK up B "$@" && export $($STACK env B); }
down() { $STACK down; unset LD_LIBRARY_PATH XDG_RUNTIME_DIR PIPEWIRE_RUNTIME_DIR XDG_CONFIG_HOME; }
phys_play() { jack_lsp -p 2>/dev/null | awk '/^[^ \t]/{p=$0} /properties: input,physical/{print p}' | head -${1:-1}; }
mbox_usb() { readlink -f /sys/class/sound/controlC4/device 2>/dev/null | sed -n 's|.*/\([0-9]-[0-9.]*\):[0-9.]*$|\1|p'; }

t_freewheel() {
	for s in A B; do
		up$s 48000 256 Dummy
		say "freewheel $s: $($PROBE freewheel 2>&1 | tr '\n' ' ')"
		down
	done
}

t_transport() {
	for s in A B; do
		up$s 48000 256 Dummy
		say "transport+timebase $s: $($PROBE transport 2>&1 | tr '\n' ' ')"
		down
	done
}

t_ump() {
	for s in A B; do
		up$s 48000 256 Dummy
		say "jack MIDI2 port flag $s: $($PROBE ump 2>&1 | tr '\n' ' ')"
		down
	done
	say "kernel UMP: $(uname -r), snd-ump $(modinfo -F filename snd-ump >/dev/null 2>&1 && echo present || echo absent), loaded: $(lsmod | grep -c '^snd_ump')"
	upB 48000 256 M2
	pw-dump > "$D/ump-pw-dump.json" 2>/dev/null
	say "PipeWire MIDI format on the wire: $(grep -o '"format.dsp": "[^"]*midi[^"]*"\|"format.dsp": "[^"]*UMP[^"]*"' "$D/ump-pw-dump.json" | sort | uniq -c | tr '\n' ' ')"
	down
}

t_internal() {
	for s in A B; do
		up$s 48000 256 Dummy
		say "jack_load (internal client) $s: $(timeout 10 jack_load ab-inprocess inprocess 2>&1 | tail -1) -> $(jack_lsp 2>/dev/null | grep -c '^ab-inprocess') ports"
		timeout 5 jack_unload ab-inprocess >/dev/null 2>&1
		down
	done
}

t_names() {
	for s in A B; do
		up$s 48000 256 M2
		jack_lsp -A > "$D/names-$s.txt" 2>&1
		say "port names $s: physical playback '$(phys_play)'; system:playback_1 resolves: $(jack_connect ab-none system:playback_1 2>&1 | grep -qi 'cannot find\|not exist\|ERROR' && echo no || echo maybe); aliases: $(grep -c '^ ' "$D/names-$s.txt")"
		python3 - <<-'PY'
		import jack
		c = jack.Client("ab-names", no_start_server=True)
		try:
		    p = c.get_port_by_name("system:playback_1")
		    print(f"  get_port_by_name('system:playback_1') -> {p.name}")
		except Exception as e:
		    print(f"  get_port_by_name('system:playback_1') -> {type(e).__name__}")
		print("  midi physical:", [p.name for p in c.get_ports(is_midi=True, is_physical=True)][:4])
		PY
		down
	done
}

t_netump() {
	upB 48000 256 Dummy
	jacknetumpd > "$D/netump.log" 2>&1 &
	p=$!
	sleep 3
	say "jacknetumpd under B: $(kill -0 $p 2>/dev/null && echo running || echo exited), ports: $(jack_lsp 2>/dev/null | grep -i netump | tr '\n' ' ') types: $(jack_lsp -t 2>/dev/null | grep -A1 -i netump | grep -v netump | sort -u | tr '\n' ' ')"
	kill $p 2>/dev/null
	down
}

t_engines() { # every engine binary Zynthian starts, standalone under B: registers, and sounds on a MIDI note when it is an instrument
	upB 48000 256 Dummy
	for e in "setBfree midi.driver=jack" "fluidsynth -a jack -m jack -s -i /usr/share/sounds/sf2/FluidR3_GM.sf2" \
		"zynaddsubfx -O jack -I jack -U" "sooperlooper -q -U 9951 -p 9951" "mod-host -n -p 5790 -f 5791" \
		"jalv -i urn:hexchain:none" "/zynthian/zynthian-sw/pianoteq/Pianoteq --headless --multicore max" "a2jmidid -e"; do
		bin=${e%% *}
		command -v "$bin" >/dev/null 2>&1 || [ -x "$bin" ] || { say "engine $bin under B: not installed"; continue; }
		setsid $e > "$D/engine-$(basename "$bin").log" 2>&1 < /dev/null &
		p=$!
		sleep 6
		n=$(jack_lsp 2>/dev/null | grep -vcE '^(Dummy|Built-in|Midi|ab-)' )
		say "engine $(basename "$bin") under B: $(kill -0 $p 2>/dev/null && echo running || echo "exited ($(tail -1 "$D/engine-$(basename "$bin").log"))"), JACK ports now $n: $(jack_lsp 2>/dev/null | grep -vE '^(Built-in|Midi-Bridge|Dummy)' | cut -d: -f1 | sort -u | tr '\n' ' ')"
		kill $p 2>/dev/null; sleep 1; kill -9 $p 2>/dev/null
		pkill -x mod-host; pkill -x setBfree
	done
	down
}

t_zynthian() { # Zynthian itself on B: the unit with pipewire-jack's libjack, jack2 stopped; boot to its mixer on the device
	for s in A B; do
		for i in 1 2 3; do
			if [ $s = A ]; then
				systemctl start jack2
			else
				upB 48000 256 M2
				mkdir -p /run/systemd/system/zynthian.service.d
				printf '[Service]\nEnvironment=LD_LIBRARY_PATH=%s\nEnvironment=XDG_RUNTIME_DIR=%s\nEnvironment=PIPEWIRE_RUNTIME_DIR=%s\n' \
					"$LD_LIBRARY_PATH" "$XDG_RUNTIME_DIR" "$PIPEWIRE_RUNTIME_DIR" > /run/systemd/system/zynthian.service.d/ab.conf
				systemctl daemon-reload
			fi
			t0=$(date +%s%N)
			systemctl start zynthian
			ok=no
			for k in $(seq 1 240); do
				jack_lsp -c 2>/dev/null | grep -A3 '^zynmixer_bus:output_a' | grep -qiE 'playback' && { ok=yes; break; }
				sleep 0.5
			done
			t1=$(date +%s%N)
			sleep 10
			jack_lsp -c > "$D/zynthian-$s-$i.connections" 2>&1
			journalctl -u zynthian --since "@$((t0 / 1000000000))" --no-pager > "$D/zynthian-$s-$i.journal" 2>&1
			say "zynthian $s run $i: mixer on the device $ok in $(( (t1 - t0) / 1000000 )) ms; active $(systemctl is-active zynthian); clients: $(jack_lsp 2>/dev/null | cut -d: -f1 | sort -u | tr '\n' ' '); connections: $(grep -c '^ ' "$D/zynthian-$s-$i.connections"); journal errors: $(grep -ciE 'error|exception|traceback' "$D/zynthian-$s-$i.journal")"
			systemctl stop zynthian
			if [ $s = A ]; then systemctl stop jack2; else
				rm -f /run/systemd/system/zynthian.service.d/ab.conf
				systemctl daemon-reload
				down
			fi
		done
	done
}

t_rate_live() { # quantum and rate changed while a client runs
	upB 48000 256 Dummy
	$PROBE watch --secs 14 > "$D/live-B.txt" 2>&1 &
	sleep 3
	pw-metadata -n settings 0 clock.force-quantum 128 >/dev/null
	sleep 3
	pw-metadata -n settings 0 clock.force-rate 96000 >/dev/null
	sleep 3
	pw-metadata -n settings 0 clock.force-rate 48000 >/dev/null
	pw-metadata -n settings 0 clock.force-quantum 256 >/dev/null
	wait
	say "live quantum/rate B: $(tr '\n' ' ' < "$D/live-B.txt")"
	down
	upA 48000 256 Dummy
	$PROBE watch --secs 8 > "$D/live-A.txt" 2>&1 &
	sleep 3
	jack_bufsize 128 >/dev/null 2>&1
	wait
	say "live buffer size A (jack_bufsize; jack2 has no live rate change): $(tr '\n' ' ' < "$D/live-A.txt")"
	down
}

t_hotplug() { # the Mbox 2 deauthorised and authorised again on the USB bus, server and a client running
	local u
	u=$(mbox_usb)
	[ -n "$u" ] || { say "hot-plug: Mbox 2 not found on USB"; return; }
	for s in A B; do
		up$s 48000 256 M2
		$PROBE watch --secs 20 > "$D/hotplug-$s.txt" 2>&1 &
		w=$!
		sleep 3
		echo 0 > "/sys/bus/usb/devices/$u/authorized"
		sleep 4
		echo 1 > "/sys/bus/usb/devices/$u/authorized"
		t0=$(date +%s%N)
		back=never
		for k in $(seq 1 100); do
			if jack_lsp 2>/dev/null | grep -qiE 'mbox|M2|system:playback'; then back=$(( ($(date +%s%N) - t0) / 1000000 ))ms; break; fi
			sleep 0.1
		done
		wait $w
		srv=$(for p in $(cat "$AB_DIR/run/server.pids" 2>/dev/null); do kill -0 "$p" 2>/dev/null && echo alive || echo dead; done | tr '\n' ' ')
		say "hot-plug $s: server $srv; client: $(tr '\n' ' ' < "$D/hotplug-$s.txt"); device ports back after replug: $back"
		down
		sleep 2
	done
}

t_second_device() { # B: Mbox 2 drives at 48 kHz, the snd-dummy card at 96 kHz joins as a follower (resampled)
	upB 48000 256 M2
	mkdir -p "$AB_DIR/xdg-config/wireplumber/wireplumber.conf.d"
	cat > "$AB_DIR/xdg-config/wireplumber/wireplumber.conf.d/20-second.conf" <<-'EOF'
	monitor.alsa.rules = [
	  { matches = [ { api.alsa.card.name = "Dummy" } ]
	    actions = { update-props = { device.disabled = false, device.profile = "pro-audio" } } }
	  { matches = [ { node.name = "~alsa_output.*Dummy.*" } ] actions = { update-props = { audio.rate = 96000 } } }
	]
	EOF
	pkill -x wireplumber; sleep 1
	setsid wireplumber > "$AB_DIR/run/wireplumber2.log" 2>&1 < /dev/null &
	sleep 4
	mbox=$(jack_lsp 2>/dev/null | grep -iE 'playback' | grep -vi dummy | head -1)
	dum=$(jack_lsp 2>/dev/null | grep -i 'dummy' | grep -i playback | head -1)
	python3 "$HERE/ab-probe.py" level --tone-to "$mbox" "$dum" --from "$mbox" --secs 1 >/dev/null 2>&1 &
	sleep 2
	pw-top -b -n 30 > "$D/second-device.pwtop" 2>&1
	wait
	say "second device B: graph driver '$mbox', follower '$dum'; pw-top (QUANT RATE ERR NAME): $(grep -iE 'alsa_output' "$D/second-device.pwtop" | awk '{print $2, $3, $8, $NF}' | sort -u | tr '\n' ';')"
	say "second device A: jack2 needs alsa_out/zita-a2j per extra card: $(command -v alsa_out zita-j2a | tr '\n' ' ')"
	rm -f "$AB_DIR/xdg-config/wireplumber/wireplumber.conf.d/20-second.conf"
	pkill -x wireplumber
	down
}

t_alsa_app() { # B: an ordinary ALSA app (aplay through the pipewire ALSA plugin) heard inside the JACK graph
	upB 48000 256 Dummy
	python3 -c "
import wave, numpy as np
r=48000; t=np.arange(r*20)/r; x=(0.1*np.sin(2*np.pi*1000*t)*32767).astype('<i2')
w=wave.open('$D/tone.wav','wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(r); w.writeframes(x.tobytes()); w.close()"
	aplay -D pipewire "$D/tone.wav" > "$D/aplay.log" 2>&1 &
	a=$!
	sleep 2
	port=$(jack_lsp 2>/dev/null | grep -iE 'aplay|ALSA' | grep -iE 'output|out' | head -1)
	lvl=$(python3 "$HERE/ab-probe.py" level --from "$port" --secs 1 2>&1 | tail -1)
	kill $a 2>/dev/null
	sleep 1
	silent=$(python3 "$HERE/ab-probe.py" level --from "$(jack_lsp 2>/dev/null | grep -i 'capture' | head -1)" --secs 1 2>&1 | tail -1)
	say "ALSA app into the graph B: aplay -D pipewire, port '$port', 1 kHz read $lvl dBFS (sent -20.0); a silent port reads $silent"
	down
}

t_filter_chain() { # B: a filter-chain biquad low-pass at 200 Hz in the JACK graph, the 1 kHz tone measured through and around it
	upB 48000 256 Dummy
	pw-cli -m load-module libpipewire-module-filter-chain '{
	  node.description = "ab-eq"
	  filter.graph = { nodes = [ { type = builtin name = lp label = bq_lowpass control = { "Freq" = 200.0 "Q" = 0.707 } } ] }
	  capture.props = { node.name = "ab_eq_in" media.class = Audio/Sink audio.channels = 1 audio.position = [ MONO ] }
	  playback.props = { node.name = "ab_eq_out" node.passive = true audio.channels = 1 audio.position = [ MONO ] }
	}' > "$D/filter-chain.log" 2>&1 &
	f=$!
	sleep 3
	fin=$(jack_lsp 2>/dev/null | grep -i 'ab-eq\|ab_eq' | grep -iE 'playback|input' | head -1)
	fout=$(jack_lsp 2>/dev/null | grep -i 'ab-eq\|ab_eq' | grep -iE 'output|capture|monitor' | grep -v "$fin" | head -1)
	through=$(python3 "$HERE/ab-probe.py" level --tone-to "$fin" --from "$fout" --secs 1 2>&1 | tail -1)
	kill $f 2>/dev/null
	say "filter-chain B: bq_lowpass 200 Hz node in '$fin' out '$fout'; 1 kHz through it $through dBFS (sent -20.0; a 2nd-order low-pass at 5x fc is about -28 dB)"
	down
}

t_netmodules() { # B: the network audio modules trixie ships, each loaded and unloaded
	upB 48000 256 Dummy
	for m in rtp-sink rtp-source roc-sink roc-source avb netjack2-driver netjack2-manager vban-send raop-discover zeroconf-discover; do
		timeout 5 pw-cli -m load-module "libpipewire-module-$m" > "$D/mod-$m.log" 2>&1 &
		p=$!
		sleep 2
		if kill -0 $p 2>/dev/null; then r=PASS-loaded; kill $p; else r="FAIL $(tail -1 "$D/mod-$m.log")"; fi
		say "module $m B: $r"
	done
	down
}

t_bluetooth() {
	say "bluetooth: adapter $(ls /sys/class/bluetooth 2>/dev/null | tr '\n' ' '); bluetoothd $(systemctl is-active bluetooth 2>/dev/null); paired: $(bluetoothctl devices Paired 2>/dev/null | wc -l); libspa bluez5: $(ls /usr/lib/*/spa-0.2/bluez5/*.so 2>/dev/null | wc -l) plugins"
}

TESTS=${*:-"names freewheel transport internal ump netump engines rate_live hotplug second_device alsa_app filter_chain netmodules bluetooth zynthian"}
for t in $TESTS; do
	"t_$t" 2>&1 | tee -a "$D/results.txt"
done
