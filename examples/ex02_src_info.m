%% das3 example 2: What a data source offers
% A data source is asked for data with the function:
%
%   das3.get(PATH, KEY1, VALUE1, KEY2, VALUE2, ...)
%
% PATH is the catalog path of the data source, the kind of name that
% das3.list prints in example 1.  It is a URI, a Uniform Resource
% Identifier (RFC 3986): it names the source and says nothing of which
% server holds the data.  The catalog knows that, and can change it
% without your scripts changing.  Example 1 has more on these names.
%
% The items after PATH are query keys and their values.  Together they
% say which part of the data to send, a time range for one, which
% variables to include and what format to send them in.
%
% The query keys a data source understands are given by its catalog
% entry.  This example reads the entry for one source, first as printed
% text and then as data, and ends by checking requests without sending
% them.
%
% Nothing here reads data and nothing asks for a login.  Run the file
% whole, or a section at a time with Run Section in the editor.
% publish('ex02_src_info') makes a web page of it, output included.
%
% The source is the TRACERS-2 Level 2 magnetic field.  sSrc can be any
% path that das3.list prints, see ex01_cat_list.

sSrc = 'site:/uiowa/tracers/tracers-2/l2/mag_16sps_full';

%% The printed form
% das3.source prints the entry.  "examples" are ready made requests the
% source's author chose.  "coords" are the keys that select by coordinate,
% nearly always a time range.  "data" are the keys that choose which
% variables are sent, and "options" whatever else this source lets you
% choose.  Req says a key has to be given.

das3.source(sSrc)

%% The same thing as data
% With an output das3.source returns a struct, so a program can read what
% a person reads above.

s = das3.source(sSrc);

fprintf('\nThe source as a struct:\n\n');
fprintf('  Title:     %s\n', s.title);
fprintf('  Produces:  %s\n', s.mime);
fprintf('  Served by: %s\n', strjoin(s.servers, [newline '             ']));

%% Its examples
% Each example is a label and the keys that reproduce it.  They are worth
% a look before writing a request of your own: an example is a time range
% the author knows has data in it.  Examples count from 0.

nWide = max(cellfun(@length, {s.examples.label}));

fprintf('\nIts examples:\n\n');
for i = 1:numel(s.examples)
	fprintf('  %d  %-*s  %s\n', i - 1, nWide, s.examples(i).label, ...
		strjoin(s.examples(i).keys, '  '));
end

%% Its query keys
% s.coords, s.data and s.options have one element per key.  What a key
% allows is in its type and three more fields: values holds the choices
% of a list, min and max the ends of a range.  Keys marked fixed are facts
% about the data, its units for one, and are not for setting.

sKeys = [s.coords; s.data; s.options];
sKeys = sKeys(~[sKeys.fixed]);

fprintf('\nThe keys that can be set:\n\n');
for k = sKeys'
	if ~isempty(k.values)
		sAllows = ['one of ' strjoin(k.values, ', ')];
	elseif ~isempty(k.min) || ~isempty(k.max)
		sAllows = [k.min ' to ' k.max];
	elseif strcmp(k.type, 'boolean')
		sAllows = 'true or false';
	else
		sAllows = 'any';
	end
	if ~isempty(k.default), sAllows = [sAllows ', default ' k.default]; end
	sNeed = '';
	if k.required, sNeed = '  (required)'; end
	fprintf('  %-40s %-8s %s%s\n', k.key, k.type, sAllows, sNeed);
end

%%
% The section name in front may be left off when what remains is still
% one key, so 'time.min' for 'coords.time.min'.

%% Will it ask for a login?
% Some sources hold data back, often only the newest.  The entry says so,
% and may name the realm: the group the login is for, which is what the
% login prompt shows.  das3.login takes care of it ahead of time; without
% that das3.get asks when the server does.

if ~s.authrequired
	fprintf('\nOpen to all\n');
elseif isempty(s.authrealm)
	fprintf('\nMay ask for a login, the server says for which realm\n');
else
	fprintf('\nMay ask for a login, realm "%s"\n', s.authrealm);
end

%% One path, several sources
% The path names a source set: one kind of data, served one or more ways.
% das3.source and das3.get pick a member this software can read.
% das3.node returns the set itself, and its children are the members.

sSet = das3.node(sSrc);

fprintf('\nThe members of the source set:\n\n');
for k = sSet.children'
	sNote = '';
	if ~k.loadable, sNote = '   (not readable by das3mat)'; end
	fprintf('  %-8s %-14s%s\n', k.name, k.type, sNote);
	if ~isempty(k.provides), fprintf('      %s\n', k.provides{:}); end
end

%% Check a request before sending it
% 'dryrun' makes das3.get stop short of the server and say what it would
% have asked for.  Here it is for example 0.

fprintf('\nA dry run of example 0:\n\n');
das3.get(sSrc, 'example', 0, 'dryrun', true)

%%
% With an output the answer comes back as data.  That shows what each
% example would produce without running any of them.

fprintf('\nWhat each example produces:\n\n');
for i = 1:numel(s.examples)
	r = das3.get(sSrc, 'example', i - 1, 'dryrun', true);
	fprintf('  %d  %-*s  %s\n', i - 1, nWide, r.label, r.mime);
end

%%
% A misspelled key is caught the same way, before any time is spent
% waiting on a server.

r = das3.get(sSrc, s.examples(1).keys{:}, 'tmie.min', '2026-05-01', 'dryrun', true);

fprintf('\nThe same with a key misspelled:\n\n');
fprintf('  ok:  %d\n  why: %s\n', r.ok, r.why);

%% A request of your own
% A coordinate's name alone takes a {MIN, MAX} range, which is the usual
% way to write a time range.  The second key asks for the field in
% geographic coordinates as well as the default.  These keys belong to
% the TRACERS magnetic field source, so the path is spelled out and does
% not follow sSrc.  The keys marked "derived" are what the range was
% turned into.

fprintf('\nA dry run of ten minutes, with one more variable:\n\n');
das3.get('site:/uiowa/tracers/tracers-2/l2/mag_16sps_full', ...
	'time', {'2026-05-01', '2026-05-01T00:10'}, ...
	'ts2_l2_mag_16sps_geo_b.enabled', true, 'dryrun', true)

%% Next: Example 3, A First Plot
% Take 'dryrun' off and das3.get reads the data into memory.  The next
% example, ex03_first_plot, does that and plots what comes back:
%
% * a first plot in three lines
% * the same plot labelled from the dataset's own properties
% * what is inside a dataset: coordinates, data, vectors and times
% * a waveform, its spectrum, and a spectrogram of a whole pass
% * a line computed from one instrument drawn over another's data
