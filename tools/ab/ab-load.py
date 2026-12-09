#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ******************************************************************************
# One A/B run's load and measurement, against whatever JACK server the environment reaches (jackd, or PipeWire through
# pipewire-jack's libjack): the chain's engines are started, a 1 kHz tone at -20 dBFS is fed in (rack) or a held
# chord is played (instrument), the output is wired to the physical playback ports, then after the warm-up the run is
# measured for its duration and one CSV row is printed:
#
#   dsp_mean,dsp_p99,dsp_max   the server's DSP load (jack_cpu_load), sampled at 20 Hz
#   xruns                      xrun callbacks the client received
#   lat_frames                 reported round trip: physical capture + playback latency (max of each range)
#   out_dbfs                   the level the chain delivered (a run whose chain was silent is visible)
#   cpu_server,cpu_engines     CPU % of one core: server (jackd | pipewire + wireplumber), and the engines
#   pss_server_kb,pss_engines_kb
#   start_ms                   AB_T0 (the server's launch, epoch ns) to the first process cycle with sound
#   temp_c,freq_mhz            SoC temperature and cpu0 frequency, mean over the run
#
#   ab-load.py --chain idle|rack|instr --dur S --warm S --server-pids "P..." [--snapshot ZSS]
#
# The rack is the guitar rack (examples/guitar-rack: each plugin of the snapshot's chain on mod-host, controllers
# as the snapshot has them); the instrument is setBfree with a held six-note chord.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************

import argparse
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RACK = os.path.join(HERE, "..", "..", "examples", "guitar-rack")
TONE_HZ = 1000.0
TONE = 0.1
CHORD = [48, 55, 60, 64, 67, 72]
TICK = os.sysconf("SC_CLK_TCK")


