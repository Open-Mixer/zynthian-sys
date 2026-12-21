#!/bin/bash
#******************************************************************************
# The OpenMixer packages a Zynthian installs, read from the two lists in
# config/ (one reader for the recipe, the default-install check and CI):
#
#   config/openmixer-packages           REQUIRED: installed in one apt call, which
#                                       fails whole on a name apt does not know
#   config/openmixer-packages-optional  OPTIONAL: each name installed only where
#                                       the cell serves it (apt-cache policy has a
#                                       candidate), else skipped, saying so
#
# Sourced:   . "$ZYNTHIAN_SYS_DIR/scripts/omx-packages.sh"
#            omx_packages_required         the required names, one line
#            omx_packages_optional         every optional name, one line
#            omx_packages_optional_served  the optional names this cell serves, one
#                                          line; one line on stderr per name skipped:
#                                          "optional <name>: not served in this cell, skipped"
# Run:       scripts/omx-packages.sh required|optional|optional-served
#
# optional-served reads apt's lists as they are: run it after the channel is
# added and apt-get update. Nothing here installs anything.
#******************************************************************************

OMX_PACKAGES_DIR=${OMX_PACKAGES_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/config}

omx_packages_list() { sed 's/#.*//' "$OMX_PACKAGES_DIR/$1" | xargs; }
omx_packages_required() { omx_packages_list openmixer-packages; }
omx_packages_optional() { omx_packages_list openmixer-packages-optional; }

# served: apt knows the name and has a candidate version for it
omx_package_served() {
	local candidate
	candidate=$(apt-cache policy "$1" 2>/dev/null | sed -n 's/^ *Candidate: //p' | head -n 1)
	[ -n "$candidate" ] && [ "$candidate" != "(none)" ]
}

omx_packages_optional_served() {
	local p served=""
	for p in $(omx_packages_optional); do
		if omx_package_served "$p"; then
			served="$served $p"
		else
			echo "optional $p: not served in this cell, skipped" >&2
		fi
	done
	echo "${served# }"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	case "$1" in
		required) omx_packages_required ;;
		optional) omx_packages_optional ;;
		optional-served) omx_packages_optional_served ;;
		*) echo "Usage: $0 required|optional|optional-served" >&2; exit 2 ;;
	esac
fi
