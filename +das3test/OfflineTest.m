classdef (TestTags = {'offline'}) OfflineTest < matlab.unittest.TestCase
	% Tests that need no network: the mex loads, settings round trip, and
	% catalog nodes saved under fixtures/ resolve as a local seed.
	%
	% Every test runs with 'userdir' pointed at a scratch directory, so
	% neither the saved logins nor the node cache of whoever runs them is
	% read or written.

	% History
	%
	% 2026-10-31  CF 5.1  First version
	% 2026-11-29  CF 5.2  Adds seed, mount, login and expire tests
	% 2026-11-30  CF 5.2, CP  Logins per server and realm, tried before kept;
	%                         das3.list
	% 2026-12-01  CF 5.2, CP  A DOI as a catalog name
	% 2026-12-02  CF 5.2, CP  das3.examples
	%
	% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	properties
		sFixDir
		sTmp
	end

	methods (TestClassSetup)
		function setup(tc)
			sHere = fileparts(mfilename('fullpath'));
			tc.sFixDir = fullfile(sHere, 'fixtures');
			tc.sTmp = fullfile(fileparts(sHere), 'tmp', 'das3test_offline');
			if isfolder(tc.sTmp), rmdir(tc.sTmp, 's'); end
			mkdir(tc.sTmp);
		end
	end

	methods (TestClassTeardown)
		function cleanup(tc)
			das3.config('reset');
			if isfolder(tc.sTmp), rmdir(tc.sTmp, 's'); end
		end
	end

	methods (TestMethodSetup)
		function freshSession(tc)
			das3.config('reset');
			das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false);
		end
	end

	methods (Static)
		function v = key(r, sName)
			% One resolved key of a dry run result, '' if absent
			i = find(strcmp({r.keys.key}, sName), 1);
			if isempty(i), v = ''; else, v = r.keys(i).value; end
		end
	end

	methods (Test)
		function version(tc)
			v = das3.version;
			tc.verifyTrue(ischar(v.das3mat) && ~isempty(v.das3mat));
			tc.verifyTrue(ischar(v.das2C) && ~isempty(v.das2C));
		end

		function configRoundTrip(tc)
			s = das3.config('timeout', 3, 'quiet', false, 'loglevel', 'info', 'agent', 'tester/1');
			tc.verifyEqual(s.timeout, 3);
			tc.verifyFalse(s.quiet);
			tc.verifyEqual(s.loglevel, 'info');
			tc.verifyEqual(s.agent, 'tester/1');
			tc.verifyEqual(s.userdir, tc.sTmp);

			% The cache is on, in the spot the das programs share under the
			% user directory, and can be moved, switched off and put back
			tc.verifyEqual(s.cache, fullfile(tc.sTmp, 'cache', 'nodes'));
			s = das3.config('cache', 'none');
			tc.verifyEqual(s.cache, 'none');
			s = das3.config('cache', fullfile(tc.sTmp, 'elsewhere'), 'fresh', true);
			tc.verifyEqual(s.cache, fullfile(tc.sTmp, 'elsewhere'));
			tc.verifyTrue(s.fresh);
			s = das3.config('cache', 'default', 'fresh', false);
			tc.verifyEqual(s.cache, fullfile(tc.sTmp, 'cache', 'nodes'));
			tc.verifyFalse(s.fresh);

			% A setting not named is not touched
			s = das3.config('quiet', true);
			tc.verifyEqual(s.timeout, 3);
			tc.verifyEqual(s.agent, 'tester/1');

			s = das3.config('reset');
			tc.verifyEqual(s.timeout, 10);
			tc.verifyFalse(s.quiet);
			tc.verifyTrue(startsWith(s.agent, 'das3mat/'));
			tc.verifyNotEqual(s.userdir, tc.sTmp);
		end

		function userDirIsACleanSlate(tc)
			% A new user directory is a new session.  What the old one held
			% is gone, settings given along with the directory apply to the
			% new one, and the settings no session holds stay.
			sElse = fullfile(tc.sTmp, 'another');
			das3.seed(fullfile(tc.sFixDir, 'geomagcoords.json'));
			das3.mount(fullfile(tc.sFixDir, 'geomagcoords.json'), 'site:/x/a');
			das3.config('agent', 'tester/1', 'fresh', true, 'cache', 'none', 'timeout', 3);

			s = das3.config('userdir', sElse, 'agent', 'tester/2');
			tc.verifyEqual(s.userdir, sElse);
			tc.verifyEqual(s.agent, 'tester/2');
			tc.verifyFalse(s.fresh);
			tc.verifyEqual(s.cache, fullfile(sElse, 'cache', 'nodes'));
			tc.verifyEqual(s.timeout, 3);
			tc.verifyTrue(s.quiet);
			tc.verifyEmpty(das3.seed().url);
			tc.verifyEmpty(das3.mounts);

			% Naming the directory already in use changes nothing
			das3.config('fresh', true);
			tc.verifyTrue(das3.config('userdir', sElse).fresh);
		end

		function badSetting(tc)
			tc.verifyError(@() das3.config('nonsense', 1), 'das3:argcheck');
			tc.verifyError(@() das3.config('loglevel', 'loud'), 'das3:argcheck');
			tc.verifyError(@() das3.config('timeout', -1), 'das3:argcheck');
			% A bad value leaves the others in the same call unapplied
			tc.verifyError(@() das3.config('timeout', 77, 'loglevel', 'loud'), 'das3:argcheck');
			tc.verifyEqual(das3.config().timeout, 10);
		end

		function seedDefault(tc)
			s = das3.seed;
			tc.verifyEmpty(s.url);
			tc.verifyEmpty(s.uri);
			tc.verifyTrue(iscellstr(s.builtin) && ~isempty(s.builtin));
			tc.verifyTrue(startsWith(s.builtin{1}, 'https://'));
		end

		function seedForms(tc)
			% Nothing is fetched by setting a seed, so the das catalog forms
			% can be checked offline
			s = das3.seed('site:/uiowa');
			tc.verifyEmpty(s.url);
			tc.verifyEqual(s.uri, 'tag:das2.org,2012:site:/uiowa');

			sFile = fullfile(tc.sFixDir, 'geomagcoords.json');
			s = das3.seed(sFile);
			tc.verifyEqual(s.url, sFile);
			tc.verifyEmpty(s.uri);

			s = das3.seed('example.org/cat/root.json');
			tc.verifyEqual(s.url, 'https://example.org/cat/root.json');

			s = das3.seed(sFile, 'test:/a/b');
			tc.verifyEqual(s.uri, 'tag:das2.org,2012:test:/a/b');

			s = das3.seed('default');
			tc.verifyEmpty(s.url);
			tc.verifyEmpty(s.uri);

			% A location where a name belongs
			tc.verifyError(@() das3.seed(sFile, 'https://example.org/x'), 'das3:argcheck');
		end

		function mounts(tc)
			tc.verifyEmpty(das3.mounts);
			sFile = fullfile(tc.sFixDir, 'geomagcoords.json');
			das3.mount(sFile, 'site:/x/a');
			m = das3.mount('https://example.org/b.json', 'tag:example.org,2026:b');
			tc.verifyEqual(numel(m), 2);
			tc.verifyEqual(m(1).url, sFile);
			tc.verifyEqual(m(1).uri, 'tag:das2.org,2012:site:/x/a');
			tc.verifyEqual(m(2).uri, 'tag:example.org,2026:b');

			% By name, shorthand included, and by location
			m = das3.unmount('site:/x/a');
			tc.verifyEqual(numel(m), 1);
			das3.unmount('https://example.org/b.json');
			tc.verifyEmpty(das3.mounts);
			tc.verifyError(@() das3.unmount('site:/x/a'), 'das3:argcheck');
			tc.verifyError(@() das3.mount('not a location', 'site:/x'), 'das3:argcheck');
		end

		function seedSourceSet(tc)
			% A SourceSet file declared to be its catalog name: the child
			% named in it is loaded from the network, so only the parent's
			% listing is checked here
			sUri = 'site:/uiowa/tracers/tracers-2/spice/geomagcoords';
			sFull = ['tag:das2.org,2012:' sUri];
			das3.seed(fullfile(tc.sFixDir, 'geomagcoords.json'), sUri);
			n = das3.node('');
			tc.verifyEqual(n.type, 'SourceSet');
			tc.verifyEqual(n.uri, sFull);
			tc.verifyEmpty(n.name);        % a seed has no parent to name it
			tc.verifyEqual(n.label, 'GeomagCoords');
			tc.verifyTrue(n.iscatalog);
			iFlex = find(strcmp({n.children.name}, 'flex'), 1);
			tc.verifyNotEmpty(iFlex);
			tc.verifyEqual(n.children(iFlex).uri, [sFull '/flex']);
			tc.verifyTrue(n.children(iFlex).loadable);
			tc.verifyTrue(any(strcmp(n.children(iFlex).provides, 'application/vnd.das.stream')));

			% The same node by its full name, short and long
			tc.verifyEqual(das3.node(sUri).uri, sFull);
			tc.verifyEqual(das3.node(sFull).uri, sFull);
		end

		function mountedFile(tc)
			% A file mounted on the das catalog resolves without the catalog
			% being walked, the mount is asked first
			sUri = 'site:/uiowa/tracers/tracers-2/spice/geomagcoords';
			das3.mount(fullfile(tc.sFixDir, 'geomagcoords.json'), sUri);
			n = das3.node(sUri);
			tc.verifyEqual(n.type, 'SourceSet');
		end

		function list(tc)
			% Two catalogs from files, a third that can't be had, and items
			% at both levels.  Items are not loaded, so theirs need no files.
			das3.seed(fullfile(tc.sFixDir, 'list_top.json'), 'test:/top');
			das3.mount(fullfile(tc.sFixDir, 'list_sub.json'), 'test:/top/sub');

			L = tc.verifyWarning(@() das3.list(''), 'das3:list');
			tc.verifySize(L, [4 1]);
			tc.verifyEqual({L.path}, {'test:/top/alpha', 'test:/top/sub/beta', ...
				'test:/top/sub/gamma', 'test:/top/omega'});
			tc.verifyEqual(L(2).uri, 'tag:das2.org,2012:test:/top/sub/beta');
			tc.verifyEqual({L.type}, {'SourceSet', 'SourceSet', 'Collection', 'SourceSet'});
			tc.verifyEqual(L(4).title, 'An item listed after the catalogs');
			tc.verifyTrue(all(structfun(@ischar, L(1))));

			% Named in full or under the seed, the same place
			tc.verifyEqual({das3.list('sub').path}, {L(2:3).path});
			tc.verifyEqual(das3.list('test:/top/sub'), L(2:3));

			% Printed: one line each, types shown since they differ
			warning('off', 'das3:list');
			cOff = onCleanup(@() warning('on', 'das3:list'));
			sTxt = evalc('das3.list('''')');
			tc.verifyTrue(contains(sTxt, 'test:/top/sub/gamma  Collection  An item of another type'));
			tc.verifyTrue(contains(sTxt, '4 items in 2 catalogs, 1 catalog passed over'));
			clear cOff

			% With a file standing in for the missing catalog nothing is
			% passed over
			das3.mount(fullfile(tc.sFixDir, 'list_sub.json'), 'test:/top/gone');
			L = tc.verifyWarningFree(@() das3.list(''));
			tc.verifyEqual(numel(L), 6);
			tc.verifyEqual(L(4).path, 'test:/top/gone/beta');

			tc.verifyError(@() das3.list(), 'das3:argcheck');
			tc.verifyError(@() das3.list(7), 'das3:argcheck');
			tc.verifyError(@() das3.list('test:/top/nothing'), 'das3:node');
		end

		function namesInAnotherScheme(tc)
			% Catalog names are URIs of any scheme, which the help and the
			% examples say with a DOI as the example.  10.5555 is the DOI
			% prefix set aside for examples.
			das3.mount(fullfile(tc.sFixDir, 'list_sub.json'), 'doi:10.5555/cat');
			tc.verifyEqual(das3.node('doi:10.5555/cat').uri, 'doi:10.5555/cat');
			L = das3.list('doi:10.5555/cat');
			tc.verifyEqual({L.path}, {'doi:10.5555/cat/beta', 'doi:10.5555/cat/gamma'});
			tc.verifyEqual({L.uri}, {L.path});
		end

		function listOneItem(tc)
			% A path that is an item lists itself and loads nothing below
			sUri = 'site:/uiowa/tracers/tracers-2/spice/geomagcoords';
			das3.mount(fullfile(tc.sFixDir, 'geomagcoords.json'), sUri);
			L = das3.list(sUri);
			tc.verifySize(L, [1 1]);
			tc.verifyEqual(L.path, sUri);
			tc.verifyEqual(L.type, 'SourceSet');
			sTxt = evalc('das3.list(sUri)');
			tc.verifyTrue(contains(sTxt, '1 item in 0 catalogs'));
		end

		function sourceFromFile(tc)
			% A source node file as a root: no URI, but the form is all there
			sFile = fullfile(tc.sFixDir, 'juno_wav_survey_das2.json');
			das3.seed(sFile);
			n = das3.node('');
			tc.verifyTrue(n.issource);
			tc.verifyEmpty(n.uri);
			tc.verifyEqual(n.url, sFile);

			s = das3.source('');
			tc.verifyEqual(s.name, 'Das2 Source');
			tc.verifyEqual(s.version, '0.7');
			tc.verifyEmpty(s.uri);
			tc.verifyTrue(s.authrequired);
			tc.verifyEqual(s.authrealm, 'Juno Magnetospheric Working Group');
			tc.verifyEqual(numel(s.examples), 9);
			tc.verifyEqual(s.examples(1).label, 'Perijove 16');
			tc.verifyEqual(s.examples(9).label, 'Earth Flyby');
			tc.verifyEqual(s.mime, 'application/vnd.das2.das2stream');
			tc.verifyEqual(numel(s.servers), 2);
			tc.verifyTrue(startsWith(s.servers{1}, 'https://jupiter.physics.uiowa.edu/das/server'));

			iMin = find(strcmp({s.coords.key}, 'coords.time.min'), 1);
			tc.verifyNotEmpty(iMin);
			tc.verifyTrue(s.coords(iMin).required);
			tc.verifyEmpty(s.coords(iMin).default);
			tc.verifyFalse(s.coords(iMin).multi);
			tc.verifyEqual(s.coords(iMin).count, [1 1]);

			iType = find(strcmp({s.options.key}, 'options.type'), 1);
			tc.verifyNotEmpty(iType);
			tc.verifyEqual(s.options(iType).values, {'B', 'BINT', 'BUNC', 'EINT', 'EUNC', 'XMAS'});

			% An example's keys reproduce it
			r0 = das3.get('', 'example', 0, 'dryrun', true);
			r1 = das3.get('', s.examples(1).keys{:}, 'dryrun', true);
			k = @das3test.OfflineTest.key;
			tc.verifyEqual(k(r1, 'coords.time.min'), k(r0, 'coords.time.min'));
			tc.verifyEqual(k(r1, 'coords.time.max'), k(r0, 'coords.time.max'));

			% Printing is not checked for content, only that it runs
			sTxt = evalc('das3.node('''')');
			tc.verifyTrue(contains(sTxt, 'Perijove 16'));
			sTxt = evalc('das3.source('''', ''all'', true)');
			tc.verifyTrue(contains(sTxt, 'formats:'));
		end

		function dryRunFromFile(tc)
			das3.seed(fullfile(tc.sFixDir, 'juno_wav_survey_das2.json'));

			% Example 0 by default, then the key spellings reqargs produces
			k = @das3test.OfflineTest.key;
			r = das3.get('', 'dryrun', true);
			tc.verifyTrue(r.ok);
			tc.verifyEmpty(r.why);
			tc.verifyEqual(r.label, 'Perijove 16');
			tc.verifyEqual(k(r, 'coords.time.min'), '2018-10-28T21:00');
			tc.verifyEqual(r.mime, 'application/vnd.das2.das2stream');
			tc.verifyTrue(all(strcmp({r.keys.verdict}, 'ok')));

			% With no output it is printed, not returned
			sTxt = evalc('das3.get('''', ''dryrun'', true)');
			tc.verifyTrue(contains(sTxt, 'Status:   ok'));
			tc.verifyFalse(contains(sTxt, 'ans ='));

			% A range shortcut expands into derived entries for min and max
			r = das3.get('', 'time', {'2021-02-21', datetime(2021, 2, 22)}, 'keep_spikes', 'dryrun', true);
			tc.verifyTrue(r.ok);
			tc.verifyEqual(k(r, 'time'), '2021-02-21,2021-02-22T00:00:00.000');
			tc.verifyEqual(k(r, 'coords.time.min'), '2021-02-21');
			tc.verifyEqual(k(r, 'coords.time.max'), '2021-02-22T00:00:00.000');
			tc.verifyEqual(k(r, 'keep_spikes'), 'true');
			i = find(strcmp({r.keys.key}, 'coords.time.min'), 1);
			tc.verifyTrue(r.keys(i).derived);

			r = das3.get('', 'time.min', '2021-02-21', 'time.max', '2021-02-22', ...
				'time.res', 60, 'type', 'B', 'dryrun', true);
			tc.verifyTrue(r.ok);
			tc.verifyEqual(k(r, 'time.res'), '60');
			tc.verifyEqual(k(r, 'type'), 'B');

			r = das3.get('', 'time', {'2021-02-21', '2021-02-22'}, 'raw', {'params', '--80khz'}, ...
				'dryrun', true);
			tc.verifyTrue(r.ok);
			tc.verifyEqual(numel(r.raw), 1);
			tc.verifyEqual(r.raw(1).value, '--80khz');

			r = das3.get('', 'example', 8, 'dryrun', true);
			tc.verifyEqual(r.label, 'Earth Flyby');
			tc.verifyFalse(startsWith(k(r, 'coords.time.min'), '2018-10'));

			sTxt = evalc('das3.show(r)');
			tc.verifyTrue(contains(sTxt, 'Earth Flyby'));
		end

		function badKey(tc)
			% A dry run reports bad keys with reasons instead of raising
			das3.seed(fullfile(tc.sFixDir, 'juno_wav_survey_das2.json'));
			r = das3.get('', 'time', '2021-02-21', 'tiem', '2021', 'dryrun', true);
			tc.verifyFalse(r.ok);
			tc.verifyTrue(contains(r.why, 'tiem'));
			i = find(strcmp({r.keys.key}, 'tiem'), 1);
			tc.verifyEqual(r.keys(i).verdict, 'bad');
			tc.verifyTrue(contains(r.keys(i).why, 'tiem'));

			% A value outside an enumeration
			r = das3.get('', 'time', '2021-02-21', 'type', 'Q', 'dryrun', true);
			tc.verifyFalse(r.ok);
			tc.verifyTrue(contains(r.why, 'type'));

			% A required key with no default, left unset, is reported too,
			% so that a form can mark a box the user never touched
			r = das3.get('', 'type', 'B', 'dryrun', true);
			tc.verifyFalse(r.ok);
			i = find(strcmp({r.keys.key}, 'coords.time.min'), 1);
			tc.verifyNotEmpty(i);
			tc.verifyEqual(r.keys(i).verdict, 'bad');
			tc.verifyTrue(contains(r.keys(i).why, 'required'));

			das3.seed(fullfile(tc.sFixDir, 'geomagcoords_flex.json'));
			r = das3.get('', 'time.inter', 60, 'dryrun', true);
			tc.verifyFalse(r.ok);
			tc.verifyNotEmpty(r.why);

			% No such example is not a matter of keys, there is no
			% requisition to report on
			tc.verifyError(@() das3.get('', 'example', 99, 'dryrun', true), 'das3:query');
		end

		function badPath(tc)
			das3.seed(fullfile(tc.sFixDir, 'geomagcoords.json'), ...
				'site:/uiowa/tracers/tracers-2/spice/geomagcoords');
			tc.verifyError(@() das3.node('does/not/exist'), 'das3:node');
			% A separator on the end is not part of a name, and das2C says so
			try
				das3.node('site:/uiowa/tracers/tracers-2/spice/geomagcoords/');
				tc.verifyFail('expected das3:node');
			catch e
				tc.verifyEqual(e.identifier, 'das3:node');
				tc.verifyTrue(contains(e.message, 'separator'));
			end
			das3.seed(fullfile(tc.sFixDir, 'no_such_file.json'));
			tc.verifyError(@() das3.node(''), 'das3:node');
		end

		function credentials(tc)
			% A login is tried against the source's server before it is
			% kept.  These servers refuse the connection, so one given
			% outright is held in memory for the day they ask, and nothing
			% is saved: a login is written down once a server has taken it.
			sKeyFile = fullfile(tc.sTmp, 'creds');
			das3.seed(fullfile(tc.sFixDir, 'unreachable_das2.json'));
			tc.verifyEmpty(das3.credentials);

			tc.verifyWarning(@() das3.login('', 'someone', 'not-a-real-password'), 'das3:lib');
			l = das3.credentials;
			tc.verifyEqual(numel(l), 2);          % one per server of the source
			tc.verifyEqual(l(1).server, 'https://127.0.0.1:1');
			tc.verifyEqual(l(1).realm, '');       % no server has named one
			tc.verifyFalse(isfield(l, 'dataset'));
			tc.verifyEqual(l(1).scheme, 'basic');
			tc.verifyEqual(l(1).user, 'someone');
			tc.verifyFalse(l(1).rejected);
			tc.verifyFalse(l(1).saved);
			tc.verifyFalse(isfile(sKeyFile));

			% Again replaces, it does not add
			tc.verifyWarning(@() das3.login('', 'someone-else', 'x'), 'das3:lib');
			l = das3.credentials;
			tc.verifyEqual(numel(l), 2);
			tc.verifyEqual(l(2).user, 'someone-else');

			% One by its listing, the rest by path
			tc.verifyEqual(das3.logout(l(1)), 1);
			tc.verifyEqual(numel(das3.credentials), 1);
			tc.verifyEqual(das3.logout(''), 1);
			tc.verifyEmpty(das3.credentials);
			tc.verifyEqual(das3.logout(''), 0);
			tc.verifyFalse(isfile(sKeyFile));

			tc.verifyError(@() das3.login('', 'a:b', 'x'), 'das3:argcheck');
			tc.verifyError(@() das3.login('', '', 'x'), 'das3:argcheck');
			tc.verifyError(@() das3.login(), 'das3:argcheck');
			tc.verifyEmpty(das3.credentials);
		end

		function loginNeedsHttps(tc)
			% Logins are sent only over https, so there is nothing to try
			% one against and nothing to hold it for
			sFile = fullfile(tc.sTmp, 'plain_http.json');
			sText = fileread(fullfile(tc.sFixDir, 'unreachable_das2.json'));
			fid = fopen(sFile, 'w'); fwrite(fid, strrep(sText, 'https://', 'http://')); fclose(fid);
			das3.seed(sFile);
			tc.verifyError(@() das3.login('', 'someone', 'x'), 'das3:auth');
			tc.verifyEmpty(das3.credentials);
		end

		function expireNeedsWhat(tc)
			% Not "everything": more will be expirable later
			tc.verifyError(@() das3.expire(), 'das3:argcheck');
			tc.verifyError(@() das3.expire('everything'), 'das3:argcheck');
			tc.verifyError(@() das3.expire(1), 'das3:argcheck');
		end

		function expireRereadsNodes(tc)
			% A node is read once per session, so an edit to it does not
			% show until the catalog is expired
			sUri = 'site:/uiowa/tracers/tracers-2/spice/geomagcoords';
			sFile = fullfile(tc.sTmp, 'edited.json');
			sText = fileread(fullfile(tc.sFixDir, 'geomagcoords.json'));
			fid = fopen(sFile, 'w'); fwrite(fid, sText); fclose(fid);
			das3.seed(sFile, sUri);
			tc.verifyEqual(das3.node('').label, 'GeomagCoords');

			sText = strrep(sText, '"label" : "GeomagCoords"', '"label" : "Edited"');
			fid = fopen(sFile, 'w'); fwrite(fid, sText); fclose(fid);
			tc.verifyEqual(das3.node('').label, 'GeomagCoords');

			das3.expire('catalog');
			tc.verifyEqual(das3.node('').label, 'Edited');
			das3.expire("Catalog");             % a string, any case
		end

		function expireKeepsTheRest(tc)
			% Only nodes go: where paths start, what is mounted, the
			% settings and a login no server has taken yet all stay
			sFile = fullfile(tc.sFixDir, 'unreachable_das2.json');
			sOther = fullfile(tc.sFixDir, 'geomagcoords.json');
			das3.seed(sFile, 'test:/a/survey');
			das3.mount(sOther, 'site:/x/a');
			das3.mount('https://example.org/b.json', 'tag:example.org,2026:b');
			das3.config('agent', 'expire-test/1.0', 'timeout', 7, 'fresh', true, ...
				'cache', fullfile(tc.sTmp, 'elsewhere'));
			tc.verifyWarning(@() das3.login('', 'someone', 'not-a-real-password'), 'das3:lib');
			sCfg = das3.config;
			sSeed = das3.seed;
			lMounts = das3.mounts;
			lLogins = das3.credentials;
			tc.verifyEqual(numel(lLogins), 2);

			das3.expire('catalog');
			tc.verifyEqual(das3.config, sCfg);
			tc.verifyEqual(das3.seed, sSeed);
			tc.verifyEqual(das3.mounts, lMounts);
			tc.verifyEqual(das3.credentials, lLogins);
			tc.verifyFalse(any([lLogins.saved]));

			% A waiting login is still one that can be withdrawn, and the
			% node cache can still be turned off and stay off
			tc.verifyEqual(das3.logout(''), 2);
			das3.config('cache', 'none');
			das3.expire('catalog');
			tc.verifyEqual(das3.config().cache, 'none');
		end

		function savedLoginsComeBack(tc)
			% What is in the key file is there in a new session.  Saving
			% needs a server's word, so the file is written by hand here.
			% A login is filed under a server and a realm; lines of any
			% other shape, comments and those of das2C before 3.0.9, are
			% kept in the file and not used.
			sKeyFile = fullfile(tc.sTmp, 'creds');
			sOld = 'https://old.example/das/server/source/a/b/flex|Old Realm|scheme|basic|[000000]c29tZW9uZTpub3QtYS1yZWFsLXBhc3N3b3Jk';
			lLines = { ...
				'# A note someone left', ...
				'https://one.example|Realm One|basic|[000000]c29tZW9uZTpub3QtYS1yZWFsLXBhc3N3b3Jk', ...
				'https://one.example|Realm Two|basic|[000001]b3RoZXI6bm90LWEtcmVhbC1wYXNzd29yZA==', ...
				sOld};
			tc.writeKeyFile(sKeyFile, lLines);

			% The old line is remarked on, once, when the file is read
			das3.config('reset');
			tc.verifyWarning(@() das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false), 'das3:lib');
			l = das3.credentials;
			tc.verifyEqual(numel(l), 2);
			tc.verifyEqual(l(1).server, 'https://one.example');
			tc.verifyEqual(l(1).realm, 'Realm One');
			tc.verifyEqual(l(1).user, 'someone');
			tc.verifyTrue(l(1).saved);
			tc.verifyFalse(l(1).rejected);
			tc.verifyEqual(l(2).realm, 'Realm Two');
			tc.verifyEqual(l(2).user, 'other');
			tc.verifyTrue(l(2).rejected);

			% Forgetting one rewrites the file and leaves the rest of it
			n = tc.verifyWarningFree(@() das3.logout(l(2)));
			tc.verifyEqual(n, 1);
			sText = fileread(sKeyFile);
			tc.verifyTrue(contains(sText, '# A note someone left'));
			tc.verifyTrue(contains(sText, 'https://one.example|Realm One|basic|'));
			tc.verifyFalse(contains(sText, 'Realm Two'));
			tc.verifyTrue(contains(sText, sOld));

			das3.config('reset');
			tc.verifyWarning(@() das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false), 'das3:lib');
			l = das3.credentials;
			tc.verifyEqual(numel(l), 1);
			tc.verifyEqual(das3.logout(l), 1);
			tc.verifyEmpty(das3.credentials);
			delete(sKeyFile);
		end

		function logoutPicksTheRealm(tc)
			% By path, the login forgotten is the one for the realm the
			% source is kept under, not every login on its server
			sKeyFile = fullfile(tc.sTmp, 'creds');
			tc.writeKeyFile(sKeyFile, { ...
				'https://127.0.0.1:1|Juno Magnetospheric Working Group|basic|[000000]c29tZW9uZTpub3QtYS1yZWFsLXBhc3N3b3Jk', ...
				'https://127.0.0.1:1|Some Other Mission|basic|[000000]b3RoZXI6bm90LWEtcmVhbC1wYXNzd29yZA==', ...
				'https://127.0.0.1:2|Not The Note|basic|[000000]c29tZW9uZTpub3QtYS1yZWFsLXBhc3N3b3Jk', ...
				'https://elsewhere.example|Juno Magnetospheric Working Group|basic|[000000]b3RoZXI6bm90LWEtcmVhbC1wYXNzd29yZA=='});
			das3.config('reset');
			das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false);
			das3.seed(fullfile(tc.sFixDir, 'unreachable_das2.json'));
			tc.verifyEqual(numel(das3.credentials), 4);

			% Server 1 has one under the catalog's realm.  Server 2 has a
			% single login under another name, which can only be the one
			% the source uses: the catalog's note of a realm can be stale.
			tc.verifyEqual(das3.logout(''), 2);
			l = das3.credentials;
			tc.verifyEqual(sort({l.realm}), {'Juno Magnetospheric Working Group', 'Some Other Mission'});
			tc.verifyEqual(sort({l.server}), {'https://127.0.0.1:1', 'https://elsewhere.example'});

			% Two realms on one server and neither is the catalog's: nothing
			% goes, and the person is told how to pick
			tc.writeKeyFile(sKeyFile, { ...
				'https://127.0.0.1:1|Some Other Mission|basic|[000000]b3RoZXI6bm90LWEtcmVhbC1wYXNzd29yZA==', ...
				'https://127.0.0.1:1|A Third Mission|basic|[000000]c29tZW9uZTpub3QtYS1yZWFsLXBhc3N3b3Jk'});
			das3.config('reset');
			das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false);
			das3.seed(fullfile(tc.sFixDir, 'unreachable_das2.json'));
			n = tc.verifyWarning(@() das3.logout(''), 'das3:lib');
			tc.verifyEqual(n, 0);
			tc.verifyEqual(numel(das3.credentials), 2);
			das3.logout(das3.credentials);
			delete(sKeyFile);
		end

		function examplesAreCopied(tc)
			% To a folder with a space in its name, which is what a Windows
			% user's documents folder tends to have
			sDir = fullfile(tc.sTmp, 'my examples');
			[~, sGot] = evalc('das3.examples(sDir, ''open'', false)');
			tc.verifyTrue(isfolder(sGot));
			lHave = dir(fullfile(sGot, 'ex*.m'));
			tc.verifyGreaterThanOrEqual(numel(lHave), 3);
			sFirst = fullfile(sGot, 'ex01_cat_list.m');
			tc.verifyTrue(isfile(sFirst));

			% An edited copy is kept, and named, until replace says otherwise
			sOrig = fileread(sFirst);
			fid = fopen(sFirst, 'w'); fprintf(fid, '%% mine\n'); fclose(fid);
			sSaid = evalc('das3.examples(sDir, ''open'', false)');
			tc.verifyEqual(fileread(sFirst), sprintf('%% mine\n'));
			tc.verifyTrue(contains(sSaid, 'ex01_cat_list.m'));
			tc.verifyTrue(contains(sSaid, 'left as they are'));

			evalc('das3.examples(sDir, ''replace'', true, ''open'', false)');
			tc.verifyEqual(fileread(sFirst), sOrig);

			tc.verifyError(@() das3.examples(sDir, 'nosuch', true), 'das3:argcheck');
			tc.verifyError(@() das3.examples(sDir, 'replace'), 'das3:argcheck');
			rmdir(sGot, 's');

			% With no folder named, not from inside das3mat itself
			sRoot = fileparts(fileparts(which('das3.examples')));
			tc.applyFixture(matlab.unittest.fixtures.CurrentFolderFixture(sRoot));
			tc.verifyError(@() das3.examples('open', false), 'das3:io');
			tc.verifyFalse(isfolder(fullfile(sRoot, 'das3_examples')));
		end
	end

	methods
		function writeKeyFile(~, sFile, lLines)
			% A key file as das2C writes one, readable by its owner only,
			% which das2C insists on
			fid = fopen(sFile, 'w');
			fprintf(fid, '%s\n', lLines{:});
			fclose(fid);
			if isunix, system(['chmod 600 "' sFile '"']); end
		end
	end
end
