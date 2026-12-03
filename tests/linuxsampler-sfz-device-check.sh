#!/bin/bash
#******************************************************************************
# LinuxSampler plays Zynthian's SFZ instruments, in its native form and as the
# LV2 plugin (zynthian-sys#93).
#
# LinuxSampler 2.1.1, the version KXStudio packages (linuxsampler
# 5:2.1.1-1kxstudio2, linuxsampler-lv2 5:2.1.1-1kxstudio5), dies while it
# loads an SFZ whose regions have loccN/hiccN conditions on two controllers:
# SIGSEGV in sfz::LookupTable::LookupTable. Zynthian's Accurate Salamander
# Grand is one (locc22 and on_locc64 on its pedal-noise regions). LinuxSampler
# fixed it in svn r3593, released in 2.2.0; KXStudio's 2.1.1 does not have it.
# The OpenMixer channel's 5:2.1.1-1kxstudio2+omx1 and 5:2.1.1-1kxstudio5+omx1
# do (Open-Mixer/.github#401), and scripts/recipes/install_openmixer.sh puts
# them in KXStudio's place. Until they are on the device, this check is red on
# the piano.
#
# For each form, on a private dummy JACK server (48 kHz / 256): the LSCP load
# must answer OK, and C4 is played at velocity 20, 64 and 127. Each peak must
# be over -60 dBFS and higher than the one before, with silence (under
# -90 dBFS) before and after. A WAV SFZ (Organs/DrawbarOrgan, an organ with no
# velocity) must peak over -30 dBFS. The probe's arithmetic is checked first:
# a full-scale sine is 0.0 dBFS peak and -3.0 RMS, and silence reads -999.
#
# Needs a Zynthian (or Zynthian's data), linuxsampler, jackd, and for the LV2
# form jalv and linuxsampler.lv2 on LV2_PATH; without the plugin that form is
# skipped, saying so. Port 8888 must be free: the plugin's LSCP server always
# takes it. Nothing is installed or left running.
#
# Port 8888 (measured on the Pi 5, 2026-12-03, KXStudio's linuxsampler-lv2;
# the code is the same in 2.2.0): every linuxsampler.lv2 instance in one
# process shares one sampler and one LSCP server, on 127.0.0.1:8888, a
# constant. A second PROCESS that loads the plugin while another holds 8888
# blocks in instantiate: LSCPServer retries the bind, and the host gets no
# JACK ports. One second jalv waited this way for 10 minutes, then came up
# within a second of the first exiting. The bind has no SO_REUSEADDR, so a
# socket the last instance left in TIME_WAIT blocks the next one the same way.
# The source says the retry gives up after LSCP_SERVER_BIND_TIMEOUT (180 s)
# with exit(), which would end the whole host process. The measured process
# had not given up after 10 minutes. Either way, only one host process per
# device can carry linuxsampler.lv2. The native engine is not involved: it
# takes --lscp-port 6688.
#
#   tests/linuxsampler-sfz-device-check.sh
#   LS_BIN=<linuxsampler> LS_LIB=<dir of liblinuxsampler.so.5> LV2_PATH=<dirs> tests/linuxsampler-sfz-device-check.sh
#******************************************************************************

SFZ_DIR=${SFZ_DIR:-/zynthian/zynthian-data/soundfonts/sfz}
PIANO="$SFZ_DIR/Pianos/Zynthian Salamander Grand/AccurateSalamanderGrand-Z.sfz"
ORGAN="$SFZ_DIR/Organs/DrawbarOrgan/8880-00-000.sfz"
LS_BIN=${LS_BIN:-linuxsampler}
LS_LIB=${LS_LIB:-}
LV2_PATH=${LV2_PATH:-/usr/lib/lv2:/usr/local/lib/lv2:/zynthian/zynthian-plugins/lv2}
PYTHON=${PYTHON:-$( [ -x /zynthian/venv/bin/python3 ] && echo /zynthian/venv/bin/python3 || echo python3)}
SERVER=lssfz$$
PORT=8893

fails=0
ok() { echo "ok   $*"; }
bad() { fails=$((fails + 1)); echo "FAIL $*"; }

