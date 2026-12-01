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
#                         Homebrew, one MacOS deployment target for all;
#                         build trees named for it, dist target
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

# Oldest MacOS that loads the mex file, used for das2C, OpenSSL and mex.
# Native Apple silicon MATLAB starts at R2023b, which needs MacOS 12.6.
MACOSX_DEPLOYMENT_TARGET?=12.6
export MACOSX_DEPLOYMENT_TARGET

# N_ARCH names every build tree here and in das2C, and the folder make dist
# fills.  It is named for the deployment target, macos12.arm64 say, since on
# the Mac that sets the floor and the build machine does not.
ifeq ($(N_ARCH),)
N_ARCH:=macos$(firstword $(subst ., ,$(MACOSX_DEPLOYMENT_TARGET))).$(shell uname -m)
endif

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
# The mex file, built in this machine's tree with its build record beside
# it, then copied into the package when the two differ.

PKG:=+das3
BD:=build.$(N_ARCH)
MEXBUILT:=$(BD)/das3mex.$(MEXEXT)
MEXOUT:=$(PKG)/private/das3mex.$(MEXEXT)
SRCS:=src/das3mex.c src/mx_src.c src/mx_cred.c src/mx_ds.c
HDRS:=src/das3mex.h

MEXFLAGS:=MACOSX_DEPLOYMENT_TARGET=$(MACOSX_DEPLOYMENT_TARGET) \
 CFLAGS='$$CFLAGS -std=c99 -Wall -Wno-unused-function' -I$(DAS2C) -Isrc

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
# This machine's part of a release: the mex file, its build record, and the
# license texts of what is linked into it.  make package gathers every
# dist.* folder, see buildfiles/das3mat_package.m.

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

# Folder names spelled out so an empty variable cannot widen the rm
clean:
	rm -f $(MEXOUT)
	rm -rf ./build.$(N_ARCH) ./dist.$(N_ARCH)

distclean: clean
	$(MAKE) -C $(DAS2C) $(DAS2C_OPTS) distclean