def rack_module():
    spec = importlib.util.spec_from_file_location("rack_proof", os.path.join(RACK, "rack-proof.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def ticks(pids):
    t = 0
    for p in pids:
        try:
            f = open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()
            t += int(f[11]) + int(f[12])  # utime + stime
        except OSError:
            pass
    return t


def children(pids):
    """the pids and all their descendants"""
    out, todo = set(), list(pids)
    while todo:
        p = todo.pop()
        if p in out:
            continue
        out.add(p)
        try:
            for t in os.listdir(f"/proc/{p}/task"):
                todo += [int(c) for c in open(f"/proc/{p}/task/{t}/children").read().split()]
        except OSError:
            pass
    return out


def pss(pids):
    kb = 0
    for p in pids:
        try:
            for line in open(f"/proc/{p}/smaps_rollup"):
                if line.startswith("Pss:"):
                    kb += int(line.split()[1])
        except OSError:
            pass
    return kb


def soc():
    t = int(open("/sys/class/thermal/thermal_zone0/temp").read()) / 1000
    f = int(open("/sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq").read()) / 1000
    return t, f


def pct(values, q):
    v = sorted(values)
    return v[min(len(v) - 1, int(round(q * (len(v) - 1))))] if v else float("nan")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--chain", choices=["idle", "rack", "instr"], required=True)
    ap.add_argument("--dur", type=float, default=60)
    ap.add_argument("--warm", type=float, default=10)
    ap.add_argument("--server-pids", default="")
    ap.add_argument("--snapshot", default=os.path.join(RACK, "001-Hex Chain guitar rack.zss"))
    ap.add_argument("--port", type=int, default=5690)
    ap.add_argument("--header", action="store_true")
    args = ap.parse_args()
    cols = ["dsp_mean", "dsp_p99", "dsp_max", "xruns", "lat_frames", "out_dbfs", "cpu_server", "cpu_engines",
            "pss_server_kb", "pss_engines_kb", "start_ms", "temp_c", "freq_mhz"]
    if args.header:
        print(",".join(cols))
        return 0

    import jack
    import numpy as np

    t0 = int(os.environ.get("AB_T0", time.time_ns()))
    server = [int(p) for p in args.server_pids.split()]
    engines = []
    work = tempfile.mkdtemp(prefix="ab-", dir=os.path.expanduser("~"))
    client = jack.Client("ab-load", no_start_server=True)
    rate = client.samplerate
    tone = client.outports.register("tone")
    midi = client.midi_outports.register("midi")
    ins = [client.inports.register("in_l"), client.inports.register("in_r")]
    st = {"phase": 0, "xruns": 0, "first": None, "acc": 0.0, "n": 0, "on": False, "sent": False}

    @client.set_process_callback
    def process(frames):
        t = (st["phase"] + np.arange(frames)) / rate
        tone.get_array()[:] = TONE * np.sin(2 * np.pi * TONE_HZ * t)
        st["phase"] += frames
        midi.clear_buffer()
        if not st["sent"] and st.get("go"):
            for n in CHORD:
                midi.write_midi_event(0, (0x90, n, 100))
            st["sent"] = True
        a0 = ins[0].get_array()
        e = float(np.dot(a0, a0))
        if st["first"] is None and st.get("go") and e > 1e-8:
            st["first"] = time.time_ns()
        if st["on"]:
            st["acc"] += e
            st["n"] += frames

    @client.set_xrun_callback
    def xrun(delay):
        st["xruns"] += 1

    try:
        if args.chain == "rack":
            rp = rack_module()
            uris = rp.uris_of(*rp.BUNDLES)
            chain = rp.chain_of(json.load(open(args.snapshot, encoding="utf-8")))
            # mod-host, the LV2 host Zynthian's MOD-UI engine runs (plugin-hostd speaks its protocol; on this Pi's
            # plugin-hostd the rack's plugins answer add but never instantiate, see the note)
            # its own session: mod-host's SIGTERM handler signals its whole process group (it took the caller's ssh
            # session down with it); stdin a pipe held open, as mod-host reads commands from stdin too
            engines.append(subprocess.Popen(["mod-host", "-n", "-p", str(args.port), "-f", str(args.port + 1)],
                                            start_new_session=True, stdin=subprocess.PIPE, stdout=open(os.path.join(work, "host.log"), "w"),
                                            stderr=subprocess.STDOUT))
            # ready when it says so: a probe connection to its command port leaves mod-host serving no one after
            deadline = time.monotonic() + 30
            while "ready" not in open(os.path.join(work, "host.log")).read():
                if time.monotonic() > deadline or engines[-1].poll() is not None:
                    raise RuntimeError("mod-host did not start: " + open(os.path.join(work, "host.log")).read()[-400:])
                time.sleep(0.1)
            fb = __import__("socket").create_connection(("127.0.0.1", args.port + 1), timeout=5)
            sock = __import__("socket").create_connection(("127.0.0.1", args.port), timeout=5)
            fb.settimeout(None)
            threading.Thread(target=lambda: [None for _ in iter(lambda: fb.recv(65536), b"")], daemon=True).start()

            def call(line, timeout=60):
                sock.settimeout(timeout)
                sock.sendall(line.encode() + b"\0")
                buf = b""
                while b"\0" not in buf:
                    try:
                        chunk = sock.recv(4096)
                    except TimeoutError:
                        raise TimeoutError(f"mod-host did not answer {line!r}")
                    if not chunk:
                        raise ConnectionResetError("mod-host closed the connection")
                    buf += chunk
                return buf.split(b"\0")[0].decode(errors="replace")

            insts = []
            for n, (_, name, ctrls) in enumerate(chain):
                inst = 1000 + n
                r = call(f"add {uris[name]} {inst}", timeout=120)
                if rp.status(r) is None or rp.status(r) < 0:
                    raise RuntimeError(f"add {name}: {r}")
                for sym, value in ctrls.items():
                    call(f"param_set {inst} {sym} {value}")
                insts.append(inst)
            deadline = time.monotonic() + 10
            while not client.get_ports(f"^effect_{insts[-1]}:", is_audio=True):
                if time.monotonic() > deadline:
                    raise RuntimeError("the rack's ports never registered")
                time.sleep(0.1)
        elif args.chain == "instr":
            engines.append(subprocess.Popen(["setBfree", "midi.driver=jack"],
                                            stdout=open(os.path.join(work, "setbfree.log"), "w"),
                                            stderr=subprocess.STDOUT, cwd=work))
            deadline = time.monotonic() + 30
            while not client.get_ports("^setBfree:", is_audio=True, is_output=True):
                if time.monotonic() > deadline or engines[-1].poll() is not None:
                    raise RuntimeError("setBfree did not register: " + open(os.path.join(work, "setbfree.log")).read()[-400:])
                time.sleep(0.1)
            time.sleep(1.0)

        client.activate()
        play = [p.name for p in client.get_ports(is_physical=True, is_audio=True, is_input=True)][:2]
        cap = [p.name for p in client.get_ports(is_physical=True, is_audio=True, is_output=True)][:1]
        if args.chain == "rack":
            def ports(inst, out):
                return [p.name for p in client.get_ports(f"^effect_{inst}:", is_audio=True, is_output=out,
                                                          is_input=not out)]

            def wire(srcs, dsts):
                pairs = [(srcs[0], x) for x in dsts] if len(srcs) == 1 else (
                    [(s, dsts[0]) for s in srcs] if len(dsts) == 1 else list(zip(srcs, dsts)))
                for s, t in pairs:
                    client.connect(s, t)

            prev = [tone.name]
            for inst in insts:
                wire(prev, ports(inst, False))
                prev = ports(inst, True)
            outs = prev
        elif args.chain == "instr":
            client.connect(midi, client.get_ports("^setBfree:", is_midi=True, is_input=True)[0])
            outs = [p.name for p in client.get_ports("^setBfree:", is_audio=True, is_output=True)]
        else:
            outs = [tone.name]
        for i, o in enumerate(outs[:2]):
            client.connect(o, ins[i])
            if play:
                try:
                    client.connect(o, play[i % len(play)])
                except jack.JackErrorCode:
                    pass  # setBfree connected itself
        st["go"] = True

        def latency(name, mode):  # jack_port_get_latency_range; JACK-Client 0.5.5 wraps none of it
            import ctypes

            class Range(ctypes.Structure):
                _fields_ = [("min", ctypes.c_uint32), ("max", ctypes.c_uint32)]

            lib = ctypes.CDLL("libjack.so.0")
            lib.jack_port_get_latency_range.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(Range)]
            r = Range()
            ptr = int(jack._ffi.cast("uintptr_t", client.get_port_by_name(name)._ptr))
            lib.jack_port_get_latency_range(ptr, mode, ctypes.byref(r))
            return r.max

        lat = (latency(play[0], 1) if play else 0) + (latency(cap[0], 0) if cap else 0)

        time.sleep(args.warm)
        eng = children([p.pid for p in engines]) if engines else set()
        srv = children(server)
        x0, s0, e0, w0 = st["xruns"], ticks(srv), ticks(eng), time.monotonic()
        loads, temps, freqs = [], [], []
        st["on"] = True
        end = w0 + args.dur
        nxt = w0
        while time.monotonic() < end:
            loads.append(client.cpu_load())
            if len(loads) % 20 == 1:
                t, f = soc()
                temps.append(t)
                freqs.append(f)
            nxt += 0.05
            time.sleep(max(0.0, nxt - time.monotonic()))
        st["on"] = False
        wall = time.monotonic() - w0
        cpu_s = 100.0 * (ticks(srv) - s0) / TICK / wall
        cpu_e = 100.0 * (ticks(eng) - e0) / TICK / wall
        rms = (st["acc"] / max(st["n"], 1)) ** 0.5
        row = [sum(loads) / len(loads), pct(loads, 0.99), max(loads), st["xruns"] - x0, lat,
               20 * np.log10(max(rms, 1e-12)), cpu_s, cpu_e, pss(srv), pss(eng),
               (st["first"] - t0) / 1e6 if st["first"] else float("nan"),
               sum(temps) / len(temps), sum(freqs) / len(freqs)]
        print(",".join(f"{v:.2f}" if isinstance(v, float) else str(v) for v in row))
        return 0
    finally:
        try:
            client.deactivate()
            client.close()
        except Exception:
            pass
        for p in engines:
            p.terminate()
            try:
                p.wait(10)
            except subprocess.TimeoutExpired:
                p.kill()
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