T=$(mktemp -d)
pids=()
cleanup() {
	exec 9>&- 2>/dev/null
	for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$T"
}
trap cleanup EXIT

for f in "$PIANO" "$ORGAN"; do
	[ -f "$f" ] || { echo "SKIP: no $f (Zynthian's SFZ data)"; exit 0; }
done
command -v jackd >/dev/null || { echo "FAIL: no jackd"; exit 1; }

# probe.py lscp <port> <line>...  |  probe.py play <client> <note> <vel>...
cat >"$T/probe.py" <<'PY'
import math, socket, sys, threading, time
def db(x):
    return 20 * math.log10(x) if x > 1e-50 else -999.0
if sys.argv[1] == "lscp":
    port = int(sys.argv[2])
    for _ in range(200):
        try:
            s = socket.create_connection(("127.0.0.1", port), timeout=120)
            break
        except OSError:
            time.sleep(0.2)
    else:
        print("no LSCP server on", port); sys.exit(2)
    f = s.makefile("rb")
    for line in sys.argv[3:]:
        try:
            s.sendall((line + "\r\n").encode())
            ans = f.readline().decode(errors="replace").strip()
        except OSError as e:
            ans = ""
        if not ans:
            print(f"{line} -> connection lost"); sys.exit(3)
        print(f"{line} -> {ans}")
        if ans.startswith("ERR"):
            sys.exit(4)
    sys.exit(0)
import numpy as np, jack
t = np.sin(2 * np.pi * 440 * np.arange(48000) / 48000)
assert abs(db(np.max(np.abs(t)))) < 0.01 and abs(db(np.sqrt(np.mean(t ** 2))) + 3.01) < 0.05 and db(0.0) == -999.0
name, note, vels = sys.argv[2], int(sys.argv[3]), [int(v) for v in sys.argv[4:]]
c = jack.Client("lssfzprobe", no_start_server=True)
ins = [c.inports.register(f"in{i}") for i in (1, 2)]
mo = c.midi_outports.register("midi")
lock, buf, pending = threading.Lock(), [], []
@c.set_process_callback
def process(frames):
    mo.clear_buffer()
    with lock:
        while pending:
            mo.write_midi_event(0, pending.pop(0))
        buf.append(np.stack([np.array(p.get_array(), copy=True) for p in ins]))
def peak(sec):
    with lock: buf.clear()
    time.sleep(sec)
    with lock: a = np.concatenate(buf, axis=1) if buf else np.zeros((2, 1))
    return db(float(np.max(np.abs(a))))
with c:
    outs = [p.name for p in c.get_ports(f"{name}:", is_audio=True, is_output=True)][:2]
    mins = [p.name for p in c.get_ports(f"{name}:", is_midi=True, is_input=True)][:1]
    if not outs or not mins:
        print("no ports of", name); sys.exit(2)
    for o, i in zip(outs * 2, ins): c.connect(o, i)
    c.connect(mo, mins[0])
    print("before %.1f" % peak(1.0))
    for v in vels:
        with lock: pending.append(bytes([0x90, note, v]))
        p = peak(1.5)
        with lock: pending.append(bytes([0x80, note, 0]))
        time.sleep(1.0)
        print("vel%d %.1f" % (v, p))
    print("after %.1f" % peak(1.0))
PY

export JACK_DEFAULT_SERVER=$SERVER JACK_NO_START_SERVER=1 JACK_NO_AUDIO_RESERVATION=1
jackd -n "$SERVER" -d dummy -r 48000 -p 256 >"$T/jackd.log" 2>&1 &
pids+=($!)
sleep 1.5

