##############################################################################
# das3mat on Windows, for the Microsoft Visual C compiler and nmake.  The
# targets are those of the top level Makefile:
#
#   nmake /f buildfiles\windows.mak                build deps\das2C, then the mex file
#   nmake /f buildfiles\windows.mak dist           fill dist.windows.x86_64
#   nmake /f buildfiles\windows.mak package        gather dist.* into dist\ and a toolbox
#   nmake /f buildfiles\windows.mak test           offline and network unit tests
#   nmake /f buildfiles\windows.mak test_offline   only the tests that need no network
#   nmake /f buildfiles\windows.mak test_network   only the tests that do
#   nmake /f buildfiles\windows.mak clean          mex file, build and dist folders
#   nmake /f buildfiles\windows.mak distclean      also clean deps\das2C
#
# Run from the top of the tree in a 64-bit Visual C++ build environment,
# that is after vcvars64.bat or in an "x64 Native Tools Command Prompt", with
# VCPKG_ROOT set to a vcpkg clone, as deps\das2C\notes\build_for_windows.md
# describes.  Override MATLAB_ROOT if the guess below is wrong, i.e.
#
#   nmake /f buildfiles\windows.mak MATLAB_ROOT=C:\opt\MATLAB\R2022b

# History
#
# 2026-12-01  CO 5.5, CP  First version
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

THIS=buildfiles\windows.mak
MAKE=nmake /nologo

!if "$(VCINSTALLDIR)"==""
!error Run from a 64-bit Visual C++ build environment, see the top of $(THIS)
!endif

# The newest release in the usual place.  for /d lists in name order and the
# last definition read wins.
!if "$(MATLAB_ROOT)"==""
_GUESS=$(TEMP)\das3mat_matlab_root.mak
!if [(for /d %d in ("$(PROGRAMFILES)\MATLAB\R20*") do @echo MATLAB_ROOT=%d) > "$(_GUESS)"]
!endif
!include "$(_GUESS)"
!if [del "$(_GUESS)"]
!endif
!endif
!if "$(MATLAB_ROOT)"==""
!error MATLAB_ROOT not set and no $(PROGRAMFILES)\MATLAB\R20* found
!endif

# call, since cmd drops the quotes of a line that starts with a quoted .bat
MEX=call "$(MATLAB_ROOT)\bin\mex.bat"
MATLAB="$(MATLAB_ROOT)\bin\matlab.exe"
MEXEXT=mexw64

# mex is told which compiler to use rather than taking the one mex -setup
# chose, which may be MinGW.  das2C and its dependencies are built with
# Visual C++, so the mex file is too.  vcvars64.bat says which.
!if "$(MEXOPTS)"==""
!  if "$(VISUALSTUDIOVERSION)"=="17.0"
MEXOPTS=$(MATLAB_ROOT)\bin\win64\mexopts\msvc2022.xml
!  elseif "$(VISUALSTUDIOVERSION)"=="16.0"
MEXOPTS=$(MATLAB_ROOT)\bin\win64\mexopts\msvc2019.xml
!  else
!    error Visual Studio $(VISUALSTUDIOVERSION) has no mex options file here, set MEXOPTS
!  endif
!endif

# N_ARCH names the build and dist folders, as on the other systems.  On
# Linux the build machine's C library sets how old a system the mex file
# loads on, and on the Mac the deployment target does.  Here nothing at build
# time sets a floor below MATLAB's own: the C runtime the mex file asks for,
# the Universal CRT, is part of Windows 10 and later, and VCRUNTIME140.dll
# comes with MATLAB.  So one name serves every build.
!if "$(N_ARCH)"==""
N_ARCH=windows.x86_64
!endif

##############################################################################
# das2C, a submodule built in place by its own windows.mak.  The settings
# are those of Linux.mak: no SPICE or CDF programs, and DFT=no to leave FFTW,
# which is GPL, out of the mex file.  das2C's build folder is build.windows
# whatever N_ARCH is.
#
# OpenSSL, expat, zlib and pthreads4w come from vcpkg, at the versions
# das2C's vcpkg.json baseline names, as static libraries built for the DLL
# C runtime (/MD), the one MATLAB's mex options use.  All four go inside the
# mex file, which needs no DLL beyond Windows' and MATLAB's.  vcpkg builds
# fftw3 too, it is in vcpkg.json, but nothing links it.
#
# das2C's nmake does not notice a change in these options.  After changing
# them run distclean here so that libdas3.lib is compiled again.

DAS2C=deps\das2C
DAS2C_BD=$(DAS2C)\build.windows
DAS2C_LIB=$(DAS2C_BD)\libdas3.lib
DAS2C_OPTS=DFT=no

DEP=$(DAS2C_BD)\vcpkg_installed\x64-windows-static-md
DEP_LIB=$(DEP)\lib

# Library names that vary with the vcpkg version, as in das2C's windows.mak.
# They can be read only once vcpkg has run, so all runs nmake again for the
# mex file after das2C is built.
!if exist($(DEP_LIB)\libexpatMD.lib)
EXPAT_LIB=$(DEP_LIB)\libexpatMD.lib
!else
EXPAT_LIB=$(DEP_LIB)\libexpat.lib
!endif
!if exist($(DEP_LIB)\zs.lib)
ZLIB_LIB=$(DEP_LIB)\zs.lib
!else
ZLIB_LIB=$(DEP_LIB)\zlib.lib
!endif

