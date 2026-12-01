#!/bin/sh
##############################################################################
# Print the build record of a das3mat mex file: where, when and with what it
# was built, and what it asks of a machine that loads it.
#
#   build_record.sh N_ARCH MEXFILE MATLAB_ROOT DAS2C_DIR [OPENSSL_DIR]
#
# The makefiles call this as soon as the mex file is linked, so the record is
# of the build itself and not of whichever machine gathers the files later.
# Run from the top of the das3mat tree.
#
# Output is "key = value" lines on standard output.  das3mat_package.m reads
# them to pick one mex file for each MATLAB platform and to say what a
# release supports.  The keys it sorts candidates by:
#
#   libc     Linux: the C library version of the build machine.  MATLAB has
#            one mex file for all of Linux, so the build on the oldest C
#            library is the one that loads in the most places.
#
# There are Linux and MacOS sections.  On other systems the common keys are
# printed and the keys that describe what the mex file needs are absent.

# History
#
# 2026-12-01  CF 5.2, CO 5.5, CP  First version, Linux and MacOS
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

if [ $# -lt 4 ]; then
	echo "usage: build_record.sh N_ARCH MEXFILE MATLAB_ROOT DAS2C_DIR [OPENSSL_DIR]" >&2
	exit 2
fi

sArch="$1"
sMex="$2"
sMatlab="$3"
sDas2C="$4"
sSsl="$5"

if [ ! -f "$sMex" ]; then
	echo "build_record.sh: no mex file at $sMex" >&2
	exit 1
fi

put() { printf '%-12s = %s\n' "$1" "$2"; }

if command -v sha256sum > /dev/null 2>&1; then
	sSum=$(sha256sum "$sMex" | cut -d' ' -f1)
else
	sSum=$(shasum -a 256 "$sMex" | cut -d' ' -f1)
fi

# A tree hash of src/ identifies the gateway's source whatever else in the
# repository has been committed since, a changelog entry say.  It is of the
# last commit, so sources edited and not committed are marked.
sTree=$(git rev-parse HEAD:src 2>/dev/null)
if [ -n "$(git status --porcelain -- src 2>/dev/null)" ]; then
	sTree="$sTree-dirty"
fi

put platform     "$sArch"
put mexfile      "$(basename "$sMex")"
put sha256       "$sSum"
put built        "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
put matlab       "$(sed -n 's:.*<release>\(.*\)</release>.*:\1:p' "$sMatlab/VersionInfo.xml" 2>/dev/null)"
put das3mat      "$(git describe --tags --always --dirty 2>/dev/null)"
put src_tree     "$sTree"
put das2c        "$(git -C "$sDas2C" describe --tags --always --dirty 2>/dev/null)"
put das2c_commit "$(git -C "$sDas2C" rev-parse HEAD 2>/dev/null)"

# OpenSSL is named only when it is inside the mex file
if [ -n "$sSsl" ] && [ -f "$sSsl/include/openssl/opensslv.h" ]; then
	put openssl "$(sed -n 's/^# *define  *OPENSSL_VERSION_STR  *"\(.*\)".*/\1/p' "$sSsl/include/openssl/opensslv.h")"
fi

case "$(uname -s)" in
Linux)
	sOs=$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")
	put os       "${sOs:-$(uname -sr)}"
	put libc     "$(getconf GNU_LIBC_VERSION 2>/dev/null | cut -d' ' -f2)"
	put compiler "$(${CC:-gcc} --version 2>/dev/null | head -n 1)"

	# The newest glibc symbol version the mex file refers to.  It can be
	# older than the build machine's library and is no promise: nothing
	# older than the build machine has been tried.
	put libc_asks "$(objdump -T "$sMex" | grep -o 'GLIBC_[0-9.]*' | cut -d_ -f2 | sort -u -V | tail -n 1)"

	# Shared libraries to be found at load time, less the ones MATLAB
	# brings itself
	put needs "$(objdump -p "$sMex" | awk '/NEEDED/ {print $2}' | grep -v -E '^lib(mx|mex|mat)\.so' | tr '\n' ' ' | sed 's/ $//')"
	;;
Darwin)
	put os       "$(sw_vers -productName) $(sw_vers -productVersion)"
	put compiler "$(${CC:-cc} --version 2>/dev/null | head -n 1)"
	put sdk      "$(xcrun --show-sdk-version 2>/dev/null)"

	# The oldest MacOS the mex file is built for, its deployment target.
	# MATLAB's libraries carry their release's floor on top of it.
	put macos_min "$(otool -l "$sMex" | awk '$1 == "minos" {print $2; exit}')"

	# Shared libraries to be found at load time, less the ones MATLAB
	# brings itself
	put needs "$(otool -L "$sMex" | tail -n +2 | awk '{print $1}' | grep -v -E 'lib(mx|mex|mat)\.dylib$' | tr '\n' ' ' | sed 's/ $//')"
	;;
*)
	put os       "$(uname -sr)"
	put compiler "$(${CC:-cc} --version 2>/dev/null | head -n 1)"
	;;
esac
