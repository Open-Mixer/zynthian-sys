#!/usr/bin/env python3
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
"""Tones through a JACK path, read back digitally: per frequency, the level at the path's output against the tone
sent, in dB. Then a load window: the server's DSP load (jack_cpu_load) and xrun callbacks while a tone plays.

  eq-measure.py response --to PORT[,PORT] --from PORT[,PORT] [--freqs 100,1000,10000] [--level -30]
  eq-measure.py load --to PORT[,PORT] --secs 60
"""
import argparse, json, math, queue, sys, threading, time
import numpy as np
import jack

ap = argparse.ArgumentParser()
ap.add_argument("cmd", choices=["response", "load"])
ap.add_argument("--to", required=True)
ap.add_argument("--from", dest="frm", default="")
ap.add_argument("--freqs", default="50,100,200,500,700,1000,1400,2000,5000,10000")
ap.add_argument("--level", type=float, default=-30.0)
ap.add_argument("--secs", type=float, default=60.0)
a = ap.parse_args()

c = jack.Client("eq-measure", no_start_server=True)
# the recorder is a second client: one client both feeding and reading the path would be a cycle in the graph
r = jack.Client("eq-measure-rec", no_start_server=True)
to = a.to.split(",")
frm = [p for p in a.frm.split(",") if p]
outs = [c.outports.register("out_%d" % i) for i in range(len(to))]
ins = [r.inports.register("in_%d" % i) for i in range(len(frm))]
sr = c.samplerate
amp = 10 ** (a.level / 20)
st = {"calls": 0, "freq": 0.0, "phase": 0.0, "rec": False, "buf": [], "xruns": 0}
lock = threading.Lock()

@c.set_xrun_callback
def xrun(delay):
    st["xruns"] += 1

@c.set_process_callback
def process(n):
    st["calls"] += 1
    f = st["freq"]
    if f > 0:
        ph = st["phase"] + 2 * math.pi * f / sr * np.arange(n)
        x = (amp * np.sin(ph)).astype(np.float32)
        st["phase"] = (ph[-1] + 2 * math.pi * f / sr) % (2 * math.pi)
    else:
        x = np.zeros(n, np.float32)
    for p in outs:
        p.get_array()[:] = x

@r.set_process_callback
def record(n):
    if st["rec"] and ins:
        st["buf"].append(np.stack([p.get_array().copy() for p in ins]))

c.activate()
r.activate()
for p, d in zip(outs, to):
    c.connect(p, d)
for p, s in zip(ins, frm):
    r.connect(s, p)
time.sleep(0.5)

if a.cmd == "response":
    res = []
    for f in [float(x) for x in a.freqs.split(",")]:
        st["freq"] = f
        time.sleep(0.5)  # settle
        st["buf"] = []
        st["rec"] = True
        time.sleep(1.0)
        st["rec"] = False
        if not st["buf"]:
            print(json.dumps({"freq": f, "error": "no audio recorded", "process_calls": st["calls"]}), flush=True)
            continue
        y = np.concatenate(st["buf"], axis=1)
        rms = np.sqrt(np.mean(y.astype(np.float64) ** 2, axis=1))
        sent = amp / math.sqrt(2)
        db = [round(20 * math.log10(max(r, 1e-12) / sent), 2) for r in rms]
        res.append({"freq": f, "gain_db": db})
        print(json.dumps(res[-1]), flush=True)
    st["freq"] = 0
    print(json.dumps({"rate": sr, "blocksize": c.blocksize, "level_dbfs": a.level, "xruns": st["xruns"], "response": res}))
else:
    st["freq"] = 1000.0
    loads = []
    t0 = time.time()
    while time.time() - t0 < a.secs:
        time.sleep(0.1)
        loads.append(c.cpu_load())
    st["freq"] = 0
    l = np.array(loads)
    print(json.dumps({"secs": a.secs, "samples": len(l), "dsp_avg": round(float(l.mean()), 2),
                      "dsp_p99": round(float(np.percentile(l, 99)), 2), "dsp_max": round(float(l.max()), 2),
                      "xruns": st["xruns"]}))
for x in (r, c):
    x.deactivate()
    x.close()
