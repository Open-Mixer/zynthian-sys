# PipeWire as an opt-in audio server

Zynthian runs on jack2, and **jack2 stays the default**. This page describes an option to run PipeWire in jackd's
place on the same device, with one command, and to go back with another. Nothing changes until a user turns it on.

The measurements behind it are in [pipewire-ab.md](pipewire-ab.md), with the raw data in
[pipewire-ab.csv](pipewire-ab.csv).

## The problems it addresses

Users already try Zynthian on PipeWire by hand (the forum threads "Adventures in PipeWire" and "PipeWire built from
source"). What they are after, and what was measured on a Raspberry Pi 5 with an Avid Mbox 2:

- **A USB interface unplugged and plugged back kills audio until jackd is restarted.** With jackd running, the
  interface was de-authorised on USB for 3 s and put back. `jack_lsp` hung while it was gone and listed no ports
  after it came back; jackd stayed alive, logged nothing, and so `Restart=always` never fired. Only a restart of
  jack2.service brings sound back. On PipeWire the same test (twice) had the ports back 849 and 881 ms after the
  replug, a test tone through the interface at its sent level, and no JACK client lost.
- **Small buffers at high rates.** At 128 frames, 96 and 192 kHz, jackd's dummy driver had xruns in 9 and 24 of 39
  benchmark rows; PipeWire's timer had none. On the card, at 64 frames, jack2 had xruns in all 3 rows and PipeWire in
  1; at 32 frames jackd would not start on the Mbox 2. (At 128 frames on the card the two were even: see the
  benchmark page.)
- **Start time.** From `systemctl start zynthian` to the main bus wired to the card: 2.73 to 2.78 s on jack2, 2.09 to
  2.10 s on PipeWire (3 runs each, the server already up in both).
- **Memory.** The idle server: 76 MB PSS for jackd, 18 MB for PipeWire. With plugins loaded, lower on PipeWire in 21
  of 22 rows (for example 167 MB to 107 MB).
- **What jack2 does not do on its own:** a second card in the same graph (drift-compensated, no `alsa_out` /
  `zita-j2a`), ordinary ALSA programs in the graph (`aplay -D pipewire`, with pipewire-alsa installed), rate and buffer changes without a restart,
  PipeWire's network-audio modules, and a path to Bluetooth audio and MIDI (untested here).

The price is a slightly higher DSP load on most chains (see "Costs" below).

## What the option needs

Four small changes, each a pull request of its own:

1. zynthian-ui: **zynautoconnect: find the audio card when the JACK server is PipeWire.** zynautoconnect finds the
   main card by a process named `jackd`; with no jackd it now reads the card of the default ALSA sink from
   `pw-dump`. Under jackd nothing changes.
2. zynthian-ui: **zynautoconnect: the same MIDI devices on PipeWire as on jack2.** pipewire-jack names ALSA MIDI
   ports `Midi-Bridge:*`. zynautoconnect skips Midi Through and recognises the USB gadget there as it does under
   jack2, so the MIDI device slots, and the snapshots that refer to them, are the same on both servers.
3. zynthian-sys: **PipeWire as an opt-in audio server, configured from JACKD_OPTIONS (jack2 stays the default).**
   `sbin/zynthian_pipewire.sh enable|disable|status|config`.
4. zynthian-sys: **PipeWire option: require pipewire-jack with the jack_client_close fix, and a recipe that builds
   it.** `zynthian_pipewire.sh jack-fix` and `scripts/recipes/install_pipewire-jack.sh`.

This page describes the behaviour once those are in.

## How it works

`zynthian_pipewire.sh enable` adds a jack2.service drop-in that starts PipeWire (with WirePlumber) instead of jackd.
The unit keeps its name, so every unit that needs jack2.service (zynthian, mod-host, a2jmidid, ...) runs unchanged.
An `ld.so.conf.d` entry puts pipewire-jack's libjack first, so every JACK client uses it.

- **Settings come from `JACKD_OPTIONS`**, the setting webconf's audio page edits. Before every start of
  jack2.service, its `-P` (real-time priority), `-d hw:CARD` (the card), `-r` (rate), `-p` (period and quantum) and
  `-n` (periods) become PipeWire's. PipeWire runs at that rate and quantum, on that card alone (pro-audio profile,
  never suspended); every other card is disabled.
