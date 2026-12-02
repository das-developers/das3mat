function [sInfo] = das3mat_package(varargin)
% DAS3MAT_PACKAGE  Gather a release of das3mat and write its toolbox file
%
%   das3mat_package                   package what is beside the source
%   das3mat_package('check', false)   package even when a check fails
%   s = das3mat_package(...)          also return what was packaged
%
% Run by "make package", or from MATLAB with this folder on the path.  It
% needs R2023a or later for matlab.addons.toolbox.ToolboxOptions, and a
% release that can write a live script with no desktop: R2024b can, R2021a
% cannot.  That need not be the release the mex files were built with.
%
% A release is the MATLAB code, which is the same everywhere, and one mex
% file for each MATLAB platform.  "make dist" on a build machine leaves that
% machine's part in a folder dist.<n_arch> at the top of the source tree:
% the mex file, BUILD.txt saying how it was built, and the license texts of
% what is linked into it.  Copy the dist.* folders of the other machines in
% beside it, then run this.  It writes, under dist/:
%
%   das3mat/               the toolbox as it will be installed
%   das3mat-<ver>.mltbx    the add-on file MATLAB installs
%   das3mat-<ver>.zip      the same folder, for use with addpath
%
% The MATLAB code, examples, README, CHANGELOG and LICENSE are the files
% git tracks, so editor leftovers and scratch files stay out.  The source,
% the build files and the tests are not part of the toolbox.
%
% Two files of docs/ go in as something else.  getting_started.m is turned
% into a live script, das3_getting_started.mlx at the top of the toolbox,
% which MATLAB opens when an install finishes.  The icon is the picture the
% Add-On Manager shows.  Both are checked as the toolbox files are.
%
% MATLAB has one mex file for all of Linux.  When several dist folders hold
% a Linux build the one from the oldest C library is taken, since it loads
% on the most systems, and that machine's distribution is the support floor
% printed at the end.  For any other platform there must be one folder.
%
% Checks, each an error unless 'check' is false:
%
%   * a mex file was built from the gateway source and the das2C commit of
%     this tree, and from committed source
%   * a mex file is the one its BUILD.txt was written for, by sha256.  The
%     dist folders are carried between machines by hand, and this catches
%     a stale or partial copy.
%   * the files that go in the toolbox have no uncommitted changes

