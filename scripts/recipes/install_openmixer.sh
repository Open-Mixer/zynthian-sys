#!/bin/bash
#******************************************************************************
# Install OpenMixer on this Zynthian and make it the default:
#
#   install_openmixer.sh [--upgrade]
#
# - the OpenMixer apt repository (package openmixer-release, which carries the
#   signing key and one apt source per Debian release), at 1-11 or later: that
#   release adds the testing source, disabled (/etc/apt/sources.list.d/
#   openmixer-testing.sources); the recipe never enables or disables it;
# - the packages config/openmixer-packages lists: plugin-hostd and its Python
#   client, omx-clap-host (with omx-clap-scan), omx-plugins, omx-panel,
#   plugin-qualify and the control-surface libraries (libmackie, libsurface
#   and its Mackie and Control|24 modules, libdiginet). A name the channel does
#   not serve yet is left out and named in a note; the next run asks again;
# - ZYNTHIAN_PLUGIN_ENGINE and ZYNTHIAN_MODHOST_BACKEND (plugin-hostd) added to an
#   existing zynthian_envars.sh;
# - /zynthian/config/plugin-hostd.conf, from config/plugin-hostd.conf, when the
#   device has none (the envars come from zynthian_envars.sh's defaults, which
#   update_zynthian_sys.sh copies when the device has no config);
# - the qualification sync (plugin-qualify-sync.timer and .path) with
#   Zynthian's plugin directories in /etc/omx/qualify.conf.
# - the quick-check runner as a system service (plugin-qualify-spool-system.service,
#   plugin-qualify#241), enabled when the installed plugin-qualify ships it and
#   left alone when it does not (an older package): nobody logs in on a
#   Zynthian, so the user unit never runs. Lingering is not turned on.
# - the OpenMixer vintage UI look and its font (fonts-inter), once; a colour
#   chosen by hand stays.
# - jackd2 from the OpenMixer channel, with the jack2 metadata fix, and the
#   apt pin that keeps it (etc/apt/preferences.d/openmixer-jackd2);
# - linuxsampler and linuxsampler-lv2 from the OpenMixer channel, with
#   LinuxSampler's r3593 (SFZ regions on two controllers), and the apt pin
#   that keeps them (etc/apt/preferences.d/openmixer-linuxsampler), when
#   installed;
# - an apt hook that keeps the MOD GUI look chosen with
#   sbin/omx-modgui-look.sh after a package update (omx-modgui-sync), and now:
#   in the background, never under dpkg's lock; the generated bundles in their
#   own folder, which plugin-qualify-sync.path does not watch.
# - omx-zynthian-gui, the GUIs of Zynthian's default plugins staged from the
#   base by scripts/omx-zynthian-gui-build.sh, installed when it changes.
# - the example snapshots (examples/*/NNN-*.zss: a guitar rack run by
#   plugin-hostd) into the snapshot bank "001-OpenMixer examples", once; a
#   snapshot of that name already there stays.
#
# Each of these is done once: the steps done are listed in
# $ZYNTHIAN_CONFIG_DIR/openmixer-defaults. A config that exists is not changed.
# --upgrade also upgrades the packages. No service is started, stopped or
# restarted: the last lines say what applies when.
#******************************************************************************

ZYNTHIAN_CONFIG_DIR=${ZYNTHIAN_CONFIG_DIR:-/zynthian/config}
ZYNTHIAN_SYS_DIR=${ZYNTHIAN_SYS_DIR:-/zynthian/zynthian-sys}
PACKAGES=$(sed 's/#.*//' "$ZYNTHIAN_SYS_DIR/config/openmixer-packages" | xargs)
ENVARS="$ZYNTHIAN_CONFIG_DIR/zynthian_envars.sh"
DONE_FILE="$ZYNTHIAN_CONFIG_DIR/openmixer-defaults"
PHD_CONF="$ZYNTHIAN_CONFIG_DIR/plugin-hostd.conf"
QUALIFY_CONF=${QUALIFY_CONF:-/etc/omx/qualify.conf}
SYNC_UNITS="plugin-qualify-sync.timer plugin-qualify-sync.path"
# the directory that exists while systemd runs this system (sd_booted): absent in a chroot, an image build
SYSTEMD_RUNNING=${OMX_SYSTEMD_DIR:-/run/systemd/system}
SPOOL_UNIT=plugin-qualify-spool-system.service
SYSTEM_UNIT_DIRS=${SYSTEM_UNIT_DIRS:-"/usr/lib/systemd/system /lib/systemd/system"}
APT_OPTS=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

