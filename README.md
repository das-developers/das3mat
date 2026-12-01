# das3mat

MATLAB bindings for the [das2C](https://github.com/das-developers/das2C)
library: stream values straight into RAM from servers using flexible
catalog nodes. No URLs embedded in user code, no hard-locked server
protocol.

## Build

Requires GNU make, a C compiler mex knows about, curl, perl, and the
expat and zlib development packages. MATLAB R2020b or later.

```bash
git clone --recursive <this repo>
make                 # builds deps/das2C, then +das3/private/das3mex.mexa64
make test            # the unit tests, some of which need the network
make test_offline    # only the ones that don't
make MATLAB_ROOT=/opt/MATLAB/R2024a   # if the guess is wrong
```

das2C is built without its FFT code, so FFTW is not needed and is not
linked; MATLAB has its own `fft`.

On Linux the first build downloads the OpenSSL source (53 MB) and builds
it into the mex file, so the file does not depend on the OpenSSL of the
machine it runs on. `make distclean` does not remove the download.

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
[ds, hdr] = das3.get(sPath, ...
   'time', {datetime(2026,6,7,23,50,0), '2026-06-08'} ...
);      % the data, in memory

das3.show(ds)                                 % what came back
ds(1).coords.time.center.values               % each dataset has coordinates
ds(1).coords.time.center.units                % and data, each a physical
fieldnames(ds(1).data)                        % dimension holding variables
t = das3.datetime(ds(1).coords.time.center.values);   % times are int64 TT2000
f = das3.broadcast(ds(1), 'frequency');       % repeated to the dataset's full shape

ds = das3.read('out.d3b');                    % the same from a stream on disk

info = das3.get(sPath, 'time', {'2026-06-07', '2026-06-08'}, ...
   'file', 'out.d3b')                         % or just save what the server sent

das3.get('site:/uiowa/juno/wav/survey', 'time', {'2021-02-21', '2021-02-22'}, ...
         'type', 'B', 'dryrun', true)         % what would be asked, no network
```

A stream holds one or more datasets, so `ds` is a struct array.  Everything
is ordinary MATLAB values once it returns: nothing is left behind in the
library to be released.

Arrays come in the order the stream sent them, so their indices read
backwards from the stream's, as `h5read` gives an HDF5 dataset: the
record index is the last dimension, and a value's components are the
first.

```matlab
size(ds(1).data.spec_dens.center.values)      % 43 x 300: 300 records of 43
B = ds(1).data.B_gse.center.values;           % 3 x N, one column a record
Bcal = K * B;                                 % a 3 x 3 matrix on every vector
plot(das3.datetime(t(:)), y(:))               % a(:) is every value in stream order
```

An array has size 1 along an index its variable does not depend on: the
frequencies of that spectrogram are 43 x 1 and its times 1 x 300, so
`amp ./ freq` works as it comes. `das3.broadcast` repeats them to the full
43 x 300 when a function needs that.

A vector always has the three components of its coordinate system, in
that system's standard order, whatever the stream sent and in whatever
order: a look direction sent as one polar angle comes back as radius 1,
that angle, and azimuth 0. `comps` names the rows and `form.info` describes
the system.

`help das3.get` has the whole layout, and how it compares with das2C and
das3py.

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
das3.expire('catalog')                        % after a node was edited
```

A catalog node is read once per session, and the copies kept in
`~/.das/cache`, shared with `das_fetch`, are used for an hour without
asking their servers. `das3.expire('catalog')` is how a change to a node
is picked up sooner.

A source may ask for a login, and may do so for only some of its data,
the newest months for one. When it asks, you are prompted. Once the
server has taken the login it is saved in `~/.das/creds`, the file
`das_fetch` uses, and not asked for again. A login is for a realm on a
server, a mission's team say, so it then serves every source that server
keeps under that realm. `das3.login(PATH, USER)` sets one up ahead of
time: it tries the login against the source and saves it if the server
takes it. `das3.credentials` lists them and `das3.logout(PATH)` forgets one.

Every function has help: `help das3.get` lists the key spellings and
options.

## License

das3mat's own code is under the MIT license, see `LICENSE`. The mex file
built from it has das2C inside, which is under the GNU Lesser General
Public License version 2.1, so a built mex file is passed along under the
LGPL's terms. See `deps/das2C/LICENSE`, and `deps/das2C/THIRD-PARTY.txt`
for the code das2C itself carries. A mex file built on Linux also has
OpenSSL inside, which is under the Apache License 2.0; the build leaves
its text at `deps/das2C/deps.<arch>/openssl/LICENSE.txt`.
