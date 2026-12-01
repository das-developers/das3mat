##############################################################################
# das3mat on Linux.  Included by the top level Makefile, which picks this
# file by uname.  See the Makefile for the targets.
#
# Override MATLAB_ROOT if the guess below is wrong, i.e.
#   make MATLAB_ROOT=/opt/MATLAB/R2024a

# History
#
# 2026-10-31  CF 5.1      First version
# 2026-11-29  CF 5.2, CP  das2C built with DFT=no, FFTW no longer linked
# 2026-11-30  CF 5.2, CP  das2C built with OPENSSL=source, OpenSSL linked
#                         statically
# 2026-12-01  CF 5.2, CP  Build trees named for the distribution; the mex
#                         file is built in one and copied into the package;
#                         dist and package targets
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

ifeq ($(MATLAB_ROOT),)
MATLAB_ROOT:=$(shell ls -d /usr/local/MATLAB/R20* 2>/dev/null | tail -1)
endif
ifeq ($(MATLAB_ROOT),)
$(error MATLAB_ROOT not set and no /usr/local/MATLAB/R20* found)
endif

MEX:=$(MATLAB_ROOT)/bin/mex
MATLAB:=$(MATLAB_ROOT)/bin/matlab
MEXEXT:=$(shell $(MATLAB_ROOT)/bin/mexext)

# N_ARCH names every build tree here and in das2C, and the folder make dist
# fills.  It is the distribution and its major version, rocky9.x86_64 say,
# read from /etc/os-release, which every current distribution has.  A mex
# file loads only where the C library is at least as new as the one it was
# built on, so two distributions are two builds even on one processor, and
# on machines that share a home directory they must not share a build tree.
# The name of the oldest one built is also the support floor a release can
# state.  Where there is no os-release the token is the one das2C's own
# makefiles use.
ifeq ($(N_ARCH),)
N_ARCH:=$(shell . /etc/os-release 2>/dev/null && echo $${ID}$${VERSION_ID%%.*})
ifeq ($(N_ARCH),)
N_ARCH:=$(shell uname -o)
endif
N_ARCH:=$(subst /,_,$(N_ARCH)).$(shell uname -m)
endif

##############################################################################
# das2C, a submodule built in place.  SPICE and CDF programs are not needed
# by the binding; leaving them out skips two large downloads.  DFT=no leaves
# out das2C's spectral code and with it FFTW.  FFTW is under the GPL, and a
# mex file with it inside would be too, where one without is under das2C's
# LGPL.  MATLAB has its own fft.
#
# OPENSSL=source has das2C download OpenSSL's source, check its sha256 and
# build static libraries under $(DAS2C_DEPS)/openssl, which go inside the mex
# file.  A mex file that asked for the build machine's libssl.so.3 would not
# load where the distribution has another OpenSSL series, and the file is
# meant to be passed along in a package.  It costs the first build a 53 MB
# download and a minute or so, and needs curl and perl.
#
# das2C's make does not notice a change in these options.  After changing
# them run make distclean here so that libdas3.a is compiled again.

DAS2C:=deps/das2C
DAS2C_BD:=$(DAS2C)/build.$(N_ARCH)
DAS2C_DEPS:=$(DAS2C)/deps.$(N_ARCH)
DAS2C_LIB:=$(DAS2C_BD)/libdas3.a
DAS2C_OPTS:=SPICE=no CDF=no DFT=no OPENSSL=source N_ARCH=$(N_ARCH)

# What libdas3.a needs.  The OpenSSL archives are named by path so that no
# libssl on the search path can stand in, and -ldl follows them because old
# glibc keeps dlopen() there.  Nothing of OpenSSL shows outside the mex file:
# mex exports mexFunction alone, so these copies cannot be mistaken for the
# libssl and libcrypto MATLAB loads for itself.  libexpat and libz are still
# the system's; their library names are the same on every distribution.
DAS2C_SSL:=$(DAS2C_DEPS)/openssl/lib/libssl.a $(DAS2C_DEPS)/openssl/lib/libcrypto.a
DAS2C_LINK:=$(DAS2C_SSL) -ldl -lexpat -lz -lpthread -lm

