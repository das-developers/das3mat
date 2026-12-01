##############################################################################
# das3mat on MacOS.  Included by the top level Makefile, which picks this
# file by uname.  See the Makefile for the targets.
#
# Override MATLAB_ROOT if the guess below is wrong, i.e.
#   make MATLAB_ROOT=/Applications/MATLAB_R2024a.app
#
# mex looks for Xcode's license acceptance.  With only the Command Line
# Tools installed, set it once per user:
#   defaults write com.apple.dt.Xcode IDEXcodeVersionForAgreedToGMLicense 16.0

# History
#
# 2026-10-31  CF 5.1      First version, never run
# 2026-11-29  CF 5.2, CP  das2C built with DFT=no, no FFTW; still not run
# 2026-12-01  CO 5.5, CP  OpenSSL built from source and linked statically, no
#                         Homebrew, one MacOS deployment target for all
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

ifeq ($(MATLAB_ROOT),)
MATLAB_ROOT:=$(shell ls -d /Applications/MATLAB_R20*.app 2>/dev/null | tail -1)
endif
ifeq ($(MATLAB_ROOT),)
$(error MATLAB_ROOT not set and no /Applications/MATLAB_R20*.app found)
endif

MEX:=$(MATLAB_ROOT)/bin/mex
MATLAB:=$(MATLAB_ROOT)/bin/matlab
MEXEXT:=$(shell $(MATLAB_ROOT)/bin/mexext)

# Same architecture token the das2C and mgf-toolkit makefiles use
ifeq ($(N_ARCH),)
N_ARCH:=$(shell uname -s).$(shell uname -m)
N_ARCH:=$(subst /,_,$(N_ARCH))
endif

# Oldest MacOS that loads the mex file, used for das2C, OpenSSL and mex.
# Native Apple silicon MATLAB starts at R2023b, which needs MacOS 12.6.
MACOSX_DEPLOYMENT_TARGET?=12.6
export MACOSX_DEPLOYMENT_TARGET

##############################################################################
# das2C, a submodule built in place.  The SPICE and CDF programs are not
# needed.  DFT=no leaves out FFTW, which is GPL; MATLAB has fft.
#
# OPENSSL=source builds static OpenSSL libraries, so the mex file runs on
# Macs without Homebrew.  Nothing from Homebrew is on the search paths, a
# das2C installed there would shadow the submodule's headers.

DAS2C:=deps/das2C
DAS2C_BD:=$(DAS2C)/build.$(N_ARCH)
DAS2C_DEPS:=$(DAS2C)/deps.$(N_ARCH)
DAS2C_LIB:=$(DAS2C_BD)/libdas3.a
DAS2C_OPTS:=SPICE=no CDF=no DFT=no OPENSSL=source N_ARCH=$(N_ARCH)

# OpenSSL archives are named by path so no other libssl can stand in.
# -lexpat finds MATLAB's libexpat, as mex searches bin/maca64 first.
DAS2C_SSL:=$(DAS2C_DEPS)/openssl/lib/libssl.a $(DAS2C_DEPS)/openssl/lib/libcrypto.a
DAS2C_LINK:=$(DAS2C_SSL) -lexpat -lz -lpthread -lm

##############################################################################
# The mex file

PKG:=+das3
MEXOUT:=$(PKG)/private/das3mex.$(MEXEXT)
SRCS:=src/das3mex.c src/mx_src.c src/mx_cred.c src/mx_ds.c
HDRS:=src/das3mex.h

MEXFLAGS:=MACOSX_DEPLOYMENT_TARGET=$(MACOSX_DEPLOYMENT_TARGET) \
 CFLAGS='$$CFLAGS -std=c99 -Wall -Wno-unused-function' -I$(DAS2C) -Isrc

.PHONY: all das2c test test_offline test_network clean distclean

all: $(MEXOUT)

# Always recurse: das2C's own make is incremental, and an edit inside the
# submodule must reach the library.  Order-only below so the mex file is
# relinked only when libdas3.a really changed.
das2c: $(DAS2C)/Makefile
	$(MAKE) -C $(DAS2C) $(DAS2C_OPTS)

$(DAS2C_LIB): | das2c

$(DAS2C)/Makefile:
	@echo "deps/das2C is empty, run: git submodule update --init"
	@false

$(MEXOUT): $(SRCS) $(HDRS) $(DAS2C_LIB)
	@mkdir -p $(PKG)/private
	$(MEX) $(MEXFLAGS) -outdir $(PKG)/private -output das3mex $(SRCS) $(DAS2C_LIB) $(DAS2C_LINK)

##############################################################################
# Tests run inside MATLAB.  Network tests are tagged so an offline machine
# can still check the build.

test: $(MEXOUT)
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test'); assertSuccess(r);"

test_offline: $(MEXOUT)
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'offline'); assertSuccess(r);"

test_network: $(MEXOUT)
	$(MATLAB) -nodisplay -nosplash -sd $(CURDIR) -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'network'); assertSuccess(r);"

clean:
	rm -f $(MEXOUT)

distclean: clean
	$(MAKE) -C $(DAS2C) $(DAS2C_OPTS) distclean
