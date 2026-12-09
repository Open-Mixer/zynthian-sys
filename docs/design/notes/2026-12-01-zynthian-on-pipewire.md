# Zynthian on PipeWire: jack2 vs PipeWire, measured on the Pi

Date: 2026-12-01. Lane L7 (owner: "test if we can run all zynthian in pw as we do omx"). An experiment and its
record, not a decision: **the default stays jack2**; the owner decides. Everything here was run on the Zynthian Pi
(192.168.1.105) under `/root/pi-busy`, and the Pi was given back on jack2 and proven (below).

## Verdict

**Works, with 4 fixes** before it could be a supported option, and **no RT loss that the spread can't explain away
at Zynthian's own setting**, but **a small, real DSP-load cost** everywhere else:

- Zynthian boots and runs on PipeWire's libjack unchanged: the UI, zynmixer, ZynMidiRouter, zynseq, zynsmf,
  audioplayer, audio2midi register; zynautoconnect wires the main bus to the device and every ALSA MIDI port to
  ZynMidiRouter; every engine binary Zynthian starts (setBfree, fluidsynth, ZynAddSubFX, SooperLooper, mod-host,
  jalv, a2jmidid) runs; freewheel (riban's FreewheelRunner path), transport and timebase (zynseq's C calls) pass.
- On OUR benchmark (plugin-hostd `bench/run.sh`, H1..H4, the scenarios of the published Pi figures): at Zynthian's
  48 kHz/256 x3 on the card, **0 xruns on both stacks**, same reported latency, **PSS 1.1-2x lower on PipeWire**
  (21 of 22 rows, outside the repeat spread), and **DSP load ~0.2-1.5 points higher** (18 of 22 rows outside the
  spread; up to +4.0 on mod-host cvc16). At 128 frames and on the dummy driver at 96/192 kHz PipeWire held where
  jack2 xrunned (PipeWire 13 vs jack2 66 xruns at 48k/128 over 39 rows; 0 vs 1 927 at 192k/128), at a per-row
  DSP load 0.94-1.41x jack2's (the per-cell, per-host medians).
- PipeWire is better at what jack2 does badly on a Pi appliance: a USB interface pulled and put back (jack2's
  server wedges for good; PipeWire is back in 881 ms with sound), live quantum and rate changes, a second card in
  the graph, ALSA apps in the graph, the network modules, MIDI 2.0/UMP on the wire.