- **Port names stay jack2's**: `system:capture_N` / `system:playback_N` (`jack.default-as-system`), the names
  zynautoconnect wires.
- A login session's own PipeWire units are masked, so a desktop session cannot take the card.

## Enable, check, disable

As root:

```
apt-get install --no-install-recommends pipewire pipewire-jack wireplumber
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh jack-fix || /zynthian/zynthian-sys/scripts/recipes/install_pipewire-jack.sh
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh enable
systemctl restart jack2 zynthian
```

`zynthian_pipewire.sh status` prints `pipewire` or `jack2`. `zynthian_pipewire.sh config` writes the configuration
from `JACKD_OPTIONS` again; jack2.service does that before every start anyway.

Back to jack2:

```
/zynthian/zynthian-sys/sbin/zynthian_pipewire.sh disable
systemctl restart jack2 zynthian
```

`disable` removes every file `enable` wrote and unmasks the login units: jack2.service is jackd again, and `/etc` is
as it was before `enable`. The packages stay installed; pipewire-jack's libjack lives in its own directory and is
only used while the option is on. To remove them as well:
`apt-get purge pipewire pipewire-jack wireplumber` (plus anything else `apt-get` added).

## What `enable` refuses

`enable` writes nothing and exits non-zero when:

- **pipewire, pipewire-jack or wireplumber is not installed.** It prints the `apt-get` line above.
- **pipewire-jack's libjack is not found** (`/usr/lib/*/pipewire-0.3/jack/libjack.so.0`).
- **pipewire-jack lacks the `jack_client_close` fix.** Since PipeWire 1.3.81, closing a JACK client frees its ports'
  memory maps twice (PipeWire issue 5455). A client that closes with linked ports can crash, and mod-host does that
  every time it removes a plugin. Upstream fixed it in commit
  [3aa4cf18f](https://gitlab.freedesktop.org/pipewire/pipewire/-/commit/3aa4cf18f752cddbfaab2eaacb90da63fad577a2),
  first released in 1.6.10. Debian trixie and Raspberry Pi OS ship 1.4.2.
  `zynthian_pipewire.sh jack-fix` accepts upstream 1.6.10 or later, or a build whose Debian changelog names the fix.

### The rebuild recipe

`scripts/recipes/install_pipewire-jack.sh` builds the latest upstream release (1.6.12 when this was written; set
`PIPEWIRE_VERSION` for another) on the archive's own Debian packaging, as version `<release>-1+zynthian1`, and installs
the rebuilt packages that are already installed (they depend on each other at the same version). Every release from
1.6.10 has the `jack_client_close` fix, so no patch of ours is applied; a patch file placed in
`scripts/recipes/pipewire-patches/` is applied only when the source does not have it already:

1. Add the `deb-src` line of the archive the installed pipewire comes from, then `apt-get update`.
2. Run the recipe. It does nothing when the installed pipewire-jack is that release or newer and `jack-fix` says yes, and stops with a
   message when the archive has no pipewire source.
3. `zynthian_pipewire.sh jack-fix; echo $?` now prints 0.

When Debian or Raspberry Pi OS ship 1.6.10 or later, the check passes by version and the recipe is not needed.
To go back to the archive's build: `apt-get install --reinstall` of the archive's pipewire packages at their version.

## Costs and limits

- **DSP load is slightly higher** on most chains at Zynthian's setting (48 kHz, 256 frames, 3 periods): by 0.2 to
  1.5 points in most rows, +4.0 points in the worst row (mod-host, 16 plugins). PipeWire's figure also carries the
  ALSA adapter's conversion; the host's own CPU use moves the same way.
- **Not in pipewire-jack:** JACK internal clients (`jack_load`) and named JACK servers (`JACK_DEFAULT_SERVER` is
  ignored). Zynthian uses neither.
- **python JACK-Client 0.5.5's transport query aborts** under pipewire-jack. Zynthian's own transport and timebase
  (zynseq, in C) work.
- **WirePlumber is a second daemon** to configure; the option keeps it to one card.
- Not shown working yet: a filter-chain node (an EQ inside PipeWire) on the output, a second card at a different
  rate, Bluetooth.

## Status

An option for users who want it, measured on one Pi and one USB interface. The gaps are listed in
[pipewire-ab.md](pipewire-ab.md#what-was-not-proven).
