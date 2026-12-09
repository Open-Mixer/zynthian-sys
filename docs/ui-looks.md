# The UI looks: generated from omx-panel's skins

A look is one file in `config/ui-looks/`, named after its skin: `stock.sh`, `vintage.sh`. It sets the
`ZYNTHIAN_UI_*` variables zynthian-ui reads when it starts: the sixteen colours, the font, the main menu grid's six
colours, `ZYNTHIAN_UI_LOOK` (how the controllers are drawn: `stock` is upstream's arc, `vintage` the Tk drawing) and,
for a look that draws `vintage`, the drawing's seven colours and its 42 geometry tokens (the knob's tick ring, rim,
shade, knurl, cap and pointer, the pickup marker, the switch's pill, the selector's strip, the display's glass, the
selection frame). After those, from omx-panel 0.17.6, a look carries the style each control kind wears, one
`ZYNTHIAN_UI_STYLE_<KIND>` line per kind (`ZYNTHIAN_UI_STYLE_KNOB="metal"`). `sbin/omx-ui-look.sh` writes a look into
`zynthian_envars.sh`.

**These files are generated, never edited by hand** (the owner, 2026-11-28: Zynthian's look is configurable like a
skin, one skin definition, everything generated from it). The source of each is a skin file in omx-panel,
`skins/<skin id>/tk.json`; omx-panel declares every token it may carry, with its type, unit and range, in
`schema/tk-skin.json`, and renders the file with `omx-panel skin --library tk <skin id>` (omx-panel
`docs/looks-widget-library-and-skin.md`, section 11). The rendering's header says so and carries its pin, the sha-256
of its `KEY=value` lines, which the generator computes.

Two checks hold them:

- `tests/ui-looks-check.sh` (no omx-panel needed): each look names itself, says it is generated from its own skin,
  and its pin recomputes from its lines; `stock.sh` is zynthian-ui's own defaults; applying a look with
  `omx-ui-look.sh` writes it whole.
- `tests/ui-looks-generated-check.sh` (omx-panel needed: the installed `omx-panel`, or `OMX_PANEL` naming the command):
  every file is byte for byte what the generator prints for its skin, every skin omx-panel ships has its file and
  every file its skin. A hand edit is red, and so is a skin changed in omx-panel and not generated here again.

## What a look changes: stock, vintage and a new skin

The same page under three looks: omx-strip's Gate page (a switch and three knobs) at 480x320, knobs at the corners.
`stock` is upstream's arc; `vintage` and the brass skin both select the Tk drawing (`ZYNTHIAN_UI_LOOK=vintage`,
zynthian-ui#114), and every proportion of it is a token of the look (zynthian-ui#155), so the two differ only by the
values of their skin files:

