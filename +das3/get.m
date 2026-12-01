function [varargout] = get(sPath, varargin)
% DAS3.GET  Get data from a data source
%
%   ds = das3.get(PATH, KEY, VALUE, ...)         the data, in memory
%   [ds, hdr] = das3.get(PATH, ...)              and the stream's description
%   das3.get(PATH, KEY, VALUE, ...)              print what came back
%   info = das3.get(PATH, ..., 'file', FILE)     response body to a file
%   info = das3.get(PATH, ..., 'dryrun', true)   resolve only, no network
%   das3.get(PATH, ..., 'dryrun', true)          print what it resolved to
%
% PATH is a catalog path, see das3.node.  With no keys at all the source's
% example 0 is run, so a bare das3.get(PATH) always yields something.
%
% Keys are the source's interface keys, listed by das3.source(PATH), and
% the library accepts these shortcut spellings:
%
%   'time', {A, B}        a coordinate range: minimum and maximum, and a
%                         third item sets the resolution or interval,
%                         whichever the source has.  A and B may be text or
%                         datetime; an empty item skips that bound
%   'time', A             the span A denotes: a day, an hour, a year
%   'time.min', A         one property, section prefix optional
%   'lfdr', {'Ex', 'Ew'}  several values for a key the source lists as
%                         taking a list
%   'lshell'              a bare key toggles a boolean on (as the last
%                         argument; write 'lshell=true' before other keys)
%   'csv'                 select an output format group
%   'KEY=VALUE'           das_fetch spelling, passed through
%   'example', N  or  N   start from the maintainer's example N
%
% Options, taken out of the key list:
%
%   'file', FILE          write the response body to FILE untouched: a das
%                         stream, CSV, CDF or raw packets, whatever the
%                         source produces.  Returns a struct with source,
%                         file, mime, bytes, status.
%   'dryrun', true        do not contact the server.  Returns what the
%                         request resolved to: source URI, example label,
%                         the media type it would produce, and the keys as
%                         the source read them, each with a verdict and,
%                         when bad, the reason.  ok says whether a request
%                         could be sent and why says what stops it.  A dry
%                         run reports problems instead of raising them.
%   'accept', TYPES       when PATH is a collection, the media types you
%                         can read, default das streams in any form.  An
%                         item without a '/' matches anywhere in a type,
%                         so 'csv' finds text/csv
%   'raw', {NAME, VALUE}  a protocol parameter sent as is, bypassing the
%                         interface.  Ties the script to one server's API;
%                         prefer keys
%   'timeout', SEC        connection timeout for this request
%   'quiet', true         no progress messages
%
% Which server answers is not your concern and is not reported.  A source
% may be served from several; they are tried in turn, one that fails is
% tried last for the next ten minutes, and a warning says when that
% happened.  A server that says the request or the login is wrong ends the
% search, its mirrors would say the same.
%
% A password prompt appears if the source needs a login that das3 does not
% have, unless das3.config('prompt', false).  Once the server takes it the
% login is saved and not asked for again, see das3.login.
%
% What comes back in memory
%
% ds is a struct array, one element per dataset in the stream; a
% spectrogram whose frequencies change part way is two.  das3.show(ds)
% prints them.  hdr describes the stream they came in: type, version,
% props, and source, the catalog name of the source that answered.  Each
% dataset has
%
%   name, group, id   what the stream calls it
%   rank, shape       its indices, [16 47 4] for a stream's i:4, j:47,
%                     k:16.  The last one counts records, see below
%   plot              the kind of plot it was made for, 'cartesian2d'
%   props             its properties, see below
%   coords, data      its dimensions, by name.  Coordinate names are in
%                     lower case whatever the stream has, so that it is
%                     ds.coords.time from every source.  Data names are
%                     as the stream has them, ds.data.B_gse
%
% A dimension is a physical quantity: time, frequency, a magnetic field.
% ds(1).coords.time is one, ds(1).data.Bx another.  Each has name (as the
% stream spells it), physdim (the quantity, when the name is something
% else: two dimensions named Bx and By are both 'B'), axis ({'x'}, the plot
% axes it goes with), primary (false for a coordinate that only annotates
% the others), props, and its variables, one per role:
%
%   ds(1).coords.time.center       the values people usually mean
%   ds(1).coords.time.reference    with .offset, how a waveform's times
%   ds(1).coords.time.offset       are sent: a start time and a step
%   ds(1).data.Bx.center
%   ds(1).data.Bx.std_dev          and whatever else the stream has
%
% roles lists the ones a dimension has.  When a coordinate comes as
% reference and offset with no center, das3 adds them up and gives you the
% center as well (its derived field is true).
%
% A variable has
%
%   values    the array.  It has one dimension for each index of the
%             dataset, in the order of shape, of size 1 where the
%             variable does not depend on that index, and the sizes of
%             a value's components in front.  So it is neither the
%             dataset's shape nor a bare list: see "The size of values"
%   varies    which of the dataset's indices it depends on, one flag
%             each, in the order of shape: [true false] for the
%             frequencies of a spectrogram, [false true] for its times
%   intern    the sizes of a value's components as they are in values:
%             [] for a plain number, 3 for a vector, [3 3] for a matrix
%   extern    its size along each index of the dataset, in the order of
%             shape, 1 where it does not vary.  [intern extern] is the
%             size of values with no size of 1 dropped from the end
%   units     'nT', 'V**2 m**-2 Hz**-1'; 'TT2000' for times
%   fill      the value that marks "no data" in values
%   type      what the stream held: 'float', 'time', 'text', 'bytes'.
%             Says what values is without looking: a numeric array, or
%             for 'text' and 'bytes' a cell array
%   form      what kind of quantity a value is: form.kind is 'vector',
%             form.frame its frame, form.system its component system,
%             and so on.  form.info says in words what the components of
%             that system are, see "Vectors and rotations"
%   comps     names of a value's components, {'r';'theta';'phi'}, laid
%             out as the components are in values
%   symbols   the same as symbols, for plot labels: Greek letters where
%             comps spells a name out
%   derived   true if das3 computed it
%   props
%
% The size of values.  There is one rule.  Values are in the order the
% stream sent them, and MATLAB counts through memory first index fastest
% where a das stream counts last index fastest, so the indices read
% backwards here: the stream's (i, j, k) is MATLAB's (k, j, i).  It is the
% way h5read gives an HDF5 dataset written by C or Python.  From it:
%
%   records are last      300 records of 43 frequencies are 43 x 300, and
%                         record n is values(:, n).  One index alone is a
%                         column, 300 x 1
%   components are first  a vector at each of 300 times is 3 x 300, ready
%                         for K * B and vecnorm(B).  mean and filter want
%                         telling: mean(B, 2)
%   a matrix is (J, I)    a rotation matrix sent as R[I][J], row then
%                         column, is the page values(:, :, n) transposed.
%                         R(:, :, n).' * v rotates v, and pagetranspose
%                         turns them all
%   a(:) is stream order  every value, record after record
%
% An array has size 1 along an index its variable does not depend on.  In
% that spectrogram frequency is 43 x 1, time 1 x 300 and the amplitudes
% 43 x 300, so expressions like amp ./ freq just work.  Do not assume a
% dimension goes with one index: sweep times can depend on two, and
% varies is what says.  MATLAB shows no size of 1 at the end of an array,
% so a time that follows the records of a 16 x 47 x 4 dataset is
% 1 x 1 x 4, while an angle that follows its first index is 16 x 1.
% extern has them all, [16 1 1] for that angle, and intern the sizes of
% the components in front.
%
% When arrays have to match element for element, das3.broadcast(ds(1),
% 'frequency') gives the 43 x 300 one, the frequencies repeated at every
% time.  It is a copy the size of the data, so it is made when asked for.
%
% If you know das2C or das3py, for energies that depend on j alone in a
% dataset of i:4, j:47, k:16:
%
%   das2C     an array of 47, and a variable that maps it to index j
%   das3py    .array is 4 x 47 x 16, repeated over i and k as a view
%             that costs nothing; .unique says j
%   here      values is 1 x 47 and varies says j.  das3.broadcast makes
%             the 16 x 47 x 4, which in MATLAB is a real copy
%
% Vectors and rotations.  A stream may send a vector's components in any
% order and may leave some out: sixteen look directions as sixteen polar
% angles and nothing more.  That is the stream's economy and stays there.
% Here a vector or a position always has the three components of its
% system and a rotation all of its elements, in the system's standard
% order, so B(1, :) is the same component from every source:
%
%   left out     a component the stream did not send is 0, except a
%                radius, which is 1.  Angles alone are unit vectors
%   system       the stream's, form.system.  Spherical stays spherical;
%                nothing is converted
%   angles       are in degrees, always
%   units        are those of the lengths.  '' for unit vectors made of
%                angles alone, whatever the stream called the angles
%   quaternion   w, x, y, z: the scalar first
%   matrix       3 x 3 pages, (J, I) as above
%
% comps names the rows and form.info describes the system in a few
% sentences: which angle is which and measured from where, or for a
% rotation which way it goes and how to apply it.
%
% Values keep the type the stream gave them, single, int16 and so on.
% Where there is no data a floating point array holds NaN; an integer
% array holds its fill.  Records of differing length are padded with fill
% to the longest.  Text is a cell array of char, string() makes a string
% array of it, and binary values are a cell array of uint8 rows.  Complex
% numbers are MATLAB's own, whether the stream sent real and imaginary
% parts or magnitude and phase; form.system says which.
%
% Times are int64 TT2000, nanoseconds with leap seconds counted, whatever
% the stream held.  das3.datetime makes datetimes of them, das3.tt2000
% goes the other way.
%
% Properties are a struct array, one record each with name, value and
% units, the value a number, a logical, text, or for a time int64 TT2000.
% das3.prop looks one up by name:
%
%   das3.prop(ds(1).coords.frequency, 'scaleType')
%   {hdr.props.name}                 the names
%   struct2table(hdr.props)          all of them, to look at
%
% Everything here is made of structs, cells, text and numbers and nothing
% newer, so save() puts all of it in a MAT file that SciPy, Octave or IDL
% can read.
%
% Errors: das3:node (no such path), das3:query (the source or the server
% refused the request), das3:auth, das3:server, das3:io.
%
% See also das3.read, das3.show, das3.broadcast, das3.prop, das3.datetime, das3.source

% History
%
% 2026-10-31  CF 5.1      First version, as das3.query
% 2026-11-29  CF 5.2, CP  Renamed das3.get; a dry run says ok and why;
%                         returns datasets in memory
% 2026-11-30  CF 5.2, CP  A dry run with no output prints the readable form
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	[lKeys, sOpts, sLocal] = reqargs(varargin{:});

	if sLocal.dryrun
		r = das3mex('explain', char(sPath), lKeys, sOpts);
		if nargout == 0
			das3.show(r);
			return
		end
		varargout{1} = r;
		return
	end
	if ~isempty(sLocal.file)
		varargout{1} = das3mex('get', char(sPath), lKeys, sOpts, sLocal.file);
		return
	end

	r = das3mex('get', char(sPath), lKeys, sOpts, '');
	hdr = r.stream;
	hdr.source = r.source;
	if nargout == 0
		das3.show(r.datasets, hdr);
		return
	end
	varargout{1} = r.datasets;
	varargout{2} = hdr;
end
