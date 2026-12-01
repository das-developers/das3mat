##############################################################################
# das3mat: MATLAB bindings for das2C
#
#   make                 build deps/das2C then +das3/private/das3mex.<mexext>
#   make dist            fill dist.<n_arch> with this machine's part of a release
#   make package         gather the dist.* folders into dist/ and a toolbox file
#   make test            offline and network unit tests via matlab -batch
#   make test_offline    only the tests that need no network
#   make test_network    only the tests that do
#   make clean           remove the mex file and this machine's build and dist folders
#   make distclean       also clean deps/das2C
#
# The work is in buildfiles/<OS>.mak, one per operating system, picked by
# uname here.  Windows uses nmake with buildfiles/windows.mak (to be written).
# Overrides such as MATLAB_ROOT=... and N_ARCH=... go on the command line.

# History
#
# 2026-10-31  CF 5.1      First version
# 2026-12-01  CF 5.2, CP  dist and package targets
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

UNAME:=$(shell uname -s)
include buildfiles/$(UNAME).mak
