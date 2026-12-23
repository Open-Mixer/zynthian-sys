#!/bin/bash
# The sound library is on an external disk. When another USB stick is pulled out, the library must stay in its folders.
#
# This really mounts, so it needs root, but it does so in a mount namespace of its own and with an empty folder in
# place of /zynthian: nothing outside of the test changes. Run it without any USB stick plugged in:
#
#     sudo bash tests/test_media_bind.sh

if [ ! "$DISK" ]; then
	# A folder next to this file stands for the external disk (/tmp may have no block device)
	export DISK=$(mktemp -d -p "$(dirname "$(realpath "$0")")") MOUNT=$(mktemp -d -p /media)
	mkdir -p /zynthian
	unshare --mount bash "$0"
	failed=$?
	rm -rf "$DISK"
	rmdir "$MOUNT" /zynthian 2> /dev/null
	exit $failed
fi

script=$(< "$(dirname "$0")/../sbin/dynamic-media-bind.sh")
targets="/zynthian/zynthian-data/soundfonts /zynthian/zynthian-data/collections /zynthian/zynthian-my-data"
failed=0
mount -t tmpfs none /zynthian

# What udev starts when a device is plugged in (add) or pulled out (remove)
function media_bind { bash -c "$script" dynamic-media-bind.sh "$1" --running-forked > /dev/null; }

# Without -f, which the kernel refuses in a container
function umount { command umount -l "${@: -1}"; }
export -f umount

# plug_in MOUNT-COMMAND...: mount a disk with the three folders
function plug_in {
	mkdir -p "$MOUNT"
	"$@" "$MOUNT"
	for folder in soundfonts collections zynthian-my-data; do
		mkdir -p "$MOUNT/$folder"
		touch "$MOUNT/$folder/on_the_disk"
	done
	media_bind add
}

# check WHEN NUMBER: so many of the three folders must show what is on the disk
function check {
	local found=0
	for target in $targets; do [ -f "$target/on_the_disk" ] && found=$((found + 1)); done
	echo "$1: $found of 3 folders show the disk, expected $2"
	[ $found == "$2" ] || failed=1
}

plug_in mount --bind "$DISK"
[ -e "/sys/dev/block/$(mountpoint -d "$MOUNT")" ] || { echo "$DISK must be on a disk with a block device"; exit 1; }
check "The disk with the library is plugged in" 3
media_bind remove
check "Another stick is pulled out" 3
for target in $targets; do mountpoint -q "$target" && umount "$target"; done

# A disk that was pulled out has no block device any more, like a tmpfs
plug_in mount -t tmpfs none
check "The disk is plugged in again" 3
media_bind remove
check "The disk is pulled out" 0
exit $failed
