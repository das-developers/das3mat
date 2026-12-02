# das3mat

MATLAB bindings for the [das2C](https://github.com/das-developers/das2C)
library: stream values straight into RAM from servers using flexible
catalog nodes. No URLs embedded in user code, no hard-locked server
protocol.

[![View das3mat on File Exchange](https://www.mathworks.com/matlabcentral/images/matlab-file-exchange.svg)](https://www.mathworks.com/matlabcentral/fileexchange/185354-das3mat)

![MATLAB Live Script das3mat screenshot](docs/das3mat_live_script.png)

[Open in MATLAB Online](https://matlab.mathworks.com/open/fileexchange/v1?id=185354)

## Build

```bash
git clone --recursive <this repo>
make                 # builds deps/das2C, then +das3/private/das3mex.mexa64
make test            # the unit tests, some of which need the network
```

[docs/building.md](docs/building.md), in the source repository, has the
requirements, the other make targets, what is inside the mex file, and
how a release is packaged as a MATLAB add-on.

## Examples

The scripts in `examples/` are a tutorial. Each one picks up where the
last ends, and none of them needs a login.

| Script | What it shows |
|---|---|
| `ex01_cat_list.m` | Finding data sources in the catalog |
| `ex02_src_info.m` | What a data source offers, and checking a request before sending it |
| `ex03_first_plot.m` | Reading data and plotting it: lines, a spectrum, a spectrogram |

Installed as an add-on, das3mat opens a getting-started page that draws a
first plot. `open das3_getting_started.mlx` brings that page back.

The scripts are meant to be taken a step at a time as live scripts:

1. Run `das3.examples`. It copies the scripts to a folder named
   `das3_examples` in the current folder and opens the first one. An
   installed add-on is kept in a folder MATLAB does not show, and the
   copies are yours to change. `das3.examples('some/folder')` puts them
   elsewhere.
2. In the Current Folder browser, open that folder, right-click
   `ex01_cat_list.m` and choose **Open as Live Script**. Opening the
   file in the Editor offers the same in a banner above the code.
3. On the Live Editor tab press **Run and Advance**. It runs the section
   the cursor is in, shows that section's output, plots included, and
   moves to the next. Read the text, look at the output, press it again.
4. Change something and rerun a section: the path to list, the source,
   the time range.

They are ordinary `.m` files, so typing `ex01_cat_list` runs one from top
to bottom, and they read well in any editor. If you save one from the
Live Editor it is written as a separate `.mlx` file beside the original.

## Use

```matlab
addpath('/path/to/das3mat')

das3.node                                     % the root of the das catalog
das3.node('site:/')                           % the sites
das3.node('site:/uiowa/juno/wav')             % a catalog's children
das3.node('site:/uiowa/juno/wav/survey')      % a source: examples and keys
das3.list('site:/uiowa/juno')                 % every source under a point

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

Catalog names are URIs ([RFC 3986](https://www.rfc-editor.org/rfc/rfc3986)).
The das catalog's are in the `tag` scheme of
[RFC 4151](https://www.rfc-editor.org/rfc/rfc4151), which lets anyone who
has held a domain name coin names under it with no central authority to
ask. Names in other URI schemes work too, a DOI for one.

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
