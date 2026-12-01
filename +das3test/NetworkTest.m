classdef (TestTags = {'network'}) NetworkTest < matlab.unittest.TestCase
	% Tests against the live das catalog and the Iowa servers.  Skipped
	% when the catalog root does not answer.
	%
	% Run with 'userdir' pointed at a scratch directory: the saved logins
	% of whoever runs them must not let the login tests through, and the
	% node cache starts empty so that the catalog is really asked.

	% History
	%
	% 2026-10-31  CF 5.1  First version
	% 2026-11-29  CF 5.2  Failover and login tests against the live servers,
	%                     data into memory
	% 2026-11-30  CF 5.2, CP  das3.login tries the login itself; das3.list
	%
	% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	properties
		sTmp
	end

	properties (Constant)
		% A public das3 source, a das2 one, and one behind a login.  Many
		% sources marked as needing a login are open from inside the
		% university; this one asks everywhere.
		PUBLIC = 'site:/uiowa/tracers/tracers-2/l2/msc_bac';
		DAS2   = 'site:/uiowa/juno/wav/survey';
		GATED  = 'site:/uiowa/tracers/tracers-2/ql/mag/hsk';
	end

	methods (TestClassSetup)
		function setup(tc)
			sHere = fileparts(mfilename('fullpath'));
			tc.sTmp = fullfile(fileparts(sHere), 'tmp', 'das3test_network');
			if isfolder(tc.sTmp), rmdir(tc.sTmp, 's'); end
			mkdir(tc.sTmp);
			das3.config('reset');
			das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false);
			try
				n = das3.node(''); %#ok<NASGU>
			catch e
				tc.assumeFail(['No catalog access: ' e.message]);
			end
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
			% The cache directory is kept between tests, so only the first
			% one walks the catalog over the network
			das3.config('reset');
			das3.config('userdir', tc.sTmp, 'quiet', true, 'prompt', false);
			% Some tests look for a warning from the library, which whoever
			% runs them may have switched off
			w = warning('on', 'das3:lib');
			tc.addTeardown(@() warning(w));
		end
	end

	methods (Test)
		function rootListing(tc)
			% Paths start at the root of the das catalog, whose children
			% are whole catalogs named by URI
			n = das3.node('');
			tc.verifyTrue(n.iscatalog);
			tc.verifyEmpty(n.uri);
			tc.verifyTrue(any(strcmp({n.children.name}, 'tag:das2.org,2012:')));

			% 'site:/' alone lists the sites, and a child's uri is what to
			% ask for next
			n = das3.node('site:/');
			tc.verifyEqual(n.uri, 'tag:das2.org,2012:site');
			i = find(strcmp({n.children.name}, 'uiowa'), 1);
			tc.verifyNotEmpty(i);
			tc.verifyEqual(n.children(i).uri, 'tag:das2.org,2012:site:/uiowa');
			n = das3.node(n.children(i).uri);
			tc.verifyEqual(n.name, 'uiowa');
			tc.verifyTrue(any(strcmp({n.children.name}, 'juno')));

			% The das_fetch habit of leaving 'site:/' off gets a hint
			try
				das3.node('uiowa/juno');
				tc.verifyFail('expected das3:node');
			catch e
				tc.verifyEqual(e.identifier, 'das3:node');
				tc.verifyTrue(contains(e.message, 'site:/'));
			end
		end

		function listBranch(tc)
			% Only catalogs are loaded; items come from what their catalog
			% says of them
			L = das3.list('site:/uiowa/juno/ephemeris');
			tc.verifyGreaterThan(numel(L), 3);
			tc.verifyTrue(all(startsWith({L.path}, 'site:/uiowa/juno/ephemeris/')));
			tc.verifyTrue(any(strcmp({L.path}, 'site:/uiowa/juno/ephemeris/jovicentric')));
			tc.verifyTrue(all(strcmp({L.type}, 'SourceSet')));

			% A listed path is what the other functions take
			tc.verifyEqual(das3.node(L(1).path).uri, L(1).uri);

			% Deeper: more than one catalog under the point
			tc.verifyGreaterThan(numel(das3.list('site:/uiowa/juno')), numel(L));
		end

		function nodeCacheShared(tc)
			% Nodes fetched are kept under the user directory, the spot the
			% das programs share
			n = das3.node('site:/uiowa'); %#ok<NASGU>
			d = dir(fullfile(tc.sTmp, 'cache', 'nodes'));
			tc.verifyGreaterThan(numel(d), 2);
		end

		function expireChecksCopies(tc)
			% After an expire the copies on disk are asked about, not
			% thrown away and not trusted: the walk works, the files are
			% still there, and das2C says it went to the servers
			n1 = das3.node('site:/uiowa');
			sDir = fullfile(tc.sTmp, 'cache', 'nodes');
			nFiles = numel(dir(sDir));
			das3.expire('catalog');
			tc.verifyEqual(numel(dir(sDir)), nFiles);
			das3.config('loglevel', 'debug');
			sLog = evalc('n2 = das3.node(''site:/uiowa'');');
			das3.config('loglevel', 'warn');
			tc.verifyEqual(n2, n1);
			% das2C's wording at 'debug', so a peg move may need these moved
			tc.verifyFalse(contains(sLog, 'read from cache'), 'a copy was used unchecked');
			tc.verifyTrue(contains(sLog, 'Connecting to'), 'no server was asked');
		end

		function collectionPicksStream(tc)
			s = das3.source(tc.PUBLIC);
			tc.verifyTrue(endsWith(s.uri, '/flex'));
			tc.verifyFalse(isempty(s.examples));
			s = das3.source(tc.DAS2);
			tc.verifyTrue(endsWith(s.uri, '/das2'));
			tc.verifyTrue(s.authrequired);
		end

		function acceptCsvOnly(tc)
			% Nothing under the Juno survey provides CSV, which is an error
			% that names the children
			tc.verifyError(@() das3.source(tc.DAS2, 'accept', 'text/csv'), 'das3:node');
		end

		function dryRun(tc)
			r = das3.get(tc.PUBLIC, 'dryrun', true);
			tc.verifyTrue(endsWith(r.source, '/flex'));
			tc.verifyTrue(r.ok);
			tc.verifyNotEmpty(r.label);
			tc.verifyTrue(startsWith(r.mime, 'application/vnd.das'));
		end

		function getToFile(tc)
			sOut = fullfile(tc.sTmp, 'msc_bac.d3b');
			info = das3.get(tc.PUBLIC, 'example', 0, 'file', sOut);
			tc.verifyEqual(info.status, 200);
			tc.verifyGreaterThan(info.bytes, 1000);
			tc.verifyTrue(endsWith(info.source, '/flex'));
			d = dir(sOut);
			tc.verifyEqual(d.bytes, info.bytes);

			% A request the source refuses leaves the file as it was
			tc.verifyError(@() das3.get(tc.PUBLIC, 'no_such_key', 1, 'file', sOut), 'das3:query');
			d2 = dir(sOut);
			tc.verifyEqual(d2.bytes, d.bytes);
		end

		function getToMemory(tc)
			% The same request, as datasets.  A waveform: time is a
			% reference per record plus an offset per sample, and the field
			% a vector at each
			[ds, hdr] = das3.get(tc.PUBLIC, 'example', 0);
			tc.verifyEqual(hdr.type, 'das-basic-stream');
			tc.verifyTrue(endsWith(hdr.source, '/flex'));
			tc.verifyNotEmpty(hdr.props);
			tc.verifySize(ds, [1 1]);
			tc.verifyEqual(ds.rank, 2);
			nRec = ds.shape(end);      % records are the last dimension
			tc.verifyGreaterThan(nRec, 0);
			t = ds.coords.time;
			tc.verifySize(t.center.values, ds.shape);
			tc.verifyTrue(t.center.derived);
			lData = fieldnames(ds.data);
			v = ds.data.(lData{1}).center;
			tc.verifySize(v.values, [3 ds.shape]);
			tc.verifyClass(v.values, 'single');
			tc.verifyEqual(v.comps, {'x'; 'y'; 'z'});
			tc.verifyTrue(isdatetime(das3.datetime(t.center.values(1))));

			% With no output it prints
			sOut = evalc('das3.get(tc.PUBLIC, ''example'', 0)');
			tc.verifyTrue(contains(sOut, 'ds(1)'));

			% A das2 source comes up in the same layout
			[ds, hdr] = das3.get(tc.DAS2, 'example', 0, 'time.res', 3600);
			tc.verifyEqual(hdr.version, '2.2');
			tc.verifyGreaterThan(numel(ds), 1);
			tc.verifyEqual(ds(1).rank, 2);
			% This server spells it Time; coordinates are found in lower case
			tc.verifyTrue(isfield(ds(1).coords, 'time'));
			tc.verifyEqual(ds(1).coords.time.name, 'Time');
			tc.verifyEqual(ds(1).coords.time.physdim, 'time');
			tc.verifyNotEmpty(das3.prop(hdr, 'title'));

			% A request the source refuses is still an error
			tc.verifyError(@() das3.get(tc.PUBLIC, 'no_such_key', 1), 'das3:query');
		end

		function seedByName(tc)
			% A node of the das catalog as the place paths start
			das3.seed('site:/uiowa/tracers');
			n = das3.node('');
			tc.verifyEqual(n.uri, 'tag:das2.org,2012:site:/uiowa/tracers');
			tc.verifyTrue(any(strcmp({n.children.name}, 'tracers-2')));
			s = das3.source('tracers-2/l2/msc_bac');
			tc.verifyEqual(s.uri, ['tag:das2.org,2012:' tc.PUBLIC '/flex']);
			% Full names under the seed still work, the rest is out of reach
			tc.verifyEqual(das3.node(tc.PUBLIC).type, 'SourceSet');
			tc.verifyError(@() das3.node(tc.DAS2), 'das3:node');
			das3.seed('default');
			tc.verifyEqual(das3.node(tc.DAS2).type, 'SourceSet');
		end

		function mountOverCatalog(tc)
			% A local file standing in for one node of the live catalog
			sFix = fullfile(fileparts(mfilename('fullpath')), 'fixtures', 'juno_wav_survey_das2.json');
			sAt = [tc.PUBLIC '/flex'];
			das3.mount(sFix, sAt);
			tc.verifyEqual(das3.source(sAt).name, 'Das2 Source');
			tc.verifyTrue(any(strcmp({das3.node('site:/uiowa').children.name}, 'juno')));
			das3.unmount(sAt);
		end

		function mirrorFailover(tc)
			% The public source again, from a copy of its node that lists a
			% server which does not exist ahead of the real one.  The dead
			% one costs a warning the first time and nothing after that:
			% it is remembered and tried last.
			s = das3.source(tc.PUBLIC);
			sNode = webread(s.url, weboptions('ContentType', 'text', 'Timeout', 15));
			sNode = regexprep(sNode, '("baseUrls"\s*:\s*\[)', ...
				'$1 "https://das3mat-test.invalid/nowhere",', 'once');
			sFile = fullfile(tc.sTmp, 'two_servers.json');
			fid = fopen(sFile, 'w');
			fwrite(fid, sNode);
			fclose(fid);

			das3.seed(sFile);
			s = das3.source('');
			tc.verifyEqual(numel(s.servers), 2);
			tc.verifyTrue(contains(s.servers{1}, 'das3mat-test.invalid'));

			sOut = fullfile(tc.sTmp, 'failover.d3b');
			info = tc.verifyWarning(@() das3.get('', 'example', 0, 'file', sOut), 'das3:lib');
			tc.verifyEqual(info.status, 200);
			tc.verifyGreaterThan(info.bytes, 1000);
			info = tc.verifyWarningFree(@() das3.get('', 'example', 0, 'file', sOut));
			tc.verifyEqual(info.status, 200);
		end

		function authChallenge(tc)
			% A source behind HTTP basic auth, with the prompt switched off,
			% fails with the auth identifier rather than hanging or crashing.
			% The interactive prompt itself is exercised by hand.
			sOut = fullfile(tc.sTmp, 'never.d3b');
			tc.verifyError(@() das3.get(tc.GATED, 'example', 0, 'file', sOut), 'das3:auth');
			tc.verifyFalse(isfile(sOut));

			% With the prompt on and nobody to answer it, as in a batch run,
			% the result is the same
			das3.config('prompt', true);
			tc.verifyError(@() das3.get(tc.GATED, 'example', 0, 'file', sOut), 'das3:auth');
		end

		function unprovenLoginIsNotSaved(tc)
			% das3.login tries a login with the source's example.  A server
			% that does not ask for one takes any password, so its answer
			% says nothing: the login is held, not saved
			sOut = fullfile(tc.sTmp, 'open.d2s');
			try
				das3.login(tc.DAS2, 'das3mat-unit-test', 'not-a-real-password');
				das3.get(tc.DAS2, 'example', 0, 'time.res', 3600, 'file', sOut);
			catch e
				% Asked after all, from this network.  Then the wrong
				% password was refused, which the next test covers.
				tc.assumeFail(['The das2 test source asks for a login here: ' e.message]);
			end
			l = das3.credentials;
			tc.verifyNotEmpty(l);
			tc.verifyFalse(any([l.saved]));
			tc.verifyFalse(isfile(fullfile(tc.sTmp, 'creds')));
		end

		function refusedLoginIsNotSaved(tc)
			% One wrong password against the real server.  It is refused
			% there and then, and nothing of it is kept, in the session or
			% in the key file
			tc.verifyError(@() das3.login(tc.GATED, 'das3mat-unit-test', 'not-a-real-password'), 'das3:auth');
			tc.verifyEmpty(das3.credentials);
			tc.verifyFalse(isfile(fullfile(tc.sTmp, 'creds')));
		end
	end
end
