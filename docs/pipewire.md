# PipeWire (opt-in)

Zynthian runs on jack2, and **jack2 stays the default**. This fork can run PipeWire in jack2's place instead, with
one command and back with another. Nothing changes until you run `enable`. Whether PipeWire ever becomes the
default is a separate decision, and it is not made here.

## What it is

`sbin/zynthian_pipewire.sh enable` makes jack2.service start PipeWire (with WirePlumber) instead of jackd. Every
JACK client then loads pipewire-jack's libjack, so Zynthian, mod-host, a2jmidid and the engines run on PipeWire
unchanged. Every unit that needs jack2.service keeps working, because the unit name stays the same.

- **Settings come from `JACKD_OPTIONS`**, the setting webconf's audio page edits. Its priority (`-P`), card
  (`-d hw:CARD`), rate (`-r`), period (`-p`) and periods (`-n`) become PipeWire's at every start of jack2.service.
  PipeWire runs at that rate and quantum, on that card alone (pro-audio profile, never suspended). Every other card
  is disabled.
- **Port names stay jack2's**: `system:capture_N` and `system:playback_N` (`jack.default-as-system`), the names
  zynautoconnect wires.
- **zynautoconnect knows PipeWire** (zynthian-ui, fork `openmixer` branch). With no jackd running, it reads the
  audio card from `pw-dump`: the default ALSA sink's card, else the first. pipewire-jack names ALSA MIDI ports
  `Midi-Bridge:*`, and zynautoconnect skips Midi Through and recognises the USB gadget (`f_midi`) there, as it
  does under jack2. So the MIDI device slots and their ids are the same on both servers.
- A login session's own PipeWire units are masked, so a desktop session cannot take the card from Zynthian.

## Enable, check, disable

As root:

```
apt-get install --no-install-recommends pipewire pipewire-jack wireplumber
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh jack-fix || /zynthian/zynthian-sys/scripts/recipes/install_pipewire-jack.sh
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh enable
systemctl restart jack2 zynthian
```

`zynthian_pipewire.sh status` prints `pipewire` or `jack2`. `zynthian_pipewire.sh config` writes PipeWire's
configuration from `JACKD_OPTIONS` again; jack2.service runs it before every start anyway.

Back to jack2:

```
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh disable
systemctl restart jack2 zynthian
```

`disable` removes every file `enable` wrote and unmasks the login units, so jack2.service is jackd again. The
packages stay installed. pipewire-jack's libjack lives in its own directory and is only used while the option is
on.

## What it refuses, and why

`enable` writes nothing and exits non-zero when:

- **pipewire, pipewire-jack or wireplumber is not installed.** It prints the `apt-get` line above.
- **pipewire-jack lacks the `jack_client_close` fix.** Since PipeWire 1.3.81, closing a JACK client frees its
  ports' memory maps twice (PipeWire issue 5455). A client that closes with linked ports can crash, and mod-host
  does exactly that every time it removes a plugin. Upstream fixed it in commit 3aa4cf18f, first released in 1.6.10.
  Debian trixie and Raspberry Pi OS ship 1.4.2. `scripts/recipes/install_pipewire-jack.sh` rebuilds the installed
  PipeWire source package with that commit as `<version>+zynthian1` and installs it. It needs the archive's
  `deb-src` line and does nothing if the fix is already there. `zynthian_pipewire.sh jack-fix` accepts upstream
  1.6.10 or later, or a build whose changelog names the fix.
- **pipewire-jack's libjack is not found** (`/usr/lib/*/pipewire-0.3/jack/libjack.so.0`).
- **the card does not have the rate in `JACKD_OPTIONS` (`-r`).** `config` asks the card for its rates
  (`aplay --dump-hw-params`) and refuses a rate outside them, so jack2.service fails at start and the journal says
  what the card has, as jackd does. Without this PipeWire starts, reports the forced rate to JACK clients and runs
  the card, and the graph, at another. A card that cannot be asked (busy, no `aplay`) is taken as before.