% History
%
% 2026-12-01  CF 5.2, CP  First version
% 2026-12-02  CF 5.2, CP  Getting-started live script, icon, das3.examples
%                         in the description
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	% Made once.  MATLAB knows an installed toolbox by this, so a later
	% version replaces an earlier one only while it stays the same.
	IDENT = 'd19b634b-84b9-4a12-b8e4-632c3001d32a';

	% MATLAB will not install the toolbox on a release older than this, so
	% it is the release the MATLAB code needs and no newer.  The code keeps
	% to functions present in R2017b: isfile and vecnorm arrived then, and
	% contains, endsWith, newline, isstring and adding arrays of unlike size
	% in R2016b.  The compiled gateway asks less of MATLAB than that.
	%
	% WATCH FOR: a function or syntax newer than R2017b in +das3, examples
	% or the getting-started page raises this floor.  Either do without it
	% or change the release here and in docs/building.md.  Tests run under
	% R2021a and later, so they do not catch one.
	MIN_RELEASE = 'R2017b';

	% What goes in the toolbox, as git pathspecs
	PARTS = '+das3 examples README.md CHANGELOG.md LICENSE';

	% The getting-started page: its source as a plain script, and the live
	% script made from it.  The live script is at the top of the toolbox,
	% which is on the path, so that running it from the editor does not ask
	% to change folder.
	GUIDE_SRC = 'docs/getting_started.m';
	GUIDE     = 'das3_getting_started.mlx';

	ICON = 'docs/das3_icon_blue_gold_248x168.png';

	bCheck = true;
	for k = 1:2:numel(varargin)
		if ~strcmpi(varargin{k}, 'check') || k == numel(varargin)
			error('das3mat:package', 'The one option is ''check'', true or false');
		end
		bCheck = logical(varargin{k + 1});
	end

	if ~exist('matlab.addons.toolbox.ToolboxOptions', 'class')
		error('das3mat:package', ['MATLAB %s cannot write a toolbox file from a ' ...
			'script, R2023a or later is needed'], version('-release'));
	end

	sRoot = fileparts(fileparts(mfilename('fullpath')));
	sOut  = fullfile(sRoot, 'dist');
	sTbx  = fullfile(sOut, 'das3mat');

	cTok = regexp(fileread(fullfile(sRoot, 'src', 'das3mex.h')), ...
		'#define\s+DAS3MAT_VERSION\s+"([^"]+)"', 'tokens', 'once');
	if isempty(cTok)
		error('das3mat:package', 'No DAS3MAT_VERSION in src/das3mex.h');
	end
	sVer = cTok{1};

	cProblem = {};

	%% The source side

	sDesc   = git(sRoot, 'describe --tags --always --dirty');
	sSrc    = git(sRoot, 'rev-parse HEAD:src');
	sDas2C  = git(sRoot, 'rev-parse HEAD:deps/das2C');
	cFiles  = strsplit(git(sRoot, ['ls-files -- ' PARTS]), newline);
	cFiles  = cFiles(~cellfun(@isempty, cFiles));
	sChange = git(sRoot, ['status --porcelain -- ' PARTS ' ' GUIDE_SRC ' ' ICON]);

	if isempty(cFiles)
		error('das3mat:package', 'git lists no files for the toolbox under %s', sRoot);
	end
	for c = {GUIDE_SRC, ICON}
		if isempty(git(sRoot, ['ls-files -- ' c{1}]))
			error('das3mat:package', 'git does not track %s, which the toolbox needs', c{1});
		end
	end
	if ~isempty(sChange)
		cProblem{end + 1} = sprintf('files of the toolbox have uncommitted changes:\n%s', sChange);
	end

	%% One mex file for each MATLAB platform

	sDir = dir(fullfile(sRoot, 'dist.*'));
	sDir = sDir([sDir.isdir]);

	sCand = struct('folder', {}, 'ext', {}, 'rec', {}, 'text', {});
	for k = 1:numel(sDir)
		sAt  = fullfile(sRoot, sDir(k).name);
		sRec = fullfile(sAt, 'BUILD.txt');
		if ~exist(sRec, 'file')
			warning('das3mat:package', 'Passed over %s, it has no BUILD.txt', sDir(k).name);
			continue
		end
		sText = fileread(sRec);
		rec   = readRecord(sText);
		if ~isfield(rec, 'mexfile') || ~exist(fullfile(sAt, rec.mexfile), 'file')
			warning('das3mat:package', 'Passed over %s, its mex file is missing', sDir(k).name);
			continue
		end
		[~, ~, sExt] = fileparts(rec.mexfile);
		sCand(end + 1) = struct('folder', sAt, 'ext', sExt(2:end), 'rec', rec, ...
			'text', sText); %#ok<AGROW>
	end
	if isempty(sCand)
		error('das3mat:package', ['No dist.* folder with a mex file under %s.  ' ...
			'Run "make dist" on each build machine first.'], sRoot);
	end

	sPick = sCand([]);
	for cExt = unique({sCand.ext})
		sSame = sCand(strcmp({sCand.ext}, cExt{1}));
		if numel(sSame) > 1
			if ~strcmp(cExt{1}, 'mexa64')
				error('das3mat:package', 'More than one build of the %s file: %s.  Keep one.', ...
					cExt{1}, strjoin(folderNames(sSame), ', '));
			end
			if ~all(arrayfun(@(s) isfield(s.rec, 'libc') && ~isempty(s.rec.libc), sSame))
				error('das3mat:package', ['A Linux build record has no libc line, so ' ...
					'the oldest of %s cannot be told'], strjoin(folderNames(sSame), ', '));
			end
			sSame = sSame(lowest(arrayfun(@(s) {s.rec.libc}, sSame)));
		end
		sPick(end + 1) = sSame; %#ok<AGROW>
	end

	for s = sPick
		sName = folderName(s);
		if ~isfield(s.rec, 'src_tree') || ~strcmp(s.rec.src_tree, sSrc)
			cProblem{end + 1} = sprintf(['the mex file in %s is not of this gateway ' ...
				'source (src_tree %s, this tree %s)'], sName, field(s.rec, 'src_tree'), sSrc); %#ok<AGROW>
		end
		sSum = sha256(fullfile(s.folder, s.rec.mexfile));
		if isempty(sSum)
			warning('das3mat:package', 'No Java here, the sha256 of %s was not checked', sName);
		elseif ~strcmpi(sSum, field(s.rec, 'sha256'))
			cProblem{end + 1} = sprintf(['the mex file in %s is not the one its ' ...
				'BUILD.txt records (sha256 %s, the record says %s)'], sName, sSum, ...
				field(s.rec, 'sha256')); %#ok<AGROW>
		end
		if ~isfield(s.rec, 'das2c_commit') || ~strcmp(s.rec.das2c_commit, sDas2C)
			cProblem{end + 1} = sprintf(['the mex file in %s is not of this das2C ' ...
				'(%s, this tree pegs %s)'], sName, field(s.rec, 'das2c_commit'), sDas2C); %#ok<AGROW>
		end
	end

	if ~isempty(cProblem)
		sAll = sprintf('  * %s\n', cProblem{:});
		if bCheck
			error('das3mat:package', 'Not packaged:\n%s', sAll);
		end
		warning('das3mat:package', 'Packaged anyway:\n%s', sAll);
	end

	%% The toolbox folder

	if exist(sTbx, 'dir'), rmdir(sTbx, 's'); end
	for c = cFiles
		sTo = fullfile(sTbx, c{1});
		if ~exist(fileparts(sTo), 'dir'), mkdir(fileparts(sTo)); end
		copyfile(fullfile(sRoot, c{1}), sTo);
	end

	sLic = fullfile(sTbx, 'licenses');
	sPrv = fullfile(sTbx, '+das3', 'private');
	mkdir(sLic);
	if ~exist(sPrv, 'dir'), mkdir(sPrv); end

	for s = sPick
		copyfile(fullfile(s.folder, s.rec.mexfile), sPrv);

		% The same text from two platforms is kept once.  Texts that differ
		% under one name are both kept, the later named for its platform.
		sFrom = dir(fullfile(s.folder, 'licenses'));
		for sF = sFrom(~[sFrom.isdir])'
			sOne = fullfile(sF.folder, sF.name);
			sTo  = fullfile(sLic, sF.name);
			if exist(sTo, 'file') && ~strcmp(fileread(sTo), fileread(sOne))
				[~, sBase, sExt] = fileparts(sF.name);
				sTo = fullfile(sLic, sprintf('%s.%s%s', sBase, s.ext, sExt));
			end
			copyfile(sOne, sTo);
		end
	end

	cLine = arrayfun(@supportLine, sPick, 'UniformOutput', false);

	f = fopen(fullfile(sTbx, 'BINARIES.txt'), 'w');
	fprintf(f, 'das3mat %s, source %s\n\n', sVer, sDesc);
	fprintf(f, ['The compiled files in +das3/private, and how each was built.  ' ...
		'The texts in\nlicenses/ are for the code linked into them.\n\n']);
	fprintf(f, '%s\n', cLine{:});
	for s = sPick
		fprintf(f, '\n--- %s\n%s', s.rec.mexfile, s.text);
	end
	fclose(f);

	sGuide = fullfile(sTbx, GUIDE);
	makeGuide(fullfile(sRoot, GUIDE_SRC), sGuide);

	%% The toolbox file and the zip

	sBase = fullfile(sOut, sprintf('das3mat-%s', sVer));
	if exist([sBase '.mltbx'], 'file'), delete([sBase '.mltbx']); end
	if exist([sBase '.zip'], 'file'), delete([sBase '.zip']); end

	cExt = {sPick.ext};

	opts = matlab.addons.toolbox.ToolboxOptions(sTbx, IDENT);
	opts.ToolboxName          = 'das3mat';
	opts.ToolboxVersion       = sVer;
	opts.AuthorName           = 'Chris Piker';
	opts.Summary              = 'Find and read space physics data through the das catalog';
	opts.Description          = ['MATLAB bindings for the das2C library.  Data sources ' ...
		'are found by name in the das catalog and their values are read straight ' ...
		'into memory as ordinary MATLAB arrays, with no server addresses in user ' ...
		'code.  das3.examples copies a tutorial in three parts to a folder of ' ...
		'yours.'];
	opts.ToolboxMatlabPath    = sTbx;
	opts.ToolboxGettingStartedGuide = sGuide;
	opts.ToolboxImageFile     = fullfile(sRoot, ICON);
	opts.MinimumMatlabRelease = MIN_RELEASE;
	opts.OutputFile           = [sBase '.mltbx'];

	% MATLAB has one flag for both kinds of Mac.  MATLAB Online runs on
	% Linux, and nothing has been tried there.
	opts.SupportedPlatforms = struct( ...
		'Win64',   any(strcmp(cExt, 'mexw64')), ...
		'Glnxa64', any(strcmp(cExt, 'mexa64')), ...
		'Maci64',  any(ismember(cExt, {'mexmaci64', 'mexmaca64'})), ...
		'MatlabOnline', false);

	matlab.addons.toolbox.packageToolbox(opts);
	zip([sBase '.zip'], 'das3mat', sOut);

	fprintf('\ndas3mat %s, source %s\n\n', sVer, sDesc);
	fprintf('  %s\n', cLine{:});
	fprintf('\n  %s.mltbx\n  %s.zip\n\n', sBase, sBase);

	if nargout > 0
		sInfo = struct('version', sVer, 'source', sDesc, 'toolbox', [sBase '.mltbx'], ...
			'zip', [sBase '.zip'], 'folder', sTbx, 'support', {cLine}, ...
			'builds', {arrayfun(@(s) s.rec, sPick, 'UniformOutput', false)}, ...
			'problems', {cProblem});
	end