DAS2C_LINK=$(EXPAT_LIB) $(ZLIB_LIB) $(DEP_LIB)\libssl.lib $(DEP_LIB)\libcrypto.lib \
 $(DEP_LIB)\pthreadVC3.lib Advapi32.lib User32.lib Crypt32.lib ws2_32.lib

##############################################################################
# The mex file.  It is built in this machine's own tree, with its build
# record beside it, and then copied into the package for use.  fc compares
# the two each time, nothing is judged by date.  The package path is quoted
# wherever cmd sees it: to copy, an unquoted +das3 means "append das3".

PKG=+das3
BD=build.$(N_ARCH)
MEXBUILT=$(BD)\das3mex.$(MEXEXT)
MEXOUT=$(PKG)\private\das3mex.$(MEXEXT)
SRCS=src\das3mex.c src\mx_src.c src\mx_cred.c src\mx_ds.c
HDRS=src\das3mex.h

MEXFLAGS=-f "$(MEXOPTS)" -I$(DAS2C) -Isrc

RECORD=powershell -NoProfile -ExecutionPolicy Bypass -File buildfiles\build_record.ps1

all: das2c
	$(MAKE) /f $(THIS) _mex
	@if not exist "$(PKG)\private" mkdir "$(PKG)\private"
	@fc /b $(MEXBUILT) "$(MEXOUT)" >nul 2>nul || copy /y $(MEXBUILT) "$(MEXOUT)" >nul

# Always recurse: das2C's nmake is incremental, and an edit inside the
# submodule must reach the library.
das2c:
	@if not exist $(DAS2C)\buildfiles\windows.mak (echo deps\das2C is empty, run: git submodule update --init & exit 3)
	cd $(DAS2C) && $(MAKE) /f buildfiles\windows.mak $(DAS2C_OPTS) build_dep static

_mex: $(MEXBUILT)

$(MEXBUILT): $(SRCS) $(HDRS) $(DAS2C_LIB)
	@if not exist $(BD) mkdir $(BD)
	$(MEX) $(MEXFLAGS) -outdir $(BD) -output das3mex $(SRCS) $(DAS2C_LIB) $(DAS2C_LINK)
	$(RECORD) $(N_ARCH) $(MEXBUILT) "$(MATLAB_ROOT)" $(DAS2C) $(DEP)\include > $(BD)\BUILD.txt

##############################################################################
# What this machine gives to a release: its mex file, the record of how that
# was built, and the license texts of the code linked into it.  On Windows
# that is das2C, OpenSSL, expat, zlib and pthreads4w; vcpkg keeps each
# package's license as share\<name>\copyright.  See Linux.mak for the rest.

DIST=dist.$(N_ARCH)

dist: all
	@if not exist $(DIST)\licenses mkdir $(DIST)\licenses
	copy /y $(MEXBUILT) $(DIST) >nul
	copy /y $(BD)\BUILD.txt $(DIST) >nul
	copy /y $(DAS2C)\LICENSE $(DIST)\licenses\das2C-LICENSE.txt >nul
	copy /y $(DAS2C)\THIRD-PARTY.txt $(DIST)\licenses\das2C-THIRD-PARTY.txt >nul
	copy /y $(DEP)\share\openssl\copyright $(DIST)\licenses\OpenSSL-LICENSE.txt >nul
	copy /y $(DEP)\share\expat\copyright $(DIST)\licenses\expat-COPYING.txt >nul
	copy /y $(DEP)\share\zlib\copyright $(DIST)\licenses\zlib-LICENSE.txt >nul
	copy /y $(DEP)\share\pthreads\copyright $(DIST)\licenses\pthreads4w-LICENSE.txt >nul
	@echo $(DIST) holds: & dir /b $(DIST) $(DIST)\licenses

package:
	$(MATLAB) -sd "$(MAKEDIR)" -batch "addpath('buildfiles'); das3mat_package;"

##############################################################################
# Tests run inside MATLAB.  matlab.exe -batch waits for MATLAB to finish and
# passes on its exit code.

test: all
	$(MATLAB) -sd "$(MAKEDIR)" -batch "addpath(pwd); r = runtests('das3test'); assertSuccess(r);"

test_offline: all
	$(MATLAB) -sd "$(MAKEDIR)" -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'offline'); assertSuccess(r);"

test_network: all
	$(MATLAB) -sd "$(MAKEDIR)" -batch "addpath(pwd); r = runtests('das3test', 'Tag', 'network'); assertSuccess(r);"

# The folder names are spelled out at the rmdir so that an empty macro
# cannot widen what is removed
clean:
	-if exist "$(MEXOUT)" del /q "$(MEXOUT)"
	-if exist build.$(N_ARCH) rmdir /s /q build.$(N_ARCH)
	-if exist dist.$(N_ARCH) rmdir /s /q dist.$(N_ARCH)

distclean: clean
	cd $(DAS2C) && $(MAKE) /f buildfiles\windows.mak $(DAS2C_OPTS) clean