If the card named in `JACKD_OPTIONS` does not exist, `config` warns and PipeWire starts without a device (jackd would
not start at all).

## jack2 and PipeWire, measured

Both servers ran on the same Raspberry Pi 5 (4 GB, Zynthian on Debian trixie, PipeWire 1.4.2, jack2 1.9.22),
through plugin-hostd's benchmark and Zynthian itself. The card is an Avid Mbox 2 (USB, 48 kHz only), so 96 and
192 kHz were run on the dummy driver: there the comparison is two timer drivers, not a card.

| | jack2 | PipeWire |
|---|---|---|
| Xruns at 48 kHz, 256 frames x3, on the card (Zynthian's setting; 22 rows, 3 repeats, with and without CPU stress) | 0 | 0 |
| Xruns at 48 kHz, 128 frames, on the card (39 rows) | 66 | 13 |
| Xruns at 96 kHz, 128 frames, dummy driver only (39 rows) | 171 | 0 |
| Xruns at 192 kHz, 128 frames, dummy driver only (39 rows) | 1927 | 0 |
| Zynthian start to sound (service start to the main bus on the card, 3 runs each) | 2.73 to 2.78 s | 2.09 to 2.10 s |
| USB interface unplugged and plugged back, server running | the server stays up but answers no client; needs a restart (`Restart=always` never fires) | ports back 849 to 881 ms after replug, a test tone through at full level, no client lost |
| Memory (PSS), 48 kHz/256 rows; idle server | e.g. 167 MB; idle 76 MB | lower in 21 of 22 rows (e.g. 107 MB); idle 18 MB |
| DSP load, 48 kHz/256 rows | e.g. 6.6 to 10.0 % | slightly higher in 18 of 22 rows, mostly by 0.2 to 1.5 points (one row +4.0) |
| Reported latency, benchmark rows | same | same |

Zynthian itself ran the same on both: the UI and its JACK clients start with no journal errors, zynautoconnect
wires the main bus and the MIDI devices, and setBfree, FluidSynth, ZynAddSubFX, SooperLooper, mod-host, jalv and
a2jmidid start and stop cleanly. mod-host added and removed plugins 20 times with linked ports on both. Freewheel and
zynseq's transport and timebase work on both.

PipeWire also brings what jack2 cannot do on its own: rate and quantum changes without a restart, a second card in
the same graph, ordinary ALSA programs in the graph, its network-audio modules, and MIDI 2.0 (UMP) on the wire.
Zynthian's MIDI ports are still MIDI 1.0, so Zynthian does not use MIDI 2.0 yet.

The harness, the raw results and the full write-up are on zynthian-sys pull request #68 (`tools/ab/`, its
`results/`, and `docs/design/notes/`).

## Gaps

- **No RME Babyface on the Pi**: the card figures are the Mbox 2 at 48 kHz only. 96 and 192 kHz were measured
  on the dummy driver, not on a card.
- **Pianoteq not measured**: no Pianoteq on the bench Pi.
- **Bluetooth: A2DP out measured, the rest untested**. With Zynthian's Bluetooth on, the PipeWire option plays
  Zynthian's main output to an A2DP sink: aptX HD at 48 kHz to a paired laptop, a 1 kHz tone level-steady within
  0.01 dB with no dropout or xrun, 135.9 ms reported latency (not measured). A peer that is both source and sink
  needs its A2DP profile chosen by hand. Audio from a Bluetooth source into Zynthian, and BLE MIDI, are untested.
- **Latency is reported, not measured**: no loopback cable, so only the latency each server reports.
- What does not work on pipewire-jack: JACK internal clients (`jack_load`), and named JACK servers. Zynthian uses
  neither. Transport through python JACK-Client 0.5.5 crashes. Zynthian's own transport is C and works.
- A filter-chain node on the output (an EQ in PipeWire itself) was not shown working.

Until these are closed, **jack2 stays the default**.