end

% The output of one git command in the source tree, or an error
function [sOut] = git(sRoot, sArgs)
	[nRet, sOut] = system(sprintf('git -C "%s" %s', sRoot, sArgs));
	if nRet ~= 0
		error('das3mat:package', 'git %s failed: %s', sArgs, strtrim(sOut));
	end
	sOut = regexprep(sOut, '\s+$', '');
end

% Write the live script sTo from the plain script sFrom.
%
% WATCH FOR: MATLAB documents no way to do this without a person at the
% editor.  The function here is the editor's own and is not a documented
% one, so a later release may drop or change it.  It needs no desktop in
% R2024b; in R2021a it fails with "Connector is not running".  Should it
% go, the way left is to make the live script by hand, Open as Live Script
% and then Save As, keep that file in git and copy it in here.
function makeGuide(sFrom, sTo)
	sWhy = '';
	try
		matlab.internal.liveeditor.openAndSave(sFrom, sTo);
	catch err
		sWhy = err.message;
	end
	sGot = dir(sTo);
	if isempty(sWhy) && (isempty(sGot) || sGot(1).bytes == 0)
		sWhy = 'nothing was written';
	end
	if ~isempty(sWhy)
		error('das3mat:package', ['Not packaged: MATLAB %s did not make the ' ...
			'getting-started live script from %s (%s).  R2024b is known to.'], ...
			version('-release'), sFrom, strtrim(sWhy));
	end
