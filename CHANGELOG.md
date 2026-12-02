# das3mat changes

das3mat reads das catalogs and das streams into MATLAB through das2C.

Newest release first.


## 0.2.1 - 2026-12-02

Built on das2C 3.0.9.

### Behavior

- On a platform with no compiled gateway the error is `das3:nomex`, which
  names the platform and the file it needs.

### API

- `das3.examples` copies the tutorial scripts out of an installed add-on to
  a folder of the user's and opens the first.

### Build

- `make dist` and `make package` gather a release and write the MATLAB
  add-on file, `dist/das3mat-<version>.mltbx`.

- The add-on has an icon, and installing it opens a getting-started live
  script that draws a first plot.

- Build and packaging instructions are in `docs/building.md`.

- Linux build trees are named for the distribution, `build.rocky9.x86_64`
  for one, and the mex file is copied from there into `+das3/private`.

- The Apple silicon mex file builds with OpenSSL inside, targeting MacOS
  12.6; tested on MacOS 15.6 with R2026b.

- Mac build trees are named for the deployment target, `macos12.arm64`,
  and `make dist` works there.

- The Windows mex file builds with Visual C++ and nmake,
  `buildfiles\windows.mak`, with OpenSSL, expat, zlib and pthreads4w inside;
  tested on Windows 11 with R2022a and R2022b.


## 0.2.0 - 2026-12-01

Built on das2C 3.0.9.

### Behavior

- Credentials are kept by server and realm in `~/.das/creds`, so one login
  serves every source a server keeps under that realm.

- `das3.login` tries the credentials on the source and saves them only if
  the server takes them.

- Login prompts name the catalog path and the realm, not the server.

- A dry run of `das3.get` with no output prints the readable form.

### API

- `das3.list` lists every item under a catalog path.

- `das3.credentials` replaces `das3.logins`.

- `das3.logout` takes a catalog path, or records from `das3.credentials`.

### Examples

- `examples/` holds a three part tutorial: finding sources, what a source
  offers, and a first plot.


## 0.1.0 - 2026-11-30

Not tagged, ends at commit 30705d3.  Built on das2C 3.0.8 plus four commits.

- Catalog: `das3.node`, `source`, `seed`, `mount`, `expire`, and logins.

- Data: `das3.get` and `das3.read` into memory, record index last, vectors
  whole.

- The Linux mex file has OpenSSL inside.