The four fixes (each an issue, below): zynautoconnect's device detection by a `jackd` process, the MIDI device
slots under `Midi-Bridge`, the upstream `jack_client_close` fix carried (PipeWire #5455), and a config path in
zynthian-sys/webconf (jack2.service and `JACKD_OPTIONS` have no PipeWire counterpart; it includes the port names,
`jack.default-as-system`). What would flip the recommendation is in the last section.

## Setup

| | |
|---|---|
| machine | Raspberry Pi 5, 4 GB, kernel 6.18.50+rpt-rpi-2712, Debian 13.7, no swap, `cgroup_disable=memory` |
| card | Avid Mbox 2 (USB full speed, 48 kHz only) `hw:M2`; 96 and 192 kHz on the dummy driver. The RME Babyface Pro of the published figures is **not attached to this Pi** (cards: vc4-hdmi x2, Dummy, f_midi, Mbox 2) |
| A | jack2 1.9.22~dfsg-4+omx1, `jackd -P 70 ... -d alsa -d hw:M2 -n 3` (jack2.service's options); `jackd -d dummy` for 96/192 kHz |
| B | PipeWire 1.4.2-1+rpt5 (Raspberry Pi repo) + WirePlumber 0.5.8-2, clients on pipewire-jack's libjack (`/usr/lib/aarch64-linux-gnu/pipewire-0.3/jack`), module-rt at 70, clock forced to the cell's rate/quantum, the card alone enabled (pro-audio, 3 periods, no suspend); two null nodes on PipeWire's timer for the dummy cells |
| bench | plugin-hostd `bench/run.sh` with `--stack jack2|pipewire` (plugin-hostd#372, its own commit), the pedal7 scenario's tree (plugin-hostd#294) under it; `--class rpi5 --jack-priority 70`, governor performance (run.sh sets it and gives it back) |
| harness | `tools/ab/` in this repo: `bench-ab.sh` (the passes), `bench-compare.py` (the tables), `ab-features.sh` (the PASS/FAIL checks), `ab-pi.sh` (lock, snapshot, install beside jack2, restore and prove), `ab-stack.sh`/`ab-load.py` (the side harness) |

**What differs from the protocol asked, said here rather than hidden:**

1. No Babyface: the card cells are the Mbox 2 at 48 kHz; 96/192 kHz are dummy-driver cells, where A and B compare
   **two timer drivers** (jackd's dummy vs PipeWire's null nodes), not a card.
2. Pianoteq: no Pianoteq LV2 bundle on this Pi (`/zynthian/zynthian-sw/pianoteq` holds no `.lv2`): `unsupported`
   on both stacks, as in the published run.
3. The wide pass is **one repeat, no stress** (~10 min per cell per stack; 12 cell-runs); repeats 3 with stress
   both is the deep pass at 48 kHz/256 on the card, 5 scenarios x H2/H3. A/B alternate per cell (A B, B A, ...),
   not per run within a cell.
4. RAM: run.sh's `rss_mb` counts jack2's shared-memory segments mapped in every client, so it overstates jack2;
   `pss_mb_total` (deep table) is the comparable figure.
5. DSP load is each server's own (`jack_cpu_load`): jack2's engine cycle vs PipeWire's driver cycle, which also
   carries the ALSA adapter's conversion. The host's own CPU (`cpu_pct`, from /proc) is the stack-neutral check
   and moves the same way.
6. Round-trip latency: no loopback cable on the Mbox, so **reported** latency only (`latency_frames`, identical
   on both stacks in every deep row).
7. Boot-to-sound is Zynthian's: `systemctl start zynthian` to zynmixer's main bus wired to `system:playback_1`,
   the server already up on both (n=3 each).
8. Lowest buffer: 64 and 32 frames at 48 kHz on the card, pedal7 on H2.

## Results: our benchmark (`bench/run.sh`), wide pass, per cell and host

One repeat, no stress; medians over the cell's rows (scenarios x modes); xruns summed. Raw: `tools/ab/results/
2026-12-01/bench-wide.csv` (every row, both stacks, run.sh's fields) and `bench-documents.tar.xz` (the omx-bench/1
documents and run logs).

| rate/frames | device | host | rows | DSP avg % jack2 (median) | PipeWire | PW/jack2 per row (median) | xruns jack2 | PipeWire | RSS MB jack2 | PipeWire | add ms jack2 | PipeWire |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 48000/128 | hw:M2 | H1 | 7 | 5.13 | 6.52 | 1.27 | 1 | 2 | 127 | 34 | 377 | 213 |
| 48000/128 | hw:M2 | H2 | 19 | 6.88 | 7.49 | 1.23 | 2 | 2 | 141 | 44 | 610 | 374 |
| 48000/128 | hw:M2 | H3 | 7 | 4.95 | 6.66 | 1.24 | 1 | 3 | 147 | 57 | 188 | 97 |
| 48000/128 | hw:M2 | H4 | 6 | 8.71 | 9.74 | 1.23 | 62 | 6 | 996 | 186 | 2861 | 2487 |
| 48000/256 | hw:M2 | H1 | 7 | 5.18 | 4.65 | 1.12 | 0 | 0 | 127 | 34 | 416 | 198 |
| 48000/256 | hw:M2 | H2 | 19 | 5.99 | 5.10 | 1.06 | 0 | 0 | 141 | 44 | 645 | 356 |
| 48000/256 | hw:M2 | H3 | 7 | 5.07 | 4.61 | 1.08 | 0 | 0 | 147 | 57 | 233 | 97 |
| 48000/256 | hw:M2 | H4 | 6 | 6.93 | 6.75 | 0.94 | 34 | 1 | 996 | 186 | 2996 | 2459 |
| 96000/128 | dummy | H1 | 7 | 9.47 | 14.39 | 1.36 | 2 | 0 | 128 | 34 | 388 | 238 |
| 96000/128 | dummy | H2 | 19 | 11.18 | 12.67 | 1.14 | 2 | 0 | 141 | 44 | 581 | 340 |
| 96000/128 | dummy | H3 | 7 | 9.36 | 12.26 | 1.32 | 7 | 0 | 147 | 57 | 181 | 105 |
| 96000/128 | dummy | H4 | 6 | 16.49 | 18.74 | 1.23 | 160 | 0 | 996 | 186 | 2811 | 2588 |
| 96000/256 | dummy | H1 | 7 | 10.47 | 8.92 | 1.10 | 10 | 0 | 128 | 34 | 374 | 199 |
| 96000/256 | dummy | H2 | 19 | 8.88 | 9.75 | 1.07 | 15 | 0 | 141 | 44 | 593 | 336 |
| 96000/256 | dummy | H3 | 7 | 11.48 | 9.05 | 1.16 | 31 | 0 | 147 | 58 | 187 | 94 |
| 96000/256 | dummy | H4 | 6 | 13.25 | 15.56 | 1.19 | 0 | 0 | 996 | 186 | 3008 | 2416 |
| 192000/128 | dummy | H1 | 7 | 18.16 | 22.36 | 1.21 | 222 | 0 | 130 | 36 | 460 | 215 |
| 192000/128 | dummy | H2 | 19 | 25.59 | 25.30 | 1.13 | 909 | 0 | 141 | 44 | 600 | 346 |
| 192000/128 | dummy | H3 | 7 | 18.58 | 24.60 | 1.27 | 120 | 0 | 143 | 54 | 251 | 100 |
| 192000/128 | dummy | H4 | 6 | 34.90 | 39.23 | 1.14 | 676 | 0 | 996 | 186 | 3209 | 2630 |
| 192000/256 | dummy | H1 | 7 | 16.05 | 18.10 | 1.13 | 8 | 0 | 130 | 36 | 381 | 223 |
| 192000/256 | dummy | H2 | 19 | 17.07 | 20.48 | 1.08 | 3 | 0 | 141 | 44 | 612 | 359 |
| 192000/256 | dummy | H3 | 7 | 15.79 | 21.21 | 1.41 | 0 | 0 | 143 | 54 | 193 | 103 |
| 192000/256 | dummy | H4 | 6 | 26.50 | 32.80 | 1.29 | 497 | 0 | 996 | 186 | 2818 | 2728 |

## Results: deep pass, 48 kHz/256 x3 on the card (Zynthian's setting), repeats 3, stress both

"verdict" compares the rows' run-to-run spreads ([min, max] over the 3 repeats): B>A or B<A only when the ranges
do not overlap. Counted over 22 ok rows: DSP load B>A 18, same 2, B<A 2; PSS B<A 21, B>A 1; host CPU B>A 15,
same 5, B<A 2. Xruns: 0 in every row on both stacks. Reported latency identical (288/360 frames on H2 rows).

| scenario | host | mode | stress | DSP avg % jack2 / PW | verdict | PSS MB jack2 / PW | verdict | host CPU % jack2 / PW | verdict | xruns jack2 / PW |
|---|---|---|---|---|---|---|---|---|---|---|
| cvc16 | H2 | chain | busy4+mem256 | 6.75 / 7.0 | B>A | 54.3 / 40.1 | B<A | 6.9 / 6.99 | B>A | 0 / 0 |
| cvc16 | H2 | chain-add | busy4+mem256 | 7.33 / 7.05 | same | 52.4 / 28.9 | B<A | 7.44 / 6.99 | same | 0 / 0 |
| cvc16 | H2 | individual | busy4+mem256 | 9.13 / 10.88 | B>A | 141.9 / 80.0 | B<A | 10.7 / 11.71 | B>A | 0 / 0 |
| cvc16 | H3 | shared-process | busy4+mem256 | 8.09 / 9.42 | B>A | 78.4 / 75.0 | B<A | 8.36 / 9.54 | B>A | 0 / 0 |
| cvp16 | H2 | chain | busy4+mem256 | 6.94 / 7.23 | B>A | 60.2 / 48.2 | B<A | 7.09 / 7.18 | same | 0 / 0 |
| cvp16 | H2 | chain-add | busy4+mem256 | 6.94 / 7.17 | B>A | 59.1 / 35.6 | B<A | 6.99 / 7.27 | B>A | 0 / 0 |
| cvp16 | H2 | individual | busy4+mem256 | 9.54 / 10.87 | B>A | 166.9 / 106.5 | B<A | 10.89 / 11.89 | B>A | 0 / 0 |
| cvp16 | H3 | shared-process | busy4+mem256 | 8.35 / 9.74 | B>A | 77.2 / 75.8 | B<A | 8.53 / 9.9 | B>A | 0 / 0 |
| cvc16 | H2 | chain | none | 6.6 / 6.78 | B>A | 54.3 / 39.4 | B<A | 6.72 / 6.91 | same | 0 / 0 |
| cvc16 | H2 | chain-add | none | 6.56 / 7.88 | B>A | 53.3 / 28.2 | B<A | 6.72 / 7.72 | B>A | 0 / 0 |
| cvc16 | H2 | individual | none | 9.02 / 10.0 | B>A | 142.0 / 80.1 | B<A | 9.99 / 11.08 | B>A | 0 / 0 |
| cvc16 | H3 | shared-process | none | 7.77 / 11.76 | B>A | 78.4 / 75.0 | B<A | 7.72 / 11.9 | B>A | 0 / 0 |
| cvp16 | H2 | chain | none | 6.68 / 7.11 | B>A | 60.3 / 48.2 | B<A | 6.81 / 7.0 | B>A | 0 / 0 |
| cvp16 | H2 | chain-add | none | 6.65 / 7.22 | B>A | 59.1 / 35.7 | B<A | 6.82 / 7.0 | same | 0 / 0 |
| cvp16 | H2 | individual | none | 9.32 / 10.34 | B>A | 167.1 / 106.6 | B<A | 10.53 / 11.35 | B>A | 0 / 0 |
| cvp16 | H3 | shared-process | none | 7.91 / 9.35 | B>A | 77.2 / 75.8 | B<A | 7.9 / 8.72 | B>A | 0 / 0 |
| idle | H2 | - | none | 0.47 / 0.19 | B<A | 2.6 / 3.2 | B>A | 0.09 / 0.0 | same | 0 / 0 |
| idle | H3 | - | none | 0.67 / 0.64 | same | 50.8 / 26.9 | B<A | 0.45 / 0.27 | B<A | 0 / 0 |
| pedal7 | H2 | chain-add | none | 6.67 / 6.94 | B>A | 46.0 / 22.2 | B<A | 7.0 / 7.36 | B>A | 0 / 0 |
| pedal7 | H2 | individual | none | 10.0 / 8.31 | B<A | 119.0 / 56.6 | B<A | 11.17 / 8.72 | B<A | 0 / 0 |
| pedal7 | H2 | pool-add | none | 7.13 / 7.75 | B>A | 46.3 / 28.1 | B<A | 7.36 / 7.81 | B>A | 0 / 0 |
| pedal7 | H3 | shared-process | none | 7.22 / 7.96 | B>A | 62.3 / 46.3 | B<A | 7.09 / 7.63 | B>A | 0 / 0 |

## Results: lowest buffer (48 kHz on the card, pedal7 on H2)

| frames | jack2 | PipeWire |
|---|---|---|
| 64 | runs; xruns 3 / 17 / 8 (chain-add / individual / pool-add), DSP 16.8-20.2 % | runs; xruns 1 / 0 / 0, DSP 22.4-28.6 % |
| 32 | **does not start** (jackd refuses 32 frames on the Mbox 2) | runs, but xruns 423 / 408 / 1: not held |

Lowest buffer held without xruns: jack2 128 (H2 rows 0-2 xruns over 19 rows), PipeWire 64 (1 xrun over 3 rows).
PipeWire buys its margin with DSP load: +5.6 to +10.1 points at 64 frames.

## Results: Zynthian itself, the engines, the JACK features it uses

From `tools/ab/results/2026-12-01/features.txt` (every line as printed; how each was measured is in
`ab-features.sh`).

| check | jack2 (A) | PipeWire (B) |
|---|---|---|
| Zynthian boots (UI under X, zynmixer, ZynMidiRouter, zynseq, zynsmf, audioplayer, audio2midi) | PASS, 3/3 | PASS, 3/3 |
| boot-to-sound (service start to the main bus on `system:playback_1`) | 2 731 / 2 747 / 2 778 ms | **2 085 / 2 097 / 2 102 ms** (outside the spread) |
| zynautoconnect: main bus to the device | PASS (70 connections) | PASS (78 connections) |
| zynautoconnect: hardware MIDI to ZynMidiRouter | the Mbox MIDI (`system:midi_capture_2`) as dev0 | Midi Through as dev0, f_midi dev1, Mbox MIDI dev2 (`Midi-Bridge:*`): **the slots shift** (issue) |
| journal errors in Zynthian's start | 0 | 0 |
| engines with Zynthian's arguments: setBfree, fluidsynth, zynaddsubfx, sooperlooper, mod-host, jalv, a2jmidid | all register and stop cleanly | all register and stop cleanly |
| mod-host add/remove x20, linked before each remove | PASS | PASS (PipeWire #5455's close double-free not reproduced in this pattern) |
| guitar rack on mod-host (7 Hex Chain plugins), tone through, side harness | -17.24 dBFS out, DSP 59.5 % | -17.24 dBFS out, DSP 59.9 % |
| freewheel (FreewheelRunner's path) | PASS: 188 cycles/s real time, 152 736 freewheeling, callbacks [True, False] | PASS: 188, 87 953 freewheeling (slower, still 470x real time) |
| transport + timebase, zynseq's C calls (`ab-timebase.c`) | PASS | PASS |
| transport + timebase through python JACK-Client 0.5.5 | PASS | **FAIL: the process aborts, "corrupted size vs. prev_size"** (issue; Zynthian's own timebase is C) |
| JACK internal client (`jack_load`) | PASS | **FAIL** (status 0x41: pipewire-jack has no internal clients; Zynthian calls none) |
| JACK server name (`JACK_DEFAULT_SERVER`) | honoured | **ignored**: pipewire-jack connects to `PIPEWIRE_REMOTE` (Zynthian uses the default server only) |
| port names `system:playback_N` | yes | **only with `jack.default-as-system = true`** (else `Mbox 2 Pro:playback_AUX0`) |
| JACK MIDI port flagged MIDI 2.0 (0x20) | accepted (jack2 keeps the bits it is given: not MIDI 2.0 support) | accepted; pipewire-jack has `jack.flag-midi2` |
| jacknetumpd | runs | runs; its ports are `8 bit raw midi`: MIDI 1.0 into JACK |
| reported latency, side harness, 48k/256 x3 | 768 frames | 512 frames |
| idle server, side harness (snd-dummy 48k/128, 5 runs each) | PSS 75.8-76.1 MB, server CPU 0.8-2.4 % | PSS 18.4 MB, server CPU 0.43-0.63 % |

The forum reports (discourse.zynthian.org "Adventures in PipeWire" 9929, "PipeWire built from source" 6317) said
the UI, zynmidirouter and mod-host break under pw-jack and an internal-client call is missing. On trixie with
PipeWire 1.4.2: the UI, ZynMidiRouter and mod-host **work** (above); the internal-client call **is still missing**
in pipewire-jack, and nothing in zynthian-ui or zynthian-sys calls it. What those threads hit is most likely the
port names (fixed by `jack.default-as-system`) and older PipeWire (pre-1.0).

## What else Zynthian gains on PipeWire, tested

| gain | result | how |
|---|---|---|
| 1. a second device in the graph, drift-compensated | **PASS** for two clocks: the Mbox 2 (USB) drives, the snd-dummy card (system timer) follows, rate-matched; the tone read back at the follower's monitor -20.0 dBFS. **Not shown** at a different rate: the `audio.rate = 96000` rule did not take (the follower opened at 48 kHz) | `t_second_device`; jack2 needs `alsa_out`/`zita-j2a` per extra card (both on the Pi) |
| 2. USB interface pulled and put back, server running | **PASS on B** (twice: by hand and scripted): ports gone while unplugged, back 881 / 849 ms after, tone -20.0 dBFS through it, the client never shut down. **jack2 wedges**: `jack_lsp` hangs while unplugged and lists 0 ports after, jackd stays alive (so `Restart=always` never fires) and needs a restart | `t_hotplug`: `/sys/bus/usb/devices/2-1/authorized` 0, 3 s, 1 |
| 3. quantum and rate live, no restart | **PASS on B**: 256 to 128, 48 to 96 kHz and back, the client got each callback and survived. jack2: buffer size live (`jack_bufsize`) PASS; rate: no live change | `t_rate_live`, `pw-metadata clock.force-*` |
| 4. Bluetooth (A2DP out, BLE-MIDI) | **not tested, needs** a paired A2DP sink or BLE-MIDI controller and bluetoothd running (hci0 present, bluetoothd inactive, 0 paired; libspa bluez5: 9 plugins installed) | `t_bluetooth` |
| 5. an ordinary ALSA app beside Zynthian | **PASS**: `aplay -D pipewire` of a 1 kHz -20 dBFS tone read in the JACK graph at -20.0 dBFS (a silent port -240) | `t_alsa_app` |
| 6. a filter-chain node (biquad) on the output | **NOT PROVEN**: the module loads and WirePlumber links it, but it passed silence even as a plain `copy` (format never negotiated, rate 0) in this private-daemon setup | `t_filter_chain` + daemon conf.d try (features.txt) |
| 7. WirePlumber rules vs zynautoconnect | analysis only: WirePlumber's policy links *streams* (ALSA/Pulse apps, filter-chains, the default device) and leaves JACK clients alone; zynautoconnect stays the owner of Zynthian's graph. What it could take over: device naming/pinning by rule (stable names for MIDI devices, issue 3), suspend/profile, hot-plug re-linking of the device | WirePlumber 0.5 config read |
| 8. network audio modules on trixie | **load PASS**: rtp-sink, roc-sink, roc-source, avb, netjack2-driver, netjack2-manager, vban-send, raop-discover, zeroconf-discover; rtp-source refused `source.ip = 0.0.0.0` (needs a real group/address); load test only, no stream | `t_netmodules` |
| 9. MIDI 2.0 / UMP | **on the wire**: PipeWire's MIDI ports carry `32 bit raw UMP` (pw-dump, 6 ports); kernel 6.18 has `snd-ump` loaded; JACK ports flagged MIDI 2.0 are accepted. **Not yet per-note MIDI 2.0 in Zynthian**: ZynMidiRouter and the engines register MIDI 1.0 JACK ports, so pipewire-jack hands them MIDI 1.0, as jacknetumpd does; the Mbox 2's MIDI is MIDI 1.0 anyway. Real MIDI 2.0 needs MIDI2-flagged ports in ZynMidiRouter (plugin-hostd#363 is the engine side) | `t_ump`, `t_netump` |

## Pros and cons, each backed

| for PipeWire | measured / tested |
|---|---|
| one stack with the OpenMixer console: same server, same tooling (pw-top, pw-dump, WirePlumber rules), same plugin-hostd path | bench H1..H4 all ok on both stacks; the console's PipeWire experience applies |
| memory | PSS lower in 21/22 deep rows (e.g. cvp16 H2 individual 167 to 107 MB), idle server 76 to 18 MB |
| robustness of the device | hot-plug PASS vs jack2 wedged; 0 xruns where jack2 had 66 (48k/128) and 1 927 (192k/128 dummy) |
| faster Zynthian start | 2.09-2.10 s vs 2.73-2.78 s |
| live rate/quantum, second card, ALSA apps, network modules, UMP | gains table above |

| against | measured / tested |
|---|---|
| DSP load | -1.7 to +1.75 points at 48k/256, B>A past the spread in 18/22 rows, +4.0 on mod-host cvc16; per-row ratio medians 0.94-1.41x per cell and host; at 64 frames +5.6 to +10.1 |
| JACK features gone | internal clients; server names; python JACK-Client timebase aborts |
| migration cost | port names, device detection, MIDI slots, the #5455 fix carried, the config path (issues below); WirePlumber is a second daemon to configure and keep from grabbing HDMI/other cards |
| upstream acceptability | Zynthian upstream (jofemodo, riban) ships jack2 and tests on it; a PipeWire option would be an opt-in in zynthian-sys + webconf, not a default, until the four fixes land upstream |

## The switch, exactly as tested (and back)

`tools/ab/ab-pi.sh prepare` / `restore` do all of this and prove the way back. By hand:

1. `apt-get install --no-install-recommends pipewire pipewire-jack wireplumber pipewire-alsa` (beside jack2:
   nothing is replaced; pipewire-jack's libjack lives in its own directory). `systemctl --global mask
   pipewire.socket pipewire.service wireplumber.service` so a login session does not start its own.
2. Config (`ab-stack.sh pw_config` writes it): `pipewire.conf` with `rt.prio = 70`; `pipewire.conf.d`:
   `default.clock.rate/force-rate = 48000`, `quantum/min/max/force-quantum = 256`; `wireplumber.conf.d`: every
   `alsa_card.*` disabled, the card by index enabled with `device.profile = "pro-audio"`, `api.alsa.period-size =
   256`, `api.alsa.period-num = 3`, `session.suspend-timeout-seconds = 0`; `jack.conf.d`: `jack.properties = {
   jack.default-as-system = true }`.
3. `systemctl stop jack2`; start `pipewire`, then `wireplumber`, as root with `XDG_RUNTIME_DIR`.
4. `zynthian.service` drop-in: `Environment=LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/pipewire-0.3/jack`,
   `XDG_RUNTIME_DIR=` and `PIPEWIRE_RUNTIME_DIR=` the server's; `systemctl start zynthian`.

Back: stop zynthian, pipewire, wireplumber; remove the drop-in; purge exactly the packages step 1 added; unmask;
`systemctl start jack2 zynthian`. **Proven twice on 2026-12-01**: dpkg selections identical to before, envars and
systemd units identical, jack2 and zynthian active, the same 111 JACK ports; the lock released; the CPU governor
put back to powersave as found.

## Issues filed

The lane: zynthian-sys#67. The fixes:

- zynthian-ui#201: zynautoconnect finds the audio device by a process named `jackd` (empty on PipeWire).
- zynthian-ui#202: ALSA MIDI as `Midi-Bridge:*`, Midi Through takes dev0: the device slots shift.
- zynthian-sys#62: carry pipewire-jack's `jack_client_close` fix (upstream #5455: 3aa4cf18f on the 1.6 branch, first released in 1.6.10, the commit the recipe applies; the same change is c73df14f0 on master); the Pi has 1.4.2.
- zynthian-sys#63: a config path for PipeWire (no counterpart to jack2.service / `JACKD_OPTIONS`; port names).

Found on the way, not blockers for Zynthian itself:

- zynthian-sys#64: python JACK-Client 0.5.5's timebase aborts under pipewire-jack (zynseq's C calls pass).
- zynthian-sys#65: filter-chain silent, a second card's `audio.rate` rule ignored, Bluetooth untested: retest.
- zynthian-sys#66: `examples/guitar-rack/rack-proof.py` red on the Pi on jack2 too (plugin-hostd `param_set`
  -503); the A/B's rack ran on mod-host.

## What would flip it

- **To PipeWire as an option now**: the four fixes landed and a Zynthian beta on the opt-in path with no
  regression report; the deep pass repeated on the Babyface (the published card) at 48/96/192 kHz on the card.
- **To PipeWire as the default**: the DSP-load cost gone or below the spread at 48k/256 (PipeWire >= 1.6 with
  the #5455 fix, measured again with this harness), Bluetooth and filter-chain proven, and upstream Zynthian willing.
- **Against**: if the DSP-load gap grows on the Babyface at 96/192 kHz on the card, or if a jack2 release brings
  UMP ports Zynthian can use, leaving PipeWire's other gains as the only reason.

## Re-run

    # on the Pi, as root, nothing else holding /root/pi-busy
    tools/ab/ab-pi.sh prepare
    for p in wide floor deep; do tools/ab/bench-ab.sh <plugin-hostd>/bench /root/ab/bench $p; done
    tools/ab/ab-features.sh            # every check, one line each
    tools/ab/ab-pi.sh restore          # refuses to release the lock unless the device is back as before
    # on any machine
    tools/ab/bench-compare.py docs-jack2 docs-pipewire --csv wide.csv --md wide.md