upgrade=0
case "$1" in
	--upgrade) upgrade=1 ;;
	"") ;;
	*) echo "Usage: $0 [--upgrade]" >&2; exit 2 ;;
esac

arch=$(dpkg --print-architecture)
case "$arch" in
	arm64) multiarch=aarch64-linux-gnu ;;
	amd64) multiarch=x86_64-linux-gnu ;;
	*)
		echo "OpenMixer packages are built for arm64 and amd64, not $arch. Skipping."
		exit 0
		;;
esac

changes=()
notes=()
failed=0
change() { changes+=("$1"); }
note() { notes+=("$1"); }

is_installed() {
	dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "ok installed"
}
version_of() {
	dpkg-query -W -f='${Version}' "$1" 2>/dev/null
}

is_done() { grep -qx "$1" "$DONE_FILE" 2>/dev/null; }
mark_done() { is_done "$1" || echo "$1" >>"$DONE_FILE"; }

# The value of an exported variable in zynthian_envars.sh, quotes removed
envar_get() {
	sed -n "s/^export $1=[\"']\{0,1\}\([^\"']*\).*/\1/p" "$ENVARS" | tail -n 1
}
envar_set() {
	if grep -q "^export $1=" "$ENVARS"; then
		sed -i "s/^export $1=.*/export $1=\"$2\"/" "$ENVARS"
	else
		echo "export $1=\"$2\"" >>"$ENVARS"
	fi
}

# The value of a key in a "key value" file, the last line winning
conf_get() {
	sed -n "s/^$2[[:space:]]\{1,\}//p" "$1" | tail -n 1
}
conf_set() {
	if grep -q "^$2[[:space:]]" "$1"; then
		sed -i "s|^$2[[:space:]].*|$2 $3|" "$1"
	else
		printf '%s %s\n' "$2" "$3" >>"$1"
	fi
}

#------------------------------------------------------------------------------
# Repository and packages
#------------------------------------------------------------------------------

if ! is_installed openmixer-release; then
	echo "Adding the OpenMixer repository ..."
	tmpdir=$(mktemp -d)
	trap 'rm -rf "$tmpdir"' EXIT
	# the package the channel's signed index lists, checked against the archive
	# key pinned in this checkout: apt does not check a local .deb
	if "$ZYNTHIAN_SYS_DIR/scripts/omx-fetch-release.sh" "$tmpdir/openmixer-release.deb" &&
		apt-get "${APT_OPTS[@]}" install "$tmpdir/openmixer-release.deb"; then
		change "added the OpenMixer repository (openmixer-release)"
	else
		note "could not add the OpenMixer repository: the next run tries again"
		failed=1
	fi
fi

# The testing source (the staging channel, as Fedora's updates-testing): the
# builds a release wave has proved on this platform before their release. It
# comes with openmixer-release from 1-11, written disabled; this step only
# brings openmixer-release up to that floor and says how the source stands.
# Enabled or not is the user's: the recipe never changes that line.
RELEASE_FLOOR=1-11
TESTING_SOURCE=${TESTING_SOURCE:-/etc/apt/sources.list.d/openmixer-testing.sources}
if [ "$failed" = 0 ] && is_installed openmixer-release; then
	release_before=$(version_of openmixer-release)
	if dpkg --compare-versions "$release_before" lt "$RELEASE_FLOOR"; then
		if apt-get -y update >/dev/null && apt-get "${APT_OPTS[@]}" install openmixer-release >/dev/null; then
			release_now=$(version_of openmixer-release)
			if [ "$release_now" != "$release_before" ]; then
				change "upgraded openmixer-release $release_before -> $release_now"
			fi
		else
			note "could not upgrade openmixer-release $release_before: the next run tries again"
		fi
	fi
	if [ ! -f "$TESTING_SOURCE" ]; then
		note "no OpenMixer testing source yet: openmixer-release $(version_of openmixer-release) predates $RELEASE_FLOOR"
	elif grep -qx 'Enabled: yes' "$TESTING_SOURCE"; then
		note "the OpenMixer testing source is enabled ($TESTING_SOURCE): pre-release builds are installed"
	fi