##############################################################################
# The mex file.  It is built in this machine's own tree, with its build
# record beside it, and then copied into the package for use.  The copy in
# the package may be another machine's when a home directory is shared, so
# nothing is judged by its date: all compares the two files each time.

PKG:=+das3
BD:=build.$(N_ARCH)
MEXBUILT:=$(BD)/das3mex.$(MEXEXT)
MEXOUT:=$(PKG)/private/das3mex.$(MEXEXT)
SRCS:=src/das3mex.c src/mx_src.c src/mx_cred.c src/mx_ds.c
HDRS:=src/das3mex.h

MEXFLAGS:=CFLAGS='$$CFLAGS -std=c99 -Wall -Wno-unused-function -Wno-format-truncation -Wno-stringop-truncation' -I$(DAS2C) -Isrc

.PHONY: all das2c dist package test test_offline test_network clean distclean

all: $(MEXBUILT)
	@mkdir -p $(PKG)/private
	@cmp -s $(MEXBUILT) $(MEXOUT) || cp -p $(MEXBUILT) $(MEXOUT)

# Always recurse: das2C's own make is incremental, and an edit inside the
# submodule must reach the library.  Order-only below so the mex file is
# relinked only when libdas3.a really changed.
das2c: $(DAS2C)/Makefile
	$(MAKE) -C $(DAS2C) $(DAS2C_OPTS)

$(DAS2C_LIB): | das2c

$(DAS2C)/Makefile:
	@echo "deps/das2C is empty, run: git submodule update --init"
	@false

$(MEXBUILT): $(SRCS) $(HDRS) $(DAS2C_LIB)
	@mkdir -p $(BD)
	$(MEX) $(MEXFLAGS) -outdir $(BD) -output das3mex $(SRCS) $(DAS2C_LIB) $(DAS2C_LINK)
	sh buildfiles/build_record.sh $(N_ARCH) $(MEXBUILT) $(MATLAB_ROOT) $(DAS2C) $(DAS2C_DEPS)/openssl > $(BD)/BUILD.txt

##############################################################################
# What this machine gives to a release: its mex file, the record of how that
# was built, and the license texts of the code linked into it.  The MATLAB
# code is the same on every platform and is not copied here; make package
# takes it from the source tree.
#
# make package gathers every dist.* folder present into dist/ and writes the
# toolbox file from it, see buildfiles/das3mat_package.m.  It needs MATLAB
# R2023a or later, which need not be the release that built the mex file.
#
# Files are copied over what a dist folder already holds and nothing in it
# is removed first; make clean takes the folder away.

DIST:=dist.$(N_ARCH)

dist: $(MEXBUILT)
	mkdir -p $(DIST)/licenses
	cp -p $(MEXBUILT) $(BD)/BUILD.txt $(DIST)/
	cp -p $(DAS2C)/LICENSE $(DIST)/licenses/das2C-LICENSE.txt
	cp -p $(DAS2C)/THIRD-PARTY.txt $(DIST)/licenses/das2C-THIRD-PARTY.txt
	cp -p $(DAS2C_DEPS)/openssl/LICENSE.txt $(DIST)/licenses/OpenSSL-LICENSE.txt
	@echo "$(DIST) holds:" && ls $(DIST) $(DIST)/licenses

package:
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath('buildfiles'); das3mat_package;"

##############################################################################
# Tests run inside MATLAB.  Network tests are tagged so an offline machine
# can still check the build.

test: all
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test'); assertSuccess(r);"

test_offline: all
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'offline'); assertSuccess(r);"

test_network: all
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'network'); assertSuccess(r);"

# The folder names are spelled out at the rm so that an empty variable
# cannot widen what is removed
clean:
	rm -f $(MEXOUT)
	rm -rf ./build.$(N_ARCH) ./dist.$(N_ARCH)

distclean: clean
	$(MAKE) -C $(DAS2C) $(DAS2C_OPTS) clean
