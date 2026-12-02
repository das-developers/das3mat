# Building das3mat

das3mat is MATLAB code in `+das3/` and one compiled file, the mex gateway
`+das3/private/das3mex.<ext>`, which has the das2C library inside. This
page covers building that file from source and packaging a release.

## Requirements

- GNU make and a C compiler mex knows about
- curl and perl, for the OpenSSL build
- the expat and zlib development packages
- MATLAB R2017b or later, tested with R2021a through R2026b

das2C comes along as a git submodule in `deps/das2C`, so clone with
`--recursive`, or run `git submodule update --init` in a clone made
without it.

## Build and test

```bash
git clone --recursive <this repo>
make                 # builds deps/das2C, then the mex file
make test            # the unit tests, some of which need the network
make test_offline    # only the ones that don't
make test_network    # only the ones that do
make clean           # removes the mex file and this machine's build tree
make distclean       # also cleans deps/das2C
```

The makefile looks for MATLAB in the usual install place. Name it when
the guess is wrong:

```bash
make MATLAB_ROOT=/opt/MATLAB/R2024a
```

### Which MATLAB releases

The mex file is not what limits the release. The gateway is written to
MATLAB's long-standing C interface, and a file built by R2024b runs in
R2021a. MathWorks promises a mex file only for the release that built it
and later ones, so try an older release before claiming it.

The MATLAB code sets the floor, at R2017b. It uses `isfile` and
`vecnorm`, which arrived then, and `contains`, `endsWith`, `newline` and
`isstring` from R2016b. The add-on file states R2017b as its minimum, and
MATLAB will not install it on anything older.

To keep that true, new code in `+das3/`, `examples/` and
`docs/getting_started.m` stays with functions and syntax present in
R2017b. The tests run under R2021a and
later, so they do not catch a newer one; the "Introduced in" line at the
foot of a function's reference page says when it arrived. If a newer
function is worth having, raise the release in
`buildfiles/das3mat_package.m` and here.

### What goes into the mex file

- **das2C**, built from the submodule as a static library with
  `SPICE=no CDF=no DFT=no`. Without its FFT code FFTW is not needed and
  is not linked; MATLAB has its own `fft`.
- **OpenSSL**, on Linux. The first build downloads the OpenSSL source
  (53 MB), checks its sha256, and builds static libraries that go inside
  the mex file, so the file does not depend on the OpenSSL of the machine
  it runs on. `make distclean` does not remove the download.

expat and zlib are not inside. They are found on the machine at load
time, under library names that are the same on every distribution.

### Build trees

Build trees are named by `N_ARCH`. On Linux that is the distribution, its
major version and the processor, `rocky9.x86_64` for one, read from
`/etc/os-release`.

| Folder | Holds |
|---|---|
| `deps/das2C/build.<n_arch>` | das2C's objects and `libdas3.a` |
| `deps/das2C/deps.<n_arch>` | the OpenSSL source and its static libraries |
| `build.<n_arch>` | the mex file and `BUILD.txt`, the record of how it was built |

`make` builds the mex file in `build.<n_arch>` and copies it into
`+das3/private` when the two differ.

The distribution is in the name because a mex file loads only where the C
library is at least as new as the one it was built on. Two distributions
are two builds even on one processor, and machines that share a home
directory each keep their own tree. Give `N_ARCH=<name>` on the make
command line to pick the name yourself.

## Packaging a release

A release is the MATLAB code, which is the same everywhere, and one mex
file for each MATLAB platform. It is put together in two steps.

```bash
make dist            # on each build machine: fills dist.<n_arch>
make package         # once: gathers every dist.* folder into dist/
```

### make dist

Leaves that machine's part of a release in `dist.<n_arch>`:

- the mex file
- `BUILD.txt`, written when the file was linked: the operating system and
  its C library, the compiler, the MATLAB release, the das3mat and das2C
  versions, the OpenSSL version, a sha256 of the file, and the shared
  libraries it needs at load time
- `licenses/`, the license texts of the code linked into it

No MATLAB code goes into a `dist.<n_arch>` folder.

### make package

Copy the `dist.*` folders from the other build machines in beside the
local one, then run it. It needs MATLAB R2023a or later, which need not
be the release that built the mex files; R2024b is the release it is run
with. It writes, under `dist/`:

| Output | What it is |
|---|---|
| `das3mat/` | the toolbox as it will be installed |
| `das3mat-<version>.mltbx` | the add-on file MATLAB installs |
| `das3mat-<version>.zip` | the same folder, for use with `addpath` |

The toolbox holds `+das3/`, `examples/`, `README.md`, `CHANGELOG.md`,
`LICENSE`, the license texts, and `BINARIES.txt`, which repeats each
build record. Only files git tracks are taken, so editor leftovers stay
out. The source, the build files and the tests are not part of it.

Two files of `docs/` go in as something else:

- `docs/getting_started.m` becomes the live script
  `das3_getting_started.mlx` at the top of the toolbox, the page MATLAB
  opens when an install finishes. It is a plain script in git so that
  changes to it can be read. MATLAB documents no command that makes a live
  script from one, so the packager uses the editor's own function,
  `matlab.internal.liveeditor.openAndSave`. That works with no desktop in
  R2024b and not in R2021a, and the packager stops if the page is not made.
- `docs/das3_icon_blue_gold_248x168.png` is the picture the Add-On
  Manager shows.

Rules it follows:

- **One mex file per MATLAB platform.** MATLAB has a single mex file for
  all of Linux, so when several `dist.*` folders hold a Linux build the
  one from the oldest C library is taken: it loads on the most systems.
  For any other platform there must be one folder.
- **The support floor is the oldest machine built on.** The line printed
  at the end names that distribution, for the release notes.
- **A mex file must be of this source.** One built from other gateway
  source or another das2C commit is refused, as is one built from
  uncommitted source.
- **A mex file must be the one its record describes.** Its sha256 is
  compared with `BUILD.txt`, which catches a stale or partial copy of a
  folder carried between machines.
- **Toolbox files must be committed.**
- **Platforms are set from the mex files present**, so a package with
  only a Linux file installs only on Linux.

`das3mat_package('check', false)` from MATLAB, with `buildfiles/` on the
path, packages even when a check fails, for trying things out.
`help das3mat_package` has the rest.

### Licenses in a package

das3mat's own code is under the MIT license. A mex file has das2C inside,
under the GNU Lesser General Public License version 2.1, and on Linux
OpenSSL, under the Apache License 2.0, so a built mex file is passed
along under the LGPL's terms. The texts travel in the package's
`licenses/` folder.