# judge <form> <what> <probe output>: velocity follows for the piano, the organ is loud, silence around
judge() {
	local form=$1 what=$2 out=$3
	echo "$out" | sed "s/^/     $form $what: /"
	"$PYTHON" - "$what" <<-PY "$out" && ok "$form plays the $what" || bad "$form: the $what"
	import sys
	r = dict(l.split() for l in sys.argv[2].splitlines() if l[:3] in ("bef", "vel", "aft"))
	r = {k: float(v) for k, v in r.items()}
	quiet = r.get("before", 0) < -90 and r.get("after", 0) < -90
	if sys.argv[1] == "piano":
	    v = [r.get(k, -999) for k in ("vel20", "vel64", "vel127")]
	    sys.exit(0 if quiet and v[0] > -60 and v[0] < v[1] < v[2] else 1)
	sys.exit(0 if quiet and r.get("vel100", -999) > -30 else 1)
	PY
}

# native: linuxsampler with its own JACK devices, as Zynthian's LS engine starts it
native() { # <what> <sfz> <vel>...
	local what=$1 sfz=$2; shift 2
	LD_LIBRARY_PATH=$LS_LIB "$LS_BIN" --lscp-port $PORT >"$T/ls-$what.log" 2>&1 &
	local lp=$!
	if "$PYTHON" "$T/probe.py" lscp $PORT "CREATE AUDIO_OUTPUT_DEVICE JACK ACTIVE='true' CHANNELS='2' NAME='LSSFZ'" \
		"CREATE MIDI_INPUT_DEVICE JACK ACTIVE='true' NAME='LSSFZ' PORTS='1'" "ADD CHANNEL" "LOAD ENGINE SFZ 0" \
		"SET CHANNEL AUDIO_OUTPUT_DEVICE 0 0" "SET CHANNEL MIDI_INPUT_DEVICE 0 0" "LOAD INSTRUMENT '$sfz' 0 0" \
		>"$T/lscp.out" 2>&1; then
		ok "native loads the $what"
		judge native "$what" "$("$PYTHON" "$T/probe.py" play LSSFZ 60 "$@" 2>&1)"
	else
		bad "native: loading the $what: $(tail -1 "$T/lscp.out")"
	fi
	kill $lp 2>/dev/null; wait $lp 2>/dev/null
}

# the LV2 plugin in jalv; the instrument goes through the plugin's own LSCP server, on 8888
lv2() { # <what> <sfz> <vel>...
	local what=$1 sfz=$2; shift 2
	rm -f "$T/jalv.in"; mkfifo "$T/jalv.in"
	LD_LIBRARY_PATH=$LS_LIB LV2_PATH=$LV2_PATH jalv -n LSSFZLV2 http://linuxsampler.org/plugins/linuxsampler \
		<"$T/jalv.in" >"$T/jalv-$what.log" 2>&1 &
	local jp=$!
	exec 9>"$T/jalv.in"
	if "$PYTHON" "$T/probe.py" lscp 8888 "LOAD ENGINE SFZ 0" "LOAD INSTRUMENT '$sfz' 0 0" >"$T/lscp.out" 2>&1; then
		ok "LV2 loads the $what"
		judge LV2 "$what" "$("$PYTHON" "$T/probe.py" play LSSFZLV2 60 "$@" 2>&1)"
	else
		bad "LV2: loading the $what: $(tail -1 "$T/lscp.out")"
	fi
	exec 9>&-
	kill $jp 2>/dev/null; wait $jp 2>/dev/null
	# the plugin's LSCP socket lingers; the next instance cannot bind 8888 until it is gone
	for _ in $(seq 90); do ss -tan | grep -q ":8888 " || break; sleep 1; done
}

native piano "$PIANO" 20 64 127
native organ "$ORGAN" 100
if LV2_PATH=$LV2_PATH lv2ls 2>/dev/null | grep -qx "http://linuxsampler.org/plugins/linuxsampler" && command -v jalv >/dev/null; then
	if ss -ltn | grep -q ":8888 "; then
		bad "LV2: port 8888 is taken, the plugin cannot start its LSCP server"
	else
		lv2 piano "$PIANO" 20 64 127
		lv2 organ "$ORGAN" 100
	fi
else
	echo "SKIP the LV2 form: no linuxsampler.lv2 on $LV2_PATH, or no jalv"
fi

[ "$fails" = 0 ] && echo "linuxsampler-sfz-device-check: all passed" || echo "linuxsampler-sfz-device-check: $fails failed"
[ "$fails" = 0 ]