fi

# apt has a version of the package to install
has_candidate() {
	LC_ALL=C apt-cache policy "$1" | grep -q '^  Candidate: [^(]'
}

missing=""
for p in $PACKAGES; do
	is_installed "$p" || missing="$missing $p"
done
missing=${missing# }

if [ "$failed" = 0 ] && { [ "$upgrade" = 1 ] || { [ -n "$missing" ] && ! is_done packages; }; }; then
	declare -A before
	for p in $PACKAGES; do before[$p]=$(is_installed "$p" && version_of "$p"); done
	# --upgrade takes them all to the newest; otherwise only the missing ones are installed
	todo=$missing
	[ "$upgrade" = 1 ] && todo=$PACKAGES
	# apt-get update exits 0 when a source did not answer: Error-Mode=any tells
	# an index just read, whose word on what is served counts, from an old or
	# absent one. The plain update decides, as before, whether to go on.
	index_read=1
	updated=1
	if ! apt-get -y -o APT::Update::Error-Mode=any update; then
		index_read=0
		apt-get -y update || updated=0
	fi
	# apt refuses the whole command for one name it has no candidate for: such a
	# name is left out of it and named in the report
	unserved=""
	if [ "$updated" = 1 ]; then
		served=""
		for p in $todo; do
			if has_candidate "$p"; then served="$served $p"; else unserved="$unserved $p"; fi
		done
		todo=${served# }
		unserved=${unserved# }
	fi
	[ -n "$todo" ] && echo "Installing OpenMixer packages: $todo ..."
	# shellcheck disable=SC2086
	if [ "$updated" = 1 ] && { [ -z "$todo" ] || apt-get "${APT_OPTS[@]}" install $todo; }; then
		for p in $PACKAGES; do
			is_installed "$p" || continue
			now=$(version_of "$p")
			if [ -z "${before[$p]}" ]; then
				change "installed $p $now"
			elif [ "${before[$p]}" != "$now" ]; then
				change "upgraded $p ${before[$p]} -> $now"
			fi
		done
		# A name the channel does not serve is not a failure of this device: the
		# steps below go on and the exit status stays 0 (the image build stops on
		# any other). The step is not done then, so the next run asks again.
		if [ -z "$unserved" ]; then
			mark_done packages
		else
			[ -f "$DONE_FILE" ] && sed -i '/^packages$/d' "$DONE_FILE"
			if [ "$index_read" = 1 ]; then
				note "not served by the package channel yet, left out: $unserved (the next run tries again)"
			else
				note "a package source did not answer and apt has no version of: $unserved (the next run tries again)"
				failed=1
			fi
		fi
	else
		note "the OpenMixer packages did not install: the next run tries again"
		[ -n "$unserved" ] && note "apt has no version of, left out: $unserved"
		failed=1
	fi
elif [ -z "$missing" ]; then
	mark_done packages
fi
if is_installed omx-clap-host && ! command -v omx-clap-scan >/dev/null; then
	note "omx-clap-scan is missing from omx-clap-host $(version_of omx-clap-host)"
fi

# channel_fix <pin> <installed pin> <fix> <package>...: a build in the OpenMixer
# channel that carries a fix the distribution's does not. The apt pin
# etc/apt/preferences.d/<pin> is put back at every run, and each <package>
# installed from elsewhere (no +omx in its version) is replaced by the
# channel's as soon as the channel serves one. A package not installed stays
# not installed. Answers 0 when it replaced one.
channel_fix() {
	local pin=$1 dest=$2 fix=$3 p stale=() before now
	shift 3
	if ! cmp -s "$ZYNTHIAN_SYS_DIR/etc/apt/preferences.d/$pin" "$dest"; then
		mkdir -p "$(dirname "$dest")"
		cp "$ZYNTHIAN_SYS_DIR/etc/apt/preferences.d/$pin" "$dest"
		change "apt pin $dest: $1 from the OpenMixer channel"
	fi
	for p; do
		is_installed "$p" || continue
		case "$(version_of "$p")" in *+omx*) ;; *) stale+=("$p") ;; esac
	done
	[ ${#stale[@]} -gt 0 ] || return 1
	before=$(version_of "${stale[0]}")
	if ! apt-get -y update >/dev/null || ! apt-get "${APT_OPTS[@]}" install "${stale[@]}" >/dev/null; then
		note "could not install ${stale[*]} from the OpenMixer channel: the next run tries again"
		return 1
	fi
	now=$(version_of "${stale[0]}")
	if [ "$now" = "$before" ]; then
		note "the OpenMixer channel serves no ${stale[0]} with $fix yet: ${stale[0]} $before stays"
		return 1
	fi
	change "${stale[0]} $before -> $now ($fix)"
}

# jackd2 with the jack2 metadata fix (zynthian-sys#24): Debian's strands the
# Berkeley DB mutexes of every JACK client that dies without closing, until no
# client can open the metadata store (BDB2034).
# LinuxSampler with its svn r3593 (zynthian-sys#93): KXStudio's 2.1.1 dies
# loading an SFZ gated by two controllers, Zynthian's Accurate Salamander Grand
# among them. Open-Mixer/.github packaging/jackd2 and packaging/linuxsampler.
APT_PIN=${APT_PIN:-/etc/apt/preferences.d/openmixer-jackd2}
LS_APT_PIN=${LS_APT_PIN:-/etc/apt/preferences.d/openmixer-linuxsampler}
jackd_changed=0
ls_changed=0
if [ "$failed" = 0 ] && is_installed openmixer-release; then
	channel_fix openmixer-jackd2 "$APT_PIN" "the metadata fix" jackd2 libjack-jackd2-0 && jackd_changed=1
	channel_fix openmixer-linuxsampler "$LS_APT_PIN" "the SFZ fix r3593" linuxsampler linuxsampler-lv2 && ls_changed=1
fi

#------------------------------------------------------------------------------
# Zynthian settings
#------------------------------------------------------------------------------

mkdir -p "$ZYNTHIAN_CONFIG_DIR"

# The envars of a stock device: an existing zynthian_envars.sh gets the plugin
# engine and the MOD-UI backend, once. A device with no such file gets them from
# zynthian_envars.sh's defaults, which update_zynthian_sys.sh copies.
modhost_changed=0
engine_changed=0
if ! is_done envars && [ -f "$ENVARS" ] && command -v plugin-hostd >/dev/null; then
	old=$(envar_get ZYNTHIAN_MODHOST_BACKEND)
	if [ "$old" != plugin-hostd ]; then
		envar_set ZYNTHIAN_MODHOST_BACKEND plugin-hostd
		change "ZYNTHIAN_MODHOST_BACKEND ${old:-unset} -> plugin-hostd in $ENVARS"
		modhost_changed=1
	fi
	old=$(envar_get ZYNTHIAN_PLUGIN_ENGINE)
	if [ -z "$old" ]; then
		envar_set ZYNTHIAN_PLUGIN_ENGINE plugin-hostd
		change "ZYNTHIAN_PLUGIN_ENGINE unset -> plugin-hostd in $ENVARS"
		engine_changed=1
	fi
	mark_done envars
fi

# plugin-hostd.conf: a device that has none gets the one this tree ships; one
# that exists is not changed here.
phd_changed=0
if ! is_done hostd-conf && command -v plugin-hostd >/dev/null; then
	if [ ! -f "$PHD_CONF" ]; then
		cp "$ZYNTHIAN_SYS_DIR/config/plugin-hostd.conf" "$PHD_CONF"
		change "wrote $PHD_CONF"
		phd_changed=1
	fi
	mark_done hostd-conf
fi

# pin_file: plugin-hostd reads the pins from the qualification store and
# refuses a settings line naming pin_file (plugin-hostd 0.22.5 and later), so a
# device's plugin-hostd.conf that still names it would not start. The one
# change made to a config that exists: the line is kept as a comment. Not a
# step done once: a config restored from a backup is put right too.
if [ -f "$PHD_CONF" ] && grep -q '^[[:space:]]*pin_file\([[:space:]]\|$\)' "$PHD_CONF"; then
	sed -i 's/^[[:space:]]*\(pin_file\([[:space:]].*\)\{0,1\}\)$/# \1  (plugin-hostd reads the qualification store; it refuses pin_file)/' "$PHD_CONF"
	change "pin_file taken out of $PHD_CONF: plugin-hostd reads the pins from the qualification store"
	phd_changed=1
fi

# The pin file is gone: plugin-hostd reads the store and plugin-qualify 0.23
# writes no pin file. What an older run put there is removed (an empty file
# and its tmpfiles line). Not a step done once: a restored backup is put right.
TMPFILES_CONF=/etc/tmpfiles.d/omx-qualified-pins.conf
if [ -e "$TMPFILES_CONF" ]; then
	rm -f "$TMPFILES_CONF"
	change "removed $TMPFILES_CONF: nothing reads a pin file"
fi
if [ -f /var/lib/omx/qualified.pins ]; then
	rm -f /var/lib/omx/qualified.pins
	change "removed /var/lib/omx/qualified.pins: the pins are the qualification store's"
fi

# qualify.conf: Zynthian's directories, unless the file already holds settings
if ! is_done qualify-conf && is_installed plugin-qualify; then
	rendered=$(sed "s/#MULTIARCH#/$multiarch/g" "$ZYNTHIAN_SYS_DIR/config/qualify.conf")
	if [ -f "$QUALIFY_CONF" ] && [ "$(cat "$QUALIFY_CONF")" = "$rendered" ]; then
		:
	elif [ -f "$QUALIFY_CONF" ] && grep -q '^[[:space:]]*[^#[:space:]]' "$QUALIFY_CONF"; then
		note "$QUALIFY_CONF holds settings of its own: left as it is"
	else
		mkdir -p "$(dirname "$QUALIFY_CONF")"
		echo "$rendered" >"$QUALIFY_CONF"
		change "wrote Zynthian's plugin directories to $QUALIFY_CONF"
	fi
	mark_done qualify-conf
fi

# qualify.conf: plugin-qualify 0.23 refuses pin_file, hostd_port and
# hostd_feedback_port (the sync writes the store and sends the daemon nothing),
# so a device's qualify.conf naming one would stop every sync. Each such line
# is kept as a comment. Not a step done once: a restored backup is put right.
SYNC_GONE='pin_file\|hostd_port\|hostd_feedback_port'
if [ -f "$QUALIFY_CONF" ] && grep -q "^[[:space:]]*\($SYNC_GONE\)\([[:space:]]\|\$\)" "$QUALIFY_CONF"; then
	sed -i "s/^[[:space:]]*\(\($SYNC_GONE\)\([[:space:]].*\)\{0,1\}\)\$/# \1  (plugin-qualify 0.23 refuses it: the sync writes the qualification store)/" "$QUALIFY_CONF"
	change "pin_file/hostd_port taken out of $QUALIFY_CONF: plugin-qualify-sync writes the qualification store"
fi

# Zynthian's plugin directories in plugin-hostd.conf, and qualify.conf naming
# it. Not a step done once: it follows LV2_PATH on every run.
if [ -f "$PHD_CONF" ]; then
	while IFS= read -r line; do
		[ -n "$line" ] && change "$line"
	done < <(ZYNTHIAN_CONFIG_DIR="$ZYNTHIAN_CONFIG_DIR" PHD_CONF="$PHD_CONF" QUALIFY_CONF="$QUALIFY_CONF" \
		"$ZYNTHIAN_SYS_DIR/sbin/omx-search-paths.sh")
fi

# The sync's units: enabled, not started. The timer's first run is two
# minutes after the next boot; the path unit runs it when a plugin is installed.
if ! is_done qualify-sync && is_installed plugin-qualify; then
	for u in $SYNC_UNITS; do
		if [ "$(systemctl is-enabled "$u" 2>/dev/null)" != enabled ]; then
			systemctl enable "$u" >/dev/null 2>&1 && change "enabled $u" || { note "could not enable $u"; failed=1; }
		fi
	done
	[ "$failed" = 0 ] && mark_done qualify-sync
fi

# The quick-check runner as a system service: plugin-qualify's user unit runs
# only while its user has a session, and nobody logs in on a Zynthian, so a
# plugin with no verdict stays bypassed. The system unit is enabled when the
# installed plugin-qualify ships it; an older package ships none, and then
# nothing is done and the step is not marked (a later upgrade is picked up).
# Lingering is not turned on. The runner holds a lock on the spool, so the
# user unit and this one never serve it twice.
if ! is_done qualify-spool-system && is_installed plugin-qualify; then
	spool_unit_present=0
	for d in $SYSTEM_UNIT_DIRS; do
		[ -f "$d/$SPOOL_UNIT" ] && spool_unit_present=1
	done
	if [ "$spool_unit_present" = 1 ]; then
		if [ "$(systemctl is-enabled "$SPOOL_UNIT" 2>/dev/null)" = enabled ]; then
			mark_done qualify-spool-system
		elif systemctl enable "$SPOOL_UNIT" >/dev/null 2>&1; then
			change "enabled $SPOOL_UNIT"
			mark_done qualify-spool-system
		else
			note "could not enable $SPOOL_UNIT: the next run tries again"
		fi
	fi
fi

# The UI look: OpenMixer vintage (config/ui-looks/vintage.sh, generated from omx-panel's skin, the
# console's colours and its font Inter), set once; a colour chosen by hand
# stays. fonts-inter carries the font. The web configurator's UI page changes it.
look_changed=0
if ! is_installed fonts-inter; then
	if apt-get "${APT_OPTS[@]}" install fonts-inter >/dev/null; then
		change "installed fonts-inter $(version_of fonts-inter)"
	else
		note "fonts-inter did not install: the UI falls back to another font until the next run"
	fi
fi
if ! is_done ui-look && [ -f "$ENVARS" ]; then
	while IFS= read -r line; do
		case "$line" in
		kept\ *) note "UI look: $line" ;;
		"look vintage: 0 "*) ;;
		look\ *) change "UI $line"; look_changed=1 ;;
		esac
	done < <(ZYNTHIAN_SYS_DIR="$ZYNTHIAN_SYS_DIR" "$ZYNTHIAN_SYS_DIR/sbin/omx-ui-look.sh" --keep-changed vintage "$ENVARS")
	mark_done ui-look
