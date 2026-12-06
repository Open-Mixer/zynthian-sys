#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ******************************************************************************
# Small JACK probes for the feature tests (ab-features.sh), run against whichever server the environment reaches.
#
#   ab-probe.py level --tone-to PORT... --from PORT [--secs S]   feed a 1 kHz -20 dBFS tone into PORTs, print the
#                                                                1 kHz level (Goertzel, dBFS) read at --from
#   ab-probe.py freewheel                                        process cycles per wall second, normal vs freewheel
#   ab-probe.py transport                                        become timebase master, roll, read BBT from a 2nd client
#   ab-probe.py ump                                              register a JACK MIDI port flagged MIDI 2.0 (0x20)
#   ab-probe.py watch --secs S                                   survive S seconds; print every buffer-size/rate change,
#                                                                xrun and whether the client was shut down
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************

import argparse
import ctypes
import math
import sys
import threading
import time

import jack
import numpy as np


def goertzel_dbfs(x, rate, hz):
    n = len(x)
    k = 2 * math.cos(2 * math.pi * hz / rate)
    s1 = s2 = 0.0
    for v in x:
        s1, s2 = v + k * s1 - s2, s1
    power = s1 * s1 + s2 * s2 - k * s1 * s2
    amp = 2 * math.sqrt(max(power, 0.0)) / n
    return 20 * math.log10(max(amp, 1e-12))


def level(args):
    c = jack.Client("ab-probe", no_start_server=True)
    rate = c.samplerate
    out = c.outports.register("tone")
    inp = c.inports.register("in")
    st = {"ph": 0, "buf": [], "on": False}

    @c.set_process_callback
    def process(frames):
        t = (st["ph"] + np.arange(frames)) / rate
        out.get_array()[:] = 0.1 * np.sin(2 * np.pi * 1000.0 * t)
        st["ph"] += frames
        if st["on"]:
            st["buf"].append(inp.get_array().copy())

    c.activate()
    for p in args.tone_to:
        c.connect(out, p)
    c.connect(args.__dict__["from"], inp)
    time.sleep(1.0)
    st["on"] = True
    time.sleep(args.secs)
    st["on"] = False
    x = np.concatenate(st["buf"]) if st["buf"] else np.zeros(1)
    print(f"{goertzel_dbfs(x[-rate:], rate, 1000.0):.1f}")
    c.deactivate()
    c.close()


def freewheel(args):
    c = jack.Client("ab-fw", no_start_server=True)
    n = [0]
    fw = []

    @c.set_process_callback
    def process(frames):
        n[0] += 1

    @c.set_freewheel_callback
    def on_fw(starting):
        fw.append(starting)

    c.activate()

    def cps(secs=2.0):
        a, t = n[0], time.monotonic()
        time.sleep(secs)
        return (n[0] - a) / (time.monotonic() - t)

    normal = cps()
    c.set_freewheel(True)
    time.sleep(0.2)
    free = cps()
    c.set_freewheel(False)
    time.sleep(0.2)
    back = cps()
    real = c.samplerate / c.blocksize
    print(f"cycles/s realtime {real:.0f}: normal {normal:.0f}, freewheel {free:.0f}, after {back:.0f}; "
          f"callbacks {fw}")
    ok = free > 3 * real and abs(normal - real) < 0.1 * real and fw[:2] == [True, False]
    print("PASS" if ok else "FAIL")
    c.deactivate()
    c.close()