end

% "key = value" lines as a struct
function [rec] = readRecord(sText)
	rec  = struct();
	cTok = regexp(sText, '^(\w+)[ \t]*=[ \t]*(.*?)[ \t\r]*$', 'tokens', ...
		'lineanchors', 'dotexceptnewline');
	for c = cTok
		rec.(c{1}{1}) = c{1}{2};
	end
end

% The index of the lowest of some dotted version numbers
function [iLow] = lowest(cVer)
	a = zeros(numel(cVer), 4);
	for k = 1:numel(cVer)
		v = sscanf(cVer{k}, '%d.')';
		v = v(1:min(end, 4));
		a(k, 1:numel(v)) = v;
	end
	[~, iOrd] = sortrows(a);
	iLow = iOrd(1);
end

% The sha256 of a file as lower case hex, '' where MATLAB has no Java
function [sHex] = sha256(sFile)
	sHex = '';
	if ~usejava('jvm'), return; end
	f = fopen(sFile, 'r');
	a = fread(f, Inf, '*uint8');
	fclose(f);
	md = java.security.MessageDigest.getInstance('SHA-256');
	md.update(a);
	sHex = lower(reshape(dec2hex(typecast(md.digest(), 'uint8'), 2)', 1, []));
end

function [s] = field(rec, sName)
	s = '(none)';
	if isfield(rec, sName), s = rec.(sName); end
end

% The name of a candidate's folder.  fileparts would take the .x86_64 of
% dist.rocky9.x86_64 for an extension.
function [sName] = folderName(s)
	cPart = strsplit(s.folder, filesep);
	sName = cPart{end};
end

function [cName] = folderNames(sSet)
	cName = arrayfun(@folderName, sSet, 'UniformOutput', false);
end

% One line saying what a build supports, for release notes
function [sLine] = supportLine(s)
	rec = s.rec;
	switch s.ext
	case 'mexa64'
		sLine = sprintf(['Linux x86_64: built on %s, glibc %s, with MATLAB %s.  ' ...
			'For distributions with that C library or a later one.'], ...
			field(rec, 'os'), field(rec, 'libc'), field(rec, 'matlab'));
	case 'mexw64'
		sLine = sprintf('Windows x86_64: built on %s with MATLAB %s.', ...
			field(rec, 'os'), field(rec, 'matlab'));
	case {'mexmaca64', 'mexmaci64'}
		% On a Mac the deployment target the file was built for sets the
		% floor, not the machine that built it
		sKind = 'Apple silicon';
		if strcmp(s.ext, 'mexmaci64'), sKind = 'Intel'; end
		if isfield(rec, 'macos_min') && ~isempty(rec.macos_min)
			sLine = sprintf(['macOS, %s: for macOS %s or later.  Built on %s ' ...
				'with MATLAB %s.'], sKind, rec.macos_min, field(rec, 'os'), ...
				field(rec, 'matlab'));
		else
			sLine = sprintf('macOS, %s: built on %s with MATLAB %s.', sKind, ...
				field(rec, 'os'), field(rec, 'matlab'));
		end
	otherwise
		sLine = sprintf('%s: built on %s with MATLAB %s.', s.ext, ...
			field(rec, 'os'), field(rec, 'matlab'));
	end
end