fi

# The MOD GUI look (sbin/omx-modgui-look.sh, /etc/omx/modgui-look): omx-plugins
# ships no MOD GUI; omx-modgui-sync (omx-panel) writes the bundles in the
# recorded look, in the generated bundles' own folder (omx-modgui-look.sh --dir,
# on LV2_PATH and not searched by plugin-hostd, so not watched by
# plugin-qualify-sync.path, #76). After every
# dpkg run apt runs --apply-background, which starts --apply apart (a
# systemd-run unit, idle class, one at a time; flock'd and detached without
# systemd) and returns at once: omx-modgui-sync takes hours on a Pi and must
# never run under dpkg's lock (#75). --apply runs omx-modgui-sync when
# omx-plugins-lv2 changed (its plugins come and go) and does nothing otherwise;
# the package's own bundles are never written, and it never fails apt. Not a
# step done once: the hook names this tree, and is put back at every run.
APT_HOOK=${APT_HOOK:-/etc/apt/apt.conf.d/90omx-modgui-look}
hook="DPkg::Post-Invoke { \"if [ -x $ZYNTHIAN_SYS_DIR/sbin/omx-modgui-look.sh ]; then $ZYNTHIAN_SYS_DIR/sbin/omx-modgui-look.sh --apply-background || true; fi\"; };"
if [ "$(cat "$APT_HOOK" 2>/dev/null)" != "$hook" ]; then
	if echo "$hook" > "$APT_HOOK"; then
		change "apt hook $APT_HOOK: the MOD GUI look survives package updates"
	else
		note "could not write $APT_HOOK: a package update leaves new omx-plugins without a MOD GUI until omx-modgui-sync runs"
	fi