def transport(args):
    m = jack.Client("ab-tb-master", no_start_server=True)
    r = jack.Client("ab-tb-reader", no_start_server=True)

    @m.set_process_callback
    def process(frames):
        pass

    def timebase(state, nframes, pos, new_pos):
        pos.valid = jack._lib.JackPositionBBT
        pos.beats_per_bar = 4.0
        pos.beat_type = 4.0
        pos.ticks_per_beat = 1920.0
        pos.beats_per_minute = 123.0
        pos.bar, pos.beat, pos.tick = 7, 3, 0

    try:
        m.set_timebase_callback(timebase, conditional=False)
        master = True
    except Exception as e:
        master = f"refused: {e}"
    m.activate()
    r.activate()
    m.transport_start()
    time.sleep(1.0)
    st, pos = r.transport_query()
    f0 = r.transport_frame
    time.sleep(0.5)
    f1 = r.transport_frame
    m.transport_stop()
    time.sleep(0.3)
    st2, _ = r.transport_query()
    bpm = pos.get("beats_per_minute")
    print(f"timebase master: {master}; rolling={st == jack.ROLLING} frame advanced {f1 - f0}; bpm read {bpm}; "
          f"bar {pos.get('bar')}; stopped={st2 == jack.STOPPED}")
    print("PASS" if st == jack.ROLLING and f1 > f0 and bpm == 123.0 and st2 == jack.STOPPED else "FAIL")
    for c in (r, m):
        c.deactivate()
        c.close()


def ump(args):
    c = jack.Client("ab-ump", no_start_server=True)
    lib = ctypes.CDLL("libjack.so.0")
    lib.jack_port_register.restype = ctypes.c_void_p
    lib.jack_port_register.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_ulong,
                                       ctypes.c_ulong]
    lib.jack_port_flags.argtypes = [ctypes.c_void_p]
    lib.jack_port_type.restype = ctypes.c_char_p
    lib.jack_port_type.argtypes = [ctypes.c_void_p]
    cptr = int(jack._ffi.cast("uintptr_t", c._ptr))
    # JackPortIsInput 0x1, JackPortIsMIDI2 0x20 (jack2 1.9.23 / pipewire-jack 1.4 port flag)
    p = lib.jack_port_register(cptr, b"ump_in", b"8 bit raw midi", 0x1 | 0x20, 0)
    if not p:
        print("FAIL the server refused a port flagged MIDI2")
    else:
        flags = lib.jack_port_flags(p)
        print(f"port flags 0x{flags:x}, type {lib.jack_port_type(p).decode()}: "
              f"{'PASS MIDI2 flag kept' if flags & 0x20 else 'FAIL MIDI2 flag dropped'}")
    c.close()


def watch(args):
    c = jack.Client("ab-watch", no_start_server=True)
    ev = []
    t0 = time.monotonic()
    out = c.outports.register("out")
    gone = threading.Event()

    @c.set_process_callback
    def process(frames):
        out.get_array()[:] = 0

    @c.set_blocksize_callback
    def bs(n):
        ev.append(f"{time.monotonic() - t0:.1f}s blocksize {n}")

    @c.set_samplerate_callback
    def sr(n):
        ev.append(f"{time.monotonic() - t0:.1f}s rate {n}")

    @c.set_xrun_callback
    def xr(d):
        ev.append(f"{time.monotonic() - t0:.1f}s xrun")

    @c.set_shutdown_callback
    def sd(status, reason):
        ev.append(f"{time.monotonic() - t0:.1f}s SHUTDOWN {reason}")
        gone.set()

    c.activate()
    gone.wait(args.secs)
    print(f"start rate {c.samplerate if not gone.is_set() else '-'}; events: " + "; ".join(ev))
    print("SURVIVED" if not gone.is_set() else "SHUT DOWN")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    lv = sub.add_parser("level")
    lv.add_argument("--tone-to", nargs="*", default=[])
    lv.add_argument("--from", required=True)
    lv.add_argument("--secs", type=float, default=2.0)
    sub.add_parser("freewheel")
    sub.add_parser("transport")
    sub.add_parser("ump")
    w = sub.add_parser("watch")
    w.add_argument("--secs", type=float, default=20)
    args = ap.parse_args()
    {"level": level, "freewheel": freewheel, "transport": transport, "ump": ump, "watch": watch}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
