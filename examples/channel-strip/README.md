# A channel strip, hosted in plugin-hostd

The console's channel strip as one Zynthian chain: omx-strip (omx-plugins, GPL-3.0), run by plugin-hostd. One
snapshot:

- `004-Channel strip (omx-strip).zss`: one audio chain from audio input 1, `Channel strip`, one processor:

  ```
  audio input 1 -> omx strip (input > filters > gate > EQ > comp) -> mixer
  ```

  Set for a voice: the high-pass at 100 Hz, the gate opening at -50 dB and closing by 30 dB, the EQ cutting 3 dB
  of mud at 300 Hz, adding 2 dB of presence at 3 kHz and a 1.5 dB high shelf at 10 kHz, and the compressor at
  -20 dB, 3:1, 10 ms attack, 150 ms release, 3 dB makeup. Every other control is at its default.

The processor is `PH/clap:/usr/lib/clap/omx-strip.clap#org.openmixer.strip`: the CLAP build of omx-strip, as
plugin-hostd's catalogue names it. Its controllers in the snapshot are the plugin's parameter numbers (`41` is the
compressor's threshold).

## What it needs

- OpenMixer on the Zynthian (`scripts/recipes/install_openmixer.sh`) and the omx-plugins package
  (`omx-plugins-clap`), which installs `/usr/lib/clap/omx-strip.clap`.
- The plugin qualified, as every plugin plugin-hostd runs under Zynthian's settings (`require_pins 1`): the
  qualification sync does it for a newly installed package.
- The snapshot in a bank: copy it into `/zynthian/zynthian-my-data/snapshots/001-OpenMixer examples/` (the install
  recipe of the guitar rack example, zynthian-sys#42, copies every `examples/*/NNN-*.zss` there once). Then
  Snapshots -> `001-OpenMixer examples` -> `004-Channel strip (omx-strip)`.

## The control groups, page by page

omx-strip has no curve or meter, so Zynthian shows it as controller pages: the list of pages on the left, the four
controls of the selected page on the knobs. These pictures are the snapshot loaded (480x320, the stock look), taken
with zynthian-ui's `tools/panel_screens.py`; every value shown was read back from plugin-hostd after the snapshot's
values were set.

![The page list](images/omx-strip-480x320-stock-home.png)

| Page | Controls | What the group does | |
|---|---|---|---|
| Easy | Trim, HPF Freq, HPF Slope, LPF Freq | The quick setup, the plugin's own Easy page: the input trim, the high-pass frequency and slope, the low-pass frequency. Here the high-pass at 100 Hz. | ![Easy](images/omx-strip-480x320-stock-00-easy.png) |
| Input | Input | The input stage on or off; its trim is on the Easy page. | |
| Filters | Filters, HPF, LPF, LPF Slope | The high-pass and low-pass filters: the block on, each filter on, the slopes (12 or 24 dB/oct). Here the high-pass is on at 100 Hz. | ![Filters](images/omx-strip-480x320-stock-02-filters.png) |
| Gate, Gate 2/3, Gate 3/3 | Gate, Threshold, Ratio, Range; Attack, Release, Knee Start, Knee End; Hold, Hysteresis | The noise gate: where it opens, how hard and how far it closes, how fast, its soft knee, how long it holds open and the gap between opening and closing. Here on, at -50 dB, closing by 30 dB. | ![Gate](images/omx-strip-480x320-stock-03-gate.png) ![Gate 2/3](images/omx-strip-480x320-stock-04-gate-2-3.png) |
| EQ: EQ 1, EQ: EQ 1 2/2 | EQ, EQ Bands, Type, Freq; Gain, Q, on | The EQ on and how many bands it has (1 to 32, four at first), then band 1: its shape (Bell, Low Shelf, High Shelf, ...), frequency, gain, width and on. Band 1 is off here. | ![EQ: EQ 1](images/omx-strip-480x320-stock-06-eq-eq-1.png) ![EQ: EQ 1 2/2](images/omx-strip-480x320-stock-07-eq-eq-1-2-2.png) |
| EQ: EQ 2 .. EQ: EQ 4 (each with a 2/2) | Type, Freq, Gain, Q; on | Bands 2 to 4: here a Bell at 300 Hz, -3 dB, Q 1.2; a Bell at 3 kHz, +2 dB; a High Shelf at 10 kHz, +1.5 dB. A band past `EQ Bands` has no page. | ![EQ: EQ 2](images/omx-strip-480x320-stock-08-eq-eq-2.png) ![EQ: EQ 3](images/omx-strip-480x320-stock-10-eq-eq-3.png) ![EQ: EQ 4](images/omx-strip-480x320-stock-12-eq-eq-4.png) |
| Comp, Comp 2/3, Comp 3/3 | Comp, Threshold, Ratio, Knee; Attack, Release, Makeup, Kind; Mix, Detector Oversampling | The compressor: where and how hard it works, its knee, how fast, the gain it gives back, Compressor or Limiter, the dry/wet mix, the detector's oversampling. Here on, -20 dB, 3:1, 10 ms, 150 ms, +3 dB. | ![Comp](images/omx-strip-480x320-stock-14-comp.png) ![Comp 2/3](images/omx-strip-480x320-stock-15-comp-2-3.png) |
| Order | Order | The order the five stages run in: 0 is the console's own, input > filters > gate > EQ > comp; 1 to 119 every other order. | ![Order](images/omx-strip-480x320-stock-17-order.png) |

On a V5 (800x480) every controller is on the right (the V5's own layout, Auto) and the page list fills the left;
with the vintage look the controllers are the Tk drawing of zynthian-sys's generated `config/ui-looks/vintage.sh`
([docs/ui-looks.md](../../docs/ui-looks.md)):

| | |
|---|---|
| ![The page list on a V5](images/omx-strip-800x480-z2-stock-home.png) | ![Gate on a V5, vintage look](images/omx-strip-800x480-z2-vintage-03-gate.png) |

The pages of every omx plugin, how they are cut and named, and the plugins that show a curve, meters or a bar
group, are in zynthian-ui's `docs/openmixer-panels-on-zynthian.md`.

## How these pictures were taken

Taken again 2026-11-29 with zynthian-ui's one-command capture tool, `tools/shots/capture.sh --snapshot
"examples/channel-strip/004-Channel strip (omx-strip).zss"` (zynthian-ui#166), over zynthian-ui `openmixer` 12f18f8e:
the snapshot loaded into a real plugin-hostd and every value read back. The image is debian trixie with the OpenMixer
staging and devel channels: omx-panel 0.17.4 (staging), plugin-hostd 0.22.4, omx-clap-host 0.36.0 and omx-plugins
0.22.4 (an overlay of its debs: no channel carries `omx-plugins-clap` for amd64 yet); the image's whole package list,
overlay included, is zynthian-ui `docs/openmixer-panels-on-zynthian.md`, "How the pictures are made". The same run
took 480x320 and 800x480, stock and vintage, knobs at the corners (`V4`) and on the right (`V5`).