fi
# The generated bundles an older image wrote in /usr/local/lib/lv2 go to their
# folder as they are: nothing is drawn again, and that folder stops changing.
if out=$("$ZYNTHIAN_SYS_DIR/sbin/omx-modgui-look.sh" --migrate 2>&1); then
	[ -n "$out" ] && change "$out"
else
	note "MOD GUI bundles not moved: $out"
fi
# Now: on a running system in the background too, as apt does it (an update of
# the device must not wait hours either, and one refresh runs at a time); in an
# image build (no systemd) here, so the image carries its MOD GUIs.
if [ -d "$SYSTEMD_RUNNING" ]; then
	"$ZYNTHIAN_SYS_DIR/sbin/omx-modgui-look.sh" --apply-background
elif out=$("$ZYNTHIAN_SYS_DIR/sbin/omx-modgui-look.sh" --apply 2>&1); then
	case "$out" in *applied*) change "$out" ;; esac
else
	note "MOD GUI look: $out"
fi

# omx-zynthian-gui: the MOD GUI, LV2 desktop UI and LV2 complement of
# Zynthian's default plugins, staged from the base (omx-panel-descriptions) by
# scripts/omx-zynthian-gui-build.sh, so the image build stages them. Not a step
# done once: built on every run, and installed when its version (the base's and
# the key record's) is not the installed one. A build that cannot be made is a
# note and the next run tries again; the image build goes on.
gui_out=$(mktemp -d)
if gui_log=$(ZYNTHIAN_CONFIG_DIR="$ZYNTHIAN_CONFIG_DIR" "$ZYNTHIAN_SYS_DIR/scripts/omx-zynthian-gui-build.sh" --out "$gui_out" 2>&1); then
	gui_deb=$(find "$gui_out" -name 'omx-zynthian-gui_*_all.deb' | head -n 1)
	gui_version=${gui_deb##*/omx-zynthian-gui_}
	gui_version=${gui_version%_all.deb}
	if [ "$(version_of omx-zynthian-gui)" != "$gui_version" ]; then
		if apt-get "${APT_OPTS[@]}" install "$gui_deb" >/dev/null; then
			change "installed omx-zynthian-gui $gui_version ($(echo "$gui_log" | sed -n 's/^omx-zynthian-gui: \([0-9]* of [0-9]* plugins staged\).*/\1/p'))"
		else
			note "omx-zynthian-gui $gui_version did not install: the next run tries again"
		fi
	fi
else
	note "omx-zynthian-gui not built: $(echo "$gui_log" | tail -n 1)"
fi
rm -rf "$gui_out"

# The examples: each examples/*/NNN-*.zss copied once into the snapshot bank
# "001-OpenMixer examples" of the user's data, where Zynthian's snapshot menu
# lists it. A snapshot of that name already in the bank stays: it may be the
# user's edit. What each example needs is in its README.
EXAMPLES_BANK="${ZYNTHIAN_MY_DATA_DIR:-/zynthian/zynthian-my-data}/snapshots/001-OpenMixer examples"
if ! is_done examples; then
	examples_failed=0
	if mkdir -p "$EXAMPLES_BANK"; then
		for f in "$ZYNTHIAN_SYS_DIR"/examples/*/[0-9][0-9][0-9]-*.zss; do
			[ -f "$f" ] || continue
			target="$EXAMPLES_BANK/$(basename "$f")"
			if [ -e "$target" ]; then
				note "example $(basename "$f") kept: one of that name is in $EXAMPLES_BANK"
			elif cp "$f" "$target"; then
				change "example snapshot $(basename "$f") in $EXAMPLES_BANK"
			else
				note "could not copy the example $f"; examples_failed=1
			fi
		done
	else
		note "could not make the snapshot bank $EXAMPLES_BANK"; examples_failed=1
	fi
	[ "$examples_failed" = 0 ] && mark_done examples
fi

#------------------------------------------------------------------------------
# Report
#------------------------------------------------------------------------------

if [ ${#changes[@]} = 0 ]; then
	echo "OpenMixer defaults: nothing to change"
else
	echo "OpenMixer defaults: ${#changes[@]} changed"
	for c in "${changes[@]}"; do echo "  $c"; done
fi
for n in "${notes[@]}"; do echo "  note: $n"; done
if [ "$modhost_changed" = 1 ] || [ "$phd_changed" = 1 ]; then
	echo "  mod-host and mod-ui were not restarted: the change applies at their next start"
	echo "  (a reboot, or now: $ZYNTHIAN_SYS_DIR/sbin/set_modhost_backend.sh plugin-hostd)"
fi
if [ "$jackd_changed" = 1 ]; then
	echo "  jackd was not restarted: the new jackd2 applies from its next start (a reboot)"
fi
if [ "$ls_changed" = 1 ]; then
	echo "  a LinuxSampler already running keeps the old one: the new one applies from its next start"
fi
if [ "$look_changed" = 1 ]; then
	echo "  zynthian was not restarted: the UI look applies from its next start"
fi
if [ "$engine_changed" = 1 ]; then
	echo "  zynthian was not restarted: the menus offer plugin-hostd from its next start"
fi
exit "$failed"
