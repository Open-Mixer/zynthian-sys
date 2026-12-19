# jack2 and PipeWire on a Zynthian, measured (December 2026)

The same Raspberry Pi 5 running Zynthian, first on jack2 as shipped (A), then on PipeWire with pipewire-jack's libjack
(B), through the same plugin benchmark and through Zynthian itself. This is the evidence for offering PipeWire as an
**opt-in** ([pipewire.md](pipewire.md)); it is not a case for changing the default.

Raw data: [pipewire-ab.csv](pipewire-ab.csv), one line per benchmark row and pass, both stacks side by
side (columns below).

## Summary

| | jack2 | PipeWire |
|---|---|---|
| Xruns at Zynthian's setting (48 kHz, 256 frames x3, on the card), 22 rows x 3 repeats, with and without CPU stress | 0 (median of 3 in every row) | 0 |
| Lowest buffer on the card without (or nearly without) xruns | 128 frames; 32 frames does not start | 64 frames (1 xrun in 3 rows) |
| 96 / 192 kHz at 128 frames, dummy driver only (39 rows each) | xruns in 9 / 24 rows | none |
| Zynthian start to sound, 3 runs | 2.73 to 2.78 s | 2.09 to 2.10 s |
| USB interface unplugged and plugged back, server running | wedged until jackd is restarted | back in 849 / 881 ms, no client lost |
| Memory, idle server (PSS) | 76 MB | 18 MB |
| Memory with plugins (PSS, 22 rows) | | lower in 21 rows (e.g. 167 to 107 MB) |
| DSP load at Zynthian's setting (22 rows) | | higher in 18 rows, past the repeat spread; mostly +0.2 to +1.5 points, worst +4.0 |
| Reported latency, deep-pass rows | 288 or 360 frames where the host reports it | the same in every row |

## Method

**Hardware.** Raspberry Pi 5, 4 GB, kernel 6.18.50+rpt-rpi-2712, Debian 13 (trixie), no swap, CPU governor
`performance` during the runs (put back to `powersave` after). Card: Avid Mbox 2 (`hw:M2`), USB full speed, 48 kHz
only, 3 periods. 96 and 192 kHz were run on the **dummy driver**: there A and B compare jackd's dummy driver with
PipeWire's timer-driven null nodes, two timers, not a card.

**Stacks.**

- A: jack2 1.9.22, `jackd -P 70 ... -d alsa -d hw:M2 -n 3` (jack2.service's options); `jackd -d dummy` for 96/192 kHz.
- B: PipeWire 1.4.2 (Raspberry Pi OS build) and WirePlumber 0.5.8, clients on pipewire-jack's libjack, real-time
  priority 70, the clock forced to the cell's rate and quantum, the card alone enabled (pro-audio, 3 periods, no
  suspend). The configuration is the one the opt-in writes from `JACKD_OPTIONS`.
- PipeWire was installed beside jack2 (nothing replaced) and removed afterwards; the Pi was proven back to its prior
  state (same packages, units, environment and JACK ports).

**The plugin benchmark.** An external plugin-host benchmark (with a `--stack jack2|pipewire` option; its scripts
are not in this pull request) loads a scenario's plugins under a host, plays a sine or MIDI chords through them
into the playback ports and records, per row: the server's DSP load (`jack_cpu_load`, average and maximum over the
window), xruns, the host's CPU from `/proc`, PSS, the reported latency. Hosts:

