# das3mat

MATLAB bindings for the [das2C](https://github.com/das-developers/das2C)
library: stream values straight into RAM from servers using flexible
catalog nodes. No URLs embedded in user code, no hard-locked server
protocol.

Status: the catalog side works (browse, describe, get to a file, logins,
mirrors). Reading streams into MATLAB structures is next.

## Build

Requires GNU make, a C compiler mex knows about, and the das2C
dependencies (expat, openssl and zlib development packages). MATLAB
R2020b or later.

```bash
git clone --recursive <this repo>
make                 # builds deps/das2C, then +das3/private/das3mex.mexa64
make test            # 27 unit tests, 12 of them need the network
make test_offline    # only the ones that don't
make MATLAB_ROOT=/opt/MATLAB/R2024a   # if the guess is wrong
```

das2C is built without its FFT code, so FFTW is not needed and is not
linked; MATLAB has its own `fft`.

## Use

```matlab
addpath('/path/to/das3mat')

das3.node                                     % the root of the das catalog
das3.node('site:/')                           % the sites
das3.node('site:/uiowa/juno/wav')             % a catalog's children
das3.node('site:/uiowa/juno/wav/survey')      % a source: examples and keys

s = das3.source('site:/uiowa/juno/wav/survey');  % the same as a struct
das3.show(s)                                     % printed again

sPath = 'site:/uiowa/tracers/tracers-2/l2/msc_bac';
info = das3.get(sPath, ...
   'time', {datetime(2026,6,7,23,50,0), '2026-06-08'}, ...
   'file', 'out.d3b' ...
)       % response body to a file

das3.get('site:/uiowa/juno/wav/survey', 'time', {'2021-02-21', '2021-02-22'}, ...
         'type', 'B', 'dryrun', true)         % what would be asked, no network
```

Paths are catalog names, not web addresses. `site:` is short for
`tag:das2.org,2012:site:`, the part of the das catalog where sites publish
their data. Which server answers a request is the catalog's business: a
source may list several, and one that is down is passed over.

```matlab
das3.seed('site:/uiowa/tracers')              % start paths lower down
das3.node('tracers-2/l2')

das3.seed('./my_root.json')                   % or at a file of your own
das3.mount('./dev_node.json', 'site:/uiowa/tracers/tracers-2/l2/msc_bac')
das3.mounts                                   % a file standing in for a node

das3.config('timeout', 30, 'loglevel', 'debug')
```

A source behind a password asks for one the first time it is used. Once
the server has taken it, it is saved in `~/.das/servers`, the file
`das_fetch` uses, and not asked for again. `das3.login(PATH, USER, PASS)`
gives one ahead of time for scripts, `das3.logins` lists them and
`das3.logout(PATH)` forgets one.

Every function has help: `help das3.get` lists the key spellings and
options.
