#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ******************************************************************************
# The jack2 vs PipeWire table from bench/run.sh's own documents (omx-bench/1): every row of the A documents paired
# with the B row of the same scenario, host, mode, rate, frames and stress, in run.sh's own measures (DSP load avg/max
# in %, xruns, RSS in MB, add time in ms, status).
#
#   bench-compare.py A_DIR B_DIR [--csv OUT.csv] [--md OUT.md]
#
# A row whose two stacks did not both answer `ok` is listed with its statuses and notes, never dropped.
#
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# ******************************************************************************

import argparse
import csv
import glob
import json
import os
import sys


def rows(d):
    out = {}
    for f in sorted(glob.glob(os.path.join(d, "*.json"))):
        doc = json.load(open(f))
        for r in doc["scenarios"]:
            key = (r["id"], r["host"], r.get("mode", "-"), r["rate"], r["frames"], r.get("stress", "none"))
            out[key] = dict(r, doc=os.path.basename(f), jack=doc.get("jack", {}))
    return out


def real(a, b, key):
    """with repeats (the row's spread [min, max]): 'B>A' or 'B<A' when the two ranges do not overlap, 'same' when they
    do; '' without a spread on both sides (one repeat: no run-to-run spread to judge by)"""
    sa, sb = (a.get("spread") or {}).get(key), (b.get("spread") or {}).get(key)
    if not sa or not sb or None in sa + sb:
        return ""
    if sb[0] > sa[1]:
        return "B>A"
    if sb[1] < sa[0]:
        return "B<A"
    return "same"


def fmt(v, nd=2):
    return "-" if v is None else (f"{v:.{nd}f}" if isinstance(v, float) else str(v))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("a")
    ap.add_argument("b")
    ap.add_argument("--csv")
    ap.add_argument("--md")
    args = ap.parse_args()
    A, B = rows(args.a), rows(args.b)
    keys = sorted(set(A) | set(B), key=lambda k: (k[3], k[4], k[5], k[0], k[1], k[2]))
    cols = ["scenario", "host", "mode", "rate", "frames", "stress", "device",
            "A_status", "B_status", "A_dsp_avg", "B_dsp_avg", "d_dsp_avg", "A_dsp_max", "B_dsp_max",
            "A_xruns", "B_xruns", "A_rss_mb", "B_rss_mb", "A_add_ms", "B_add_ms",
            "A_pss_mb", "B_pss_mb", "A_cpu_pct", "B_cpu_pct", "A_latency_frames", "B_latency_frames",
            "dsp_real", "pss_real", "cpu_real", "A_note", "B_note"]
    table = []
    for k in keys:
        a, b = A.get(k, {}), B.get(k, {})
        dev = (a or b).get("jack", {}).get("device", "dummy")
        da = a.get("dsp_load_avg")
        db = b.get("dsp_load_avg")
        table.append(dict(zip(cols, list(k) + [dev, a.get("status", "absent"), b.get("status", "absent"), da, db,
                                               (db - da) if da is not None and db is not None else None,
                                               a.get("dsp_load_max"), b.get("dsp_load_max"), a.get("xruns"),
                                               b.get("xruns"), a.get("rss_mb"), b.get("rss_mb"), a.get("add_ms"),
                                               b.get("add_ms"), a.get("pss_mb_total"), b.get("pss_mb_total"),
                                               a.get("cpu_pct"), b.get("cpu_pct"), a.get("latency_frames"),
                                               b.get("latency_frames"), real(a, b, "dsp_load_avg"),
                                               real(a, b, "pss_mb_total"), real(a, b, "cpu_pct"),
                                               a.get("note", ""), b.get("note", "")])))
    if args.csv:
        with open(args.csv, "w", newline="") as f:
            w = csv.DictWriter(f, fieldnames=cols)
            w.writeheader()
            w.writerows(table)
    lines = ["| scenario | host | mode | rate/frames | stress | dev | DSP avg % A / B (B-A) | DSP max % A / B | xruns A / B "
             "| RSS MB A / B | add ms A / B | status A / B |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for t in table:
        lines.append(f"| {t['scenario']} | {t['host']} | {t['mode']} | {t['rate']}/{t['frames']} | {t['stress']} | "
                     f"{t['device']} | {fmt(t['A_dsp_avg'])} / {fmt(t['B_dsp_avg'])} ({fmt(t['d_dsp_avg'])}) | "
                     f"{fmt(t['A_dsp_max'])} / {fmt(t['B_dsp_max'])} | {fmt(t['A_xruns'])} / {fmt(t['B_xruns'])} | "
                     f"{fmt(t['A_rss_mb'], 1)} / {fmt(t['B_rss_mb'], 1)} | {fmt(t['A_add_ms'], 0)} / "
                     f"{fmt(t['B_add_ms'], 0)} | {t['A_status']} / {t['B_status']} |")
    md = "\n".join(lines) + "\n"
    if args.md:
        open(args.md, "w").write(md)
    else:
        sys.stdout.write(md)


if __name__ == "__main__":
    main()