| | host | process layout |
|---|---|---|
| H1 | a CLAP host, all plugins in one process | one process |
| H2 | a plugin host that runs each plugin, or each chain, in a worker process (the benchmark's own) | `individual` = one per plugin, `chain` / `chain-add` / `pool-add` = one per chain |
| H3 | **mod-host** (Zynthian's), all plugins in one process | one process |
| H4 | **jalv** (Zynthian's), one process per plugin | N processes |

Scenarios: `idle` (no plugin), `cvc3/8/16` (3, 8, 16 effects cycling a compressor, a delay and a drive: the
`omx-comp`, `omx-delay` and `omx-drive` plugins named in the CSV's notes), `cvp8/16` (the
same with a Calf Compressor in the cycle), `pedal7` (a seven-pedal guitar chain), `pianoteq` (unsupported: no
Pianoteq on this Pi). H3 and H4 run the LV2 builds.

Passes, A and B alternating per cell (A then B, then B then A):

- **wide**: every scenario x H1..H4, 48 kHz at 128 and 256 frames on the card, 96 and 192 kHz at 128 and 256 on the
  dummy driver; one repeat, ~10 min per cell per stack, no stress. 39 ok rows per cell.
- **deep**: 48 kHz/256 x3 on the card (Zynthian's setting), cvc16, cvp16, pedal7 and idle on H2 and H3; 3 repeats,
  with and without stress (`busy4+mem256`: four busy loops and 256 MB held). A difference counts only when the
  [min, max] ranges of the 3 repeats do not overlap.
- **floor**: 48 kHz on the card, pedal7 on H2, 64 and 32 frames.

**Zynthian itself.** Each check run under A and B with Zynthian's own services and arguments: start to sound
(`systemctl start zynthian` until zynmixer's main bus is on `system:playback_1`, the server already up), every engine
Zynthian launches, mod-host adding and removing a linked plugin 20 times, freewheel, transport and timebase through
the same C calls zynseq makes, USB hot-plug (`/sys/bus/usb/devices/<dev>/authorized` 0, 3 s, 1), live rate and
quantum changes, a second card, an ALSA application, network modules.

**How xruns are counted.** The benchmark's probe is a JACK client of its own that counts xrun callbacks; on jack2 it
also reads jackd's log and keeps the larger number. One server event can reach the probe as several callbacks (a
note in the row says when the two differ: e.g. "the probe counted 32, jackd logged 3 events"). So read the counts
with the **number of rows that had any xrun** beside them; both are in the tables.

## Wide pass, per cell (one repeat, no stress)

| rate / frames | device | ok rows | rows with xruns, jack2 / PW | xruns, jack2 / PW | of which H4 (jalv), jack2 / PW | rows where PW's DSP avg > jack2's | PW / jack2 DSP avg, per-row median | DSP max, median of rows, jack2 / PW |
|---|---|---|---|---|---|---|---|---|
| 48000 / 128 | card | 39 | 8 / 10 | 66 / 13 | 62 / 6 | 34 | 1.24 | 7.66 / 9.98 |
| 48000 / 256 | card | 39 | 2 / 1 | 34 / 1 | 34 / 1 | 27 | 1.09 | 6.64 / 6.62 |
| 96000 / 128 | dummy | 39 | 9 / 0 | 171 / 0 | 160 / 0 | 39 | 1.20 | 13.45 / 15.75 |
| 96000 / 256 | dummy | 39 | 6 / 0 | 56 / 0 | 0 / 0 | 32 | 1.14 | 13.18 / 13.78 |
| 192000 / 128 | dummy | 39 | 24 / 0 | 1927 / 0 | 676 / 0 | 30 | 1.16 | 22.95 / 28.00 |
| 192000 / 256 | dummy | 39 | 8 / 0 | 508 / 0 | 497 / 0 | 38 | 1.14 | 18.59 / 27.93 |

Read plainly: **on the card at 128 frames the two are even** (without jalv, jack2 had 4 xruns in 4 rows and PipeWire
7 in 6); jack2's larger total there is jalv with one process per plugin. On the dummy driver at 96 and 192 kHz
PipeWire had no xrun at all; jack2 had xruns in 47 of 156 rows, on every host. PipeWire's DSP load is higher in most rows, by a
median factor of 1.09 to 1.24.

Per host (medians over the host's rows in the cell; xruns summed):

| rate / frames | host | rows | DSP avg % jack2 / PW | PW / jack2 per row | xruns jack2 / PW |
|---|---|---|---|---|---|
| 48000 / 128 | H1 | 7 | 5.13 / 6.52 | 1.27 | 1 / 2 |
| 48000 / 128 | H2 | 19 | 6.88 / 7.49 | 1.23 | 2 / 2 |
| 48000 / 128 | H3 mod-host | 7 | 4.95 / 6.66 | 1.24 | 1 / 3 |
| 48000 / 128 | H4 jalv | 6 | 8.71 / 9.74 | 1.23 | 62 / 6 |
| 48000 / 256 | H1 | 7 | 5.18 / 4.65 | 1.12 | 0 / 0 |
| 48000 / 256 | H2 | 19 | 5.99 / 5.10 | 1.06 | 0 / 0 |
| 48000 / 256 | H3 mod-host | 7 | 5.07 / 4.61 | 1.08 | 0 / 0 |
| 48000 / 256 | H4 jalv | 6 | 6.93 / 6.75 | 0.94 | 34 / 1 |
| 96000 / 128 | H1 | 7 | 9.47 / 14.39 | 1.36 | 2 / 0 |
| 96000 / 128 | H2 | 19 | 11.18 / 12.67 | 1.14 | 2 / 0 |
| 96000 / 128 | H3 mod-host | 7 | 9.36 / 12.26 | 1.32 | 7 / 0 |
| 96000 / 128 | H4 jalv | 6 | 16.49 / 18.74 | 1.23 | 160 / 0 |
| 96000 / 256 | H1 | 7 | 10.47 / 8.92 | 1.10 | 10 / 0 |
| 96000 / 256 | H2 | 19 | 8.88 / 9.75 | 1.07 | 15 / 0 |
| 96000 / 256 | H3 mod-host | 7 | 11.48 / 9.05 | 1.16 | 31 / 0 |
| 96000 / 256 | H4 jalv | 6 | 13.25 / 15.56 | 1.19 | 0 / 0 |
| 192000 / 128 | H1 | 7 | 18.16 / 22.36 | 1.21 | 222 / 0 |
| 192000 / 128 | H2 | 19 | 25.59 / 25.30 | 1.13 | 909 / 0 |
| 192000 / 128 | H3 mod-host | 7 | 18.58 / 24.60 | 1.27 | 120 / 0 |
| 192000 / 128 | H4 jalv | 6 | 34.90 / 39.23 | 1.14 | 676 / 0 |
| 192000 / 256 | H1 | 7 | 16.05 / 18.10 | 1.13 | 8 / 0 |
| 192000 / 256 | H2 | 19 | 17.07 / 20.48 | 1.08 | 3 / 0 |
| 192000 / 256 | H3 mod-host | 7 | 15.79 / 21.21 | 1.41 | 0 / 0 |
| 192000 / 256 | H4 jalv | 6 | 26.50 / 32.80 | 1.29 | 497 / 0 |

The median of a column and the median of the per-row ratio can point different ways (48000/256: the column medians
are lower on PipeWire, yet PipeWire is higher in 27 of 39 rows); the per-row ratio is the like-for-like figure.

## Deep pass: Zynthian's setting, 48 kHz / 256 x3 on the card, 3 repeats

"verdict" is B>A or B<A only when the 3-repeat ranges do not overlap. Over the 22 ok rows: DSP load B>A 18, same 2,
B<A 2; PSS B<A 21, B>A 1; host CPU B>A 15, same 5, B<A 2. Xruns: 0 in every row on both stacks (a row holds the median of its 3 repeats, the higher middle for counts); in two
jack2 rows one repeat had a burst (cvp16 H2 individual: the probe counted 18, jackd logged 2 events; cvp16 H3
stressed: 14 and 1). Reported latency identical on both stacks in every row.

| scenario | host | mode | stress | DSP avg % jack2 / PW | verdict | DSP max % jack2 / PW | PSS MB jack2 / PW | verdict | host CPU % jack2 / PW | verdict |
|---|---|---|---|---|---|---|---|---|---|---|
| cvc16 | H2 | chain | busy4+mem256 | 6.75 / 7.00 | B>A | 7.22 / 8.40 | 54.3 / 40.1 | B<A | 6.90 / 6.99 | B>A |
| cvc16 | H2 | chain-add | busy4+mem256 | 7.33 / 7.05 | same | 8.40 / 9.44 | 52.4 / 28.9 | B<A | 7.44 / 6.99 | same |
| cvc16 | H2 | individual | busy4+mem256 | 9.13 / 10.88 | B>A | 10.84 / 17.60 | 141.9 / 80.0 | B<A | 10.70 / 11.71 | B>A |
| cvc16 | H3 mod-host | shared-process | busy4+mem256 | 8.09 / 9.42 | B>A | 9.23 / 11.59 | 78.4 / 75.0 | B<A | 8.36 / 9.54 | B>A |
| cvp16 | H2 | chain | busy4+mem256 | 6.94 / 7.23 | B>A | 7.46 / 8.24 | 60.2 / 48.2 | B<A | 7.09 / 7.18 | same |
| cvp16 | H2 | chain-add | busy4+mem256 | 6.94 / 7.17 | B>A | 7.36 / 7.41 | 59.1 / 35.6 | B<A | 6.99 / 7.27 | B>A |
| cvp16 | H2 | individual | busy4+mem256 | 9.54 / 10.87 | B>A | 11.25 / 13.72 | 166.9 / 106.5 | B<A | 10.89 / 11.89 | B>A |
| cvp16 | H3 mod-host | shared-process | busy4+mem256 | 8.35 / 9.74 | B>A | 9.96 / 10.07 | 77.2 / 75.8 | B<A | 8.53 / 9.90 | B>A |
| cvc16 | H2 | chain | none | 6.60 / 6.78 | B>A | 7.27 / 7.07 | 54.3 / 39.4 | B<A | 6.72 / 6.91 | same |
| cvc16 | H2 | chain-add | none | 6.56 / 7.88 | B>A | 6.86 / 8.67 | 53.3 / 28.2 | B<A | 6.72 / 7.72 | B>A |
| cvc16 | H2 | individual | none | 9.02 / 10.00 | B>A | 9.63 / 10.44 | 142.0 / 80.1 | B<A | 9.99 / 11.08 | B>A |
| cvc16 | H3 mod-host | shared-process | none | 7.77 / 11.76 | B>A | 9.07 / 13.26 | 78.4 / 75.0 | B<A | 7.72 / 11.90 | B>A |
| cvp16 | H2 | chain | none | 6.68 / 7.11 | B>A | 7.17 / 7.90 | 60.3 / 48.2 | B<A | 6.81 / 7.00 | B>A |
| cvp16 | H2 | chain-add | none | 6.65 / 7.22 | B>A | 6.92 / 9.52 | 59.1 / 35.7 | B<A | 6.82 / 7.00 | same |
| cvp16 | H2 | individual | none | 9.32 / 10.34 | B>A | 10.31 / 10.69 | 167.1 / 106.6 | B<A | 10.53 / 11.35 | B>A |
| cvp16 | H3 mod-host | shared-process | none | 7.91 / 9.35 | B>A | 8.50 / 14.86 | 77.2 / 75.8 | B<A | 7.90 / 8.72 | B>A |
| idle | H2 | - | none | 0.47 / 0.19 | B<A | 0.68 / 0.31 | 2.6 / 3.2 | B>A | 0.09 / 0.00 | same |
| idle | H3 mod-host | - | none | 0.67 / 0.64 | same | 0.83 / 0.68 | 50.8 / 26.9 | B<A | 0.45 / 0.27 | B<A |
| pedal7 | H2 | chain-add | none | 6.67 / 6.94 | B>A | 6.88 / 7.15 | 46.0 / 22.2 | B<A | 7.00 / 7.36 | B>A |
| pedal7 | H2 | individual | none | 10.00 / 8.31 | B<A | 10.75 / 8.68 | 119.0 / 56.6 | B<A | 11.17 / 8.72 | B<A |
| pedal7 | H2 | pool-add | none | 7.13 / 7.75 | B>A | 7.66 / 8.05 | 46.3 / 28.1 | B<A | 7.36 / 7.81 | B>A |
| pedal7 | H3 mod-host | shared-process | none | 7.22 / 7.96 | B>A | 7.99 / 11.21 | 62.3 / 46.3 | B<A | 7.09 / 7.63 | B>A |

On mod-host, Zynthian's default host, PipeWire's DSP load is +0.7 to +4.0 points (the +4.0 is cvc16 without
stress; with stress the same scenario is +1.3). Its DSP maximum is higher too (up to 14.86 against 8.50).

## Floor: the lowest buffer (48 kHz on the card, pedal7 on H2)

| frames | jack2 | PipeWire |
|---|---|---|
| 64 | runs; xruns 3 / 17 / 8 (chain-add / individual / pool-add); DSP avg 16.8 to 20.2 % | runs; xruns 1 / 0 / 0; DSP avg 22.4 to 28.6 % |
| 32 | does not start (jackd refuses 32 frames on the Mbox 2) | runs, but xruns 423 / 408 / 1: not held |

PipeWire buys the margin at 64 frames with DSP load: +5.6 to +10.1 points.

## A second harness: idle server and a guitar rack (dummy card, 48 kHz / 128)

A smaller harness that samples the DSP load every cycle, so it gives a p99 too (30 s per round, rounds alternating
A and B):

| case | stack | rounds | DSP mean % | DSP p99 % | DSP max % | xruns | server PSS | server CPU % |
|---|---|---|---|---|---|---|---|---|
| idle server | jack2 | 5 | 1.92 to 5.10 | 3.93 to 26.55 | 4.33 to 53.30 | 1 (one round) | 75.8 to 76.1 MB | 0.77 to 2.43 |
| idle server | PipeWire | 5 | 1.59 to 2.75 | 5.72 to 9.07 | 8.64 to 18.54 | 0 | 18.4 MB | 0.43 to 0.63 |
| 7-plugin guitar rack on mod-host | jack2 | 1 | 59.51 | 69.31 | 82.18 | 2 | 58.3 MB (+ engines 69.9 MB) | 1.43 |
| 7-plugin guitar rack on mod-host | PipeWire | 1 | 59.92 | 71.28 | 77.10 | 0 | 21.3 MB (+ engines 45.7 MB) | 1.07 |

The rack's output read -17.24 dBFS on both. A second PipeWire rack round failed to load and was not repeated; its
cause was not established, so the rack is one round each.

## Zynthian itself

| check | jack2 | PipeWire |
|---|---|---|
| Zynthian starts (UI, zynmixer, ZynMidiRouter, zynseq, zynsmf, audioplayer, audio2midi), journal errors | 3/3, 0 errors | 3/3, 0 errors |
| start to sound (service start to the main bus on `system:playback_1`) | 2731 / 2747 / 2778 ms | 2085 / 2097 / 2102 ms |
| zynautoconnect wires the main bus to the card | yes (70 connections) | yes (78 connections) |
| MIDI device slots | the Mbox MIDI is dev0 | without the zynautoconnect change: Midi Through dev0, f_midi dev1, Mbox dev2 (fixed by the second zynthian-ui PR) |
| engines with Zynthian's arguments: setBfree, fluidsynth, ZynAddSubFX, SooperLooper, mod-host, jalv, a2jmidid | all register and stop cleanly | all register and stop cleanly |
| mod-host: add a plugin, link it, remove it, x20 | 20/20 | 20/20 (on 1.4.2; the close double free was not triggered by this pattern, the opt-in still requires the fix) |
| freewheel | pass | pass (152 736 vs 87 953 cycles/s freewheeling; both far above real time) |
| transport + timebase, zynseq's C calls | pass | pass |
| transport through python JACK-Client 0.5.5 | pass | **fails**: the process aborts ("corrupted size vs. prev_size"); re-run on 1.6.12 it fails on **both** servers, a JACK-Client bug on 64-bit ARM (see [Measured since](#measured-since-on-pipewire-1612)) |
| JACK internal client (`jack_load`) | pass | **fails** (status 0x41): pipewire-jack has none; Zynthian calls none |
| `JACK_DEFAULT_SERVER` | honoured | ignored; Zynthian uses the default server |
| port names `system:playback_N` | yes | only with `jack.default-as-system = true` (the opt-in sets it) |
| USB interface pulled 3 s and put back, server running | `jack_lsp` hangs while unplugged, lists 0 ports after; jackd alive and silent, so `Restart=always` never fires; needs a restart | ports back in 881 / 849 ms (by hand, then scripted), a -20 dBFS tone read back at -20.0 dBFS, the JACK client never shut down |
| buffer size changed live | pass (`jack_bufsize`) | pass |
| rate changed live (48 to 96 kHz and back) | not possible | pass, the client got each callback |
| a second card in the graph | needs `alsa_out` / `zita-j2a` | pass, two clocks rate-matched (USB card drives, dummy card follows), tone read back at -20.0 dBFS; **not** at a different rate (an `audio.rate = 96000` rule did not take) |
| an ALSA program beside Zynthian | - | pass: `aplay -D pipewire` read in the JACK graph at its sent level |
| filter-chain node (biquad) on the output | - | **not shown** on 1.4.2: the node loads and is linked, but passed silence even as a plain copy; **shown working on 1.6.12** (see [Measured since](#measured-since-on-pipewire-1612)) |
| network modules (rtp, roc, avb, netjack2, vban, raop, zeroconf) | - | load and run, except rtp-source (needs a real address); no stream was sent |
| MIDI 2.0 (UMP) | - | PipeWire's MIDI ports carry UMP; Zynthian's ports are MIDI 1.0, so it gets MIDI 1.0 |
| Bluetooth | - | **not tested** (no paired A2DP sink or BLE-MIDI controller) |

The forum threads reported that the UI, ZynMidiRouter and mod-host break under pw-jack. On trixie with PipeWire 1.4.2
they work; what those threads hit is most likely the port names (`jack.default-as-system`) and pre-1.0 PipeWire.

## Measured since, on PipeWire 1.6.12

The same Pi 5, now with a USB Audio CODEC (TI PCM2902, `hw:CODEC`) in place of the Mbox 2, PipeWire 1.6.12
(rebuilt for trixie by `scripts/recipes/install_pipewire-jack.sh`) and WirePlumber 0.5.8, jack2 1.9.22. PipeWire
was switched on and off with `zynthian_pipewire.sh enable` / `disable` as in zynthian/zynthian-sys#250 (head
8edee07), Zynthian running.

### The headline rows again, on the current card

Same method and scripts as above (`tools/ab/bench-ab.sh` with `CARD=hw:CODEC PERIODS=3`, the same benchmark, its
`wide` pass at 48 kHz on the card and its `deep` pass), Zynthian and jack2.service stopped. The CODEC goes no higher
than 48 kHz (16 bit), so there is no card row at 96 or 192 kHz. Raw: [pipewire-ab-codec.csv](pipewire-ab-codec.csv).
`pedal7` did not run on either server this time (its tuner plugin, x42 Instrument Tuner, is no longer installed), so
there are 33 ok rows per cell in the wide pass (39 before) and 18 in the deep pass (22 before).

| | jack2 | PipeWire |
|---|---|---|
| Xruns at Zynthian's setting (48 kHz, 256 x3, on the card), deep pass, 18 rows x 3 repeats, with and without stress | 0 | 0 |
| Xruns at 48 kHz / 256, wide pass (33 rows): rows with xruns, xruns | 4 rows, 84 | 2 rows, 2 |
| Xruns at 48 kHz / 128, wide pass (33 rows): rows with xruns, xruns | 5 rows, 309 | 9 rows, 18 |
| of which H4 (jalv, one process per plugin), 48 kHz / 128 | 285 | 9 |
| DSP load, deep pass: rows where PipeWire is higher past the repeat spread | | 13 of 18 (5 the same) |
| DSP load, wide pass: PipeWire / jack2 per row, median (128; 256) | | 1.22; 1.06 |
| PSS, deep pass | | lower in 15 of 18 rows (3 the same) |
| Reported latency, deep pass | 288 or 360 frames where the host reports it | the same in every row |

The Mbox 2 rows read the same way: nothing to choose at Zynthian's setting, jack2's larger counts at 128 frames
mostly jalv's, PipeWire's DSP load a little higher.

### An EQ inside PipeWire, on the output

A filter-chain with one `bq_peaking` band (+6 dB at 1 kHz, Q 1, stereo) between a sink and the card
([tools/ab/eq-filter-chain.conf](../tools/ab/eq-filter-chain.conf)), run as its own PipeWire process beside
Zynthian's, at 48 kHz / 256 x3. [tools/ab/eq-measure.py](../tools/ab/eq-measure.py) plays a -30 dBFS tone from one
JACK client into the filter and records, from a second JACK client, the filter's output ports and the card's monitor
ports (one client doing both would close a cycle in the graph, and PipeWire then never runs it). Raw:
[pipewire-eq.csv](pipewire-eq.csv).

| Hz | the band's curve (RBJ, computed) | filter output, L / R | card monitor, L / R | the card without the filter |
|---|---|---|---|---|
| 50 | +0.02 | +0.02 / +0.02 | +0.02 / +0.02 | +0.01 |
| 100 | +0.07 | +0.06 / +0.06 | +0.06 / +0.06 | -0.01 |
| 200 | +0.27 | +0.27 / +0.27 | +0.27 / +0.27 | 0.00 |
| 500 | +1.88 | +1.88 / +1.88 | +1.88 / +1.88 | 0.00 |
| 700 | +3.88 | +3.88 / +3.88 | +3.88 / +3.88 | 0.00 |
| 1000 | +6.00 | +6.00 / +6.00 | +6.00 / +6.00 | 0.00 |
| 1400 | +4.03 | +4.03 / +4.03 | +4.03 / +4.03 | 0.00 |
| 2000 | +1.87 | +1.87 / +1.87 | +1.87 / +1.87 | 0.00 |
| 5000 | +0.25 | +0.25 / +0.25 | +0.25 / +0.25 | 0.00 |
| 10000 | +0.05 | +0.05 / +0.05 | +0.05 / +0.05 | 0.00 |

Load, a 1 kHz tone at -30 dBFS for 60 s per round, the server's DSP load sampled every 100 ms, rounds alternating:

| round | with the filter: DSP avg / p99 / max %, xruns | without it (tone straight to the card) |
|---|---|---|
| 1 | 4.26 / 6.56 / 13.39, 0 | 2.18 / 3.67 / 4.41, 0 |
| 2 | 2.50 / 3.65 / 4.43, 0 | 2.18 / 3.25 / 4.26, 0 |
| 3 | 2.52 / 3.93 / 5.02, 0 | 2.78 / 4.34 / 5.64, 0 |

The filter's process: 0.3 % CPU, 9.6 MB RSS. The first round's higher figures came right after the frequency sweep;
rounds 2 and 3 are within the spread of the rounds without it.

### Transport from Python's JACK-Client: a JACK-Client bug on 64-bit ARM, both servers

`ab-probe.py transport` (unchanged since the A/B), 3 runs per server:

| | jack2 1.9.22 (`1.9.22~dfsg-4+omx1`) | pipewire-jack 1.6.12 |
|---|---|---|
| `Client.transport_query()` | fails 3/3: `AssertionError` in JACK-Client's `position2dict` (`unique_1 == unique_2`), exit 1 | fails 3/3: the same assertion, then glibc aborts ("corrupted size vs. prev_size"), exit 134 |
| the same call from C ([tools/ab/position-size.c](../tools/ab/position-size.c)) | 144 bytes written, `unique_1 == unique_2` | 144 bytes written, `unique_1 == unique_2` |
| `transport_start` / `transport_state` / `transport_locate` / `transport_stop` from JACK-Client | pass, 3/3 | pass, 3/3 |

Why: jack2's `systemdeps.h` leaves `jack_position_t` unpacked on `__arm__`/`__aarch64__` (144 bytes, `unique_2` at
offset 136), and both libjacks write that whole struct. JACK-Client 0.5.5 declares it packed and without
`tick_double` (136 bytes, `unique_2` at 128), so it reads `unique_2` from the padding and libjack writes 8 bytes past
its buffer: on jack2 the assertion fires first, on PipeWire glibc also catches the overwritten heap. Reported
upstream as spatialaudio/jackclient-python#170 (open; 0.5.6 and 0.5.7 declare the struct the same way). It is not
pipewire-jack's and not Zynthian's: Zynthian calls transport only from C (zynseq, zynsmf), and its tests call
JACK-Client's start, stop, state and timebase callback, none of which passes a position buffer. The A/B's "pass" on
jack2 was not reproduced on this Pi today.

### Fixed since, measured under the PipeWire option

- **a2jmidid and PipeWire both bridged ALSA MIDI**: a kernel MIDI port (snd-virmidi) had two JACK ports, zynautoconnect
  wired both to ZynMidiRouter, and one note sent arrived twice. `enable` now keeps a2jmidid from starting while
  jack2.service runs PipeWire (zynthian/zynthian-sys#250, 8edee07): one copy, one note.
- **Port aliases lost**: pipewire-jack keeps no aliases on another client's ports, so zynautoconnect's own were lost
  at every poll and it re-ran its MIDI wiring 29.5 times a minute, Zynthian's main process at 8.3 % CPU. It now keeps
  them by port uuid (zynthian/zynthian-ui#638): 0 re-runs in 120 s, 4.5 % CPU (jack2: 0, 3.8 %).
- **Port names**: of the 14 places in Zynthian that read a port's name, 4 read a different name under PipeWire.
  zynautoconnect (zynthian/zynthian-ui#638, 86a80128 and 144c209a) and webconf's MIDI devices page
  (zynthian/zynthian-webconf#222) now read the names jack2 gives.

## Pros and cons

For PipeWire:

- **A USB interface can be unplugged and plugged back** without losing the session: the one result here that changes
  what a user can do on stage. jack2 needs a restart of its service, and nothing restarts it on its own.
- **Headroom at small buffers and high rates**: 64 frames held on the card where jack2 had xruns in every row, and
  no xrun at all on the dummy driver at 96 and 192 kHz, where jack2 had them in 47 of 156 rows.
- **Faster start** (about 0.65 s) and **less memory** (the idle server 76 to 18 MB; lower PSS in 21 of 22 loaded
  rows).
- **A wider graph**: a second card, ALSA programs, live rate changes, network audio, and the path to Bluetooth and
  MIDI 2.0, none of which jack2 offers without extra bridges.
- Opt-in and reversible: jack2 stays the default, and `disable` gives `/etc` back as it was.

Against:

- **DSP load is higher on most chains**: at Zynthian's setting, in 18 of 22 rows past the repeat spread, mostly by
  0.2 to 1.5 points, +4.0 in the worst row (mod-host, 16 effects); on the dummy driver a per-row factor of 1.14 to
  1.20; at 64 frames +5.6 to +10.1 points.
- **At Zynthian's own setting there is nothing to win on xruns**: both stacks had none at 48 kHz / 256 on the card,
  and at 128 frames on the card they were even outside jalv.
- **pipewire-jack on trixie needs a rebuild** (the `jack_client_close` fix, upstream 1.6.10) until the distribution
  ships 1.6.10 or later. The opt-in refuses without it and ships the recipe.
- **JACK features missing in pipewire-jack**: internal clients and named servers. Zynthian uses neither today;
  third-party scripts might. (Python JACK-Client's transport query fails on jack2 too on a Pi: see below.)
- **Found and not fixed**: a second card's own rate rule did not take. (The filter-chain that passed silence on 1.4.2
  works on 1.6.12.)
- **WirePlumber is a second daemon** to configure and to keep from grabbing other cards (the opt-in disables every
  card but the one in `JACKD_OPTIONS`).

## What was not proven

- **Two cards, one rate.** The card results are an Mbox 2 at 48 kHz, re-measured on a USB Audio CODEC at 48 kHz. **96 and 192 kHz were measured on the dummy
  driver only**: that compares two timers, not two drivers of a real interface. No other interface was tested.
- **No loopback latency.** Latency is what each server reports, not a measured round trip: that needs a cable from
  the card's output to its input, and someone to plug it.
- **Bluetooth not tested**, neither A2DP nor BLE-MIDI: that needs a paired Bluetooth speaker or a BLE-MIDI
  controller beside the Pi.
- **One device, one night.** One Pi 5; the wide pass is one repeat per row and no stress; only the deep pass has
  repeats and stress.
- **Xrun counts are not symmetric**: on jack2 the count is the larger of the probe's callbacks and jackd's log; on
  PipeWire the probe's callbacks. The rows-with-xruns column is the safer read.
- **The jack_client_close crash was not reproduced** on 1.4.2 with mod-host's add/remove pattern; the fix is
  required on PipeWire upstream's word (issue 5455) and the rebuilt package's own clean close, not on a crash seen
  here.
- **The opt-in script was not on the Pi for these runs**: the benchmark configured PipeWire the same way by hand
  (rate, quantum, periods, one card, pro-audio, `jack.default-as-system`). The script itself was tested in a
  debian:trixie container with systemd and its own checks.
- **No long soak**: the longest single run was about 10 minutes per cell.

## Proposal

Keep jack2 the default. Ship PipeWire as an opt-in, through the four small pull requests listed in
[pipewire.md](pipewire.md#what-the-option-needs), with this page as the record. Revisit the default only after: the
opt-in has run on users' devices with no regression report; the deep pass is repeated on a card that runs 96 and
192 kHz itself; and the DSP-load gap at 48 kHz / 256 is within the spread on a PipeWire release that carries the
close fix.

## The CSV

`pipewire-ab.csv`, one line per row: `pass` (wide, deep, floor), `scenario`, `host`, `mode`, `rate`,
`frames`, `periods` (empty on the dummy driver), `stress`, `device`, and per stack (`A_` jack2, `B_` PipeWire):
`status`, `dsp_avg`, `dsp_max`, `xruns`, `pss_mb`, `cpu_pct`, `latency_frames` (the last three in the deep pass), and
the deep pass's verdicts `dsp_real`, `pss_real`, `cpu_real`, and the row's notes. Deep rows carry the median of the 3
repeats. `unsupported` rows are Pianoteq (not installed) and jalv with no plugin (`idle` on H4).

## Re-running it

On the Pi, as root: install `pipewire pipewire-jack wireplumber` beside jack2 (nothing is replaced), configure them as
the opt-in does, and run the plugin benchmark with `--stack jack2` and then `--stack pipewire` per cell, at the
passes above. Each run writes one JSON document per stack; comparing the two gives the lines of the CSV. H1 and H2
are that benchmark's own hosts, H3 and H4 Zynthian's mod-host and jalv. The benchmark's scripts, the comparison and the
Zynthian checks are not in this pull request.

On another card, the same A/B in one command: `tools/ab/card-run.sh BENCH OUT [CARD]` runs the benchmark at 48, 96
and 192 kHz x 128 and 256 frames on the card (`bench-ab.sh rates`), the round trip through a loop cable from output 1
to input 1 with `jack_iodelay` (`ab-latency.sh`), and Zynthian's start to sound (`ab-features.sh zynthian` with
`CARD`), then puts the Pi back as it found it.