| stock (`stock.sh`) | vintage (`vintage.sh`) | brass (omx-panel's example skin) |
|---|---|---|
| ![stock](ui-looks/gate-480x320-stock.png) | ![vintage](ui-looks/gate-480x320-vintage.png) | ![brass](ui-looks/gate-480x320-brass.png) |

What brass changes against vintage, all in its one `tk.json`: the colours (warm wood for the panels, cream text,
a cyan selection instead of orange, brass knob faces and switch thumbs, a dark pointer), the font (`Jura` for
`Inter`), and the geometry: the knob turns over 300 degrees instead of 270 with 7 ticks instead of 11, wider ticks
(0.03 of the diameter), a narrower rim (0.76) and cap (0.6), 12 knurl lines instead of 24, a deeper shade (drop 0.04,
alpha 180), a longer, wider pointer, a shorter switch pill (1.6 heights long), a squarer selector strip and a 3 px
selection frame. Nothing else is written anywhere.

A choice and a switch (omx-eq8's band 1: on, its type, frequency and Q), and omx-comp's Comp page at 800x480:

| | vintage | brass |
|---|---|---|
| omx-eq8, Band 1 | ![vintage](ui-looks/eq8-band1-480x320-vintage.png) | ![brass](ui-looks/eq8-band1-480x320-brass.png) |
| omx-comp, Comp | ![vintage](ui-looks/comp-800x480-vintage.png) | ![brass](ui-looks/comp-800x480-brass.png) |

On a V5 (every controller on the right, the V5's own layout):

| vintage | brass |
|---|---|
| ![vintage, V5](ui-looks/gate-800x480-z2-vintage.png) | ![brass, V5](ui-looks/gate-800x480-z2-brass.png) |

The controllers and the lists take the look; the plugin's panel (omx-comp's and omx-eq8's, in the middle) is still
drawn by omx-panel's renderer in its own skin until zynthian-ui#93's stage 2 draws it in Tk.

## Making a new look

1. **One skin file, in omx-panel.** Copy `skins/vintage/` to `skins/<id>/` (a word: `a-z`, `0-9`, `-`), set `skin`
   to `<id>` and `title` to the line the web configurator lists it by, and change the values. Every token the
   declaration names for the drawing the skin selects must be there, and no other; a missing token, an unknown one, a
   value off its type or range is refused by its name: `omx-panel skin --library tk skins/<id>` says which.
   omx-panel's `examples/house-skins/brass/tk.json` is a worked example (seven ticks over 300 degrees, a brass cap):
   the pictures above are it. It is an example, not a shipped skin, so it has no file here (the generated check
   holds this directory to the skins omx-panel ships); copy it under omx-panel's `skins/` to ship it.
2. **Generate it here**, from that omx-panel:

   ```
   OMX_PANEL="node <omx-panel checkout>/bin/omx-panel.mjs" tests/ui-looks-generated-check.sh --write
   tests/ui-looks-generated-check.sh   # the same OMX_PANEL: every file equal, every skin a file
   ```

   `--write` writes `config/ui-looks/<id>.sh` for every skin that omx-panel ships with a `tk` file, and names any file
   here whose skin is gone (remove it with `git rm`). Commit the files it wrote.
   **Look at it before shipping it**, without a device: render the preset to a file and take the control screens
   with it, in zynthian-ui's capture tool (zynthian-ui `tools/shots/README.md`; the look's drawing is `vintage`, so
   the pictures are named `vintage`):

   ```
   omx-panel skin --library tk <omx-panel checkout>/skins/<id> > /tmp/<id>.sh
   tools/shots/capture.sh --preset /tmp/<id>.sh --looks vintage --plugins "strip comp eq8" --wirings "V4 V5" --out /tmp/<id>
   ```

   The brass pictures here were taken that way.
3. **Select it.** On the device, `sbin/omx-ui-look.sh <id>` writes every key of the look into `zynthian_envars.sh`
   (`--keep-changed` leaves a colour set by hand); the UI reads it at its next start. The web configurator's UI page
   lists every look by its title under "Colour preset", read from this directory.

   Today the web configurator's preset carries only the sixteen colours and the font
   (zynthian-webconf `lib/ui_looks.py`, `LOOK_KEYS`): the grid's colours, `ZYNTHIAN_UI_LOOK`, the drawing's colours
   and its geometry are not written by it. Until it carries every key of the file, a look is applied whole by
   `omx-ui-look.sh`.

   A look that gains tokens (the 42 geometry tokens of 2026-11-28) is not completed on a device that picked it
   before: the owner ruled out look completion (zynthian-sys 219ba30). Such a device is re-picked once
   (`omx-ui-look.sh vintage`); until then zynthian-ui names every token the preset lacks in its log and draws the
   controllers stock.

## How the pictures were taken

2026-11-29, by zynthian-ui's `tools/shots/capture.sh` (zynthian-ui#166) over zynthian-ui `openmixer` 12f18f8e (the Tk
controller of #114, its geometry from the look of #155), in debian trixie with omx-panel 0.17.4 (staging),
plugin-hostd 0.22.4, omx-clap-host 0.36.0 and omx-plugins 0.22.4 (the whole package list, with the overlay debs, is
zynthian-ui `docs/openmixer-panels-on-zynthian.md`, "How the pictures are made"). stock and vintage are this directory's
`stock.sh` and `vintage.sh` (zynthian-sys `openmixer` c4ea15e, generated, #51); brass is omx-panel's
`examples/house-skins/brass/tk.json` as omx-panel's `devel` branch has it (76c5314, the 0.17.4 source; the package
installs no examples), rendered by the omx-panel 0.17.4 installed in the same image (`omx-panel skin --library tk`).
Real Tk on Xvfb; every value set through the engine and read back from plugin-hostd.
