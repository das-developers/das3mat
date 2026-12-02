function [sOut] = examples(varargin)
% DAS3.EXAMPLES  Copy the tutorial scripts to a folder of yours
%
%   das3.examples               copies them to das3_examples in the current
%                               folder and opens the first one
%   das3.examples(FOLDER)       copies them to FOLDER, which is made if it
%                               is not there
%   das3.examples(..., 'replace', true)
%                               copies over scripts that are already there
%   das3.examples(..., 'open', false)
%                               leaves the editor alone
%   sDir = das3.examples(...)   returns the full path of the folder
%
% The tutorial scripts come with das3mat, but an installed add-on is kept
% in a folder MATLAB does not show.  This puts copies where the Current
% Folder browser lists them, so each can be opened as a live script, and
% where changing one changes nothing in the installed package.
%
% To take one a step at a time: in the Current Folder browser open the
% folder, right-click ex01_cat_list.m and choose Open as Live Script, then
% press Run and Advance on the Live Editor tab.
%
% A script that is already in the folder is left as it is, so that edits
% are not lost.  The ones left are named.
%
% With no folder given, the current folder must not be inside das3mat
% itself: copies made there would be as hard to find as the originals.
%
% See also das3.node, das3.list, das3.source, das3.get

% History
%
% 2026-12-02  CF 5.2, CP  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	sDir = 'das3_examples';
	bGiven = false;
	bReplace = false;
	bOpen = true;
	lNames = {'replace', 'open'};

	% An argument in the first place that is not an option name is the folder
	args = varargin;
	if ~isempty(args) && istext(args{1}) && ~any(strcmpi(char(args{1}), lNames))
		sDir = char(args{1});
		bGiven = true;
		args(1) = [];
	end
	if isempty(sDir)
		error('das3:argcheck', 'das3.examples: the folder name is empty');
	end
	if mod(numel(args), 2) ~= 0
		error('das3:argcheck', ['das3.examples takes a folder and then name, value pairs.  ' ...
			'The names are: %s'], strjoin(strcat('''', lNames, ''''), ', '));
	end
	for i = 1:2:numel(args)
		if ~istext(args{i}) || ~any(strcmpi(char(args{i}), lNames))
			error('das3:argcheck', 'das3.examples does not know that option.  The names are: %s', ...
				strjoin(strcat('''', lNames, ''''), ', '));
		end
		v = args{i + 1};
		if ~((islogical(v) || isnumeric(v)) && isscalar(v))
			error('das3:argcheck', 'das3.examples: ''%s'' is true or false', lower(char(args{i})));
		end
		switch lower(char(args{i}))
		case 'replace', bReplace = logical(v);
		case 'open',    bOpen = logical(v);
		end
	end

	% The scripts sit beside the +das3 folder, in a source tree and in an
	% installed add-on alike
	sRoot = fileparts(fileparts(mfilename('fullpath')));
	sFrom = fullfile(sRoot, 'examples');

	% MATLAB offers to change folder when a file of an add-on is run from
	% the editor, which can leave the current folder inside the add-on
	if ~bGiven && isinside(pwd, sRoot)
		error('das3:io', ['das3.examples: the current folder, %s, is inside das3mat ' ...
			'itself.  Go to a folder of your own first, or name one: ' ...
			'das3.examples(''some/folder'')'], pwd);
	end
	sHave = dir(fullfile(sFrom, 'ex*.m'));
	if isempty(sHave)
		error('das3:io', 'das3.examples: no example scripts found in %s', sFrom);
	end
	cName = sort({sHave.name});

	if ~isfolder(sDir)
		[bOk, sMsg] = mkdir(sDir);
		if ~bOk
			error('das3:io', 'das3.examples: could not make the folder %s: %s', sDir, sMsg);
		end
	end

	% The full path, for the messages and for the caller
	[bOk, sAttr] = fileattrib(sDir);
	if bOk, sDir = sAttr.Name; end

	cKept = {};
	cNew = {};
	for i = 1:numel(cName)
		sTo = fullfile(sDir, cName{i});
		if isfile(sTo) && ~bReplace
			cKept{end+1} = cName{i}; %#ok<AGROW>
			continue
		end
		[bOk, sMsg] = copyfile(fullfile(sFrom, cName{i}), sTo, 'f');
		if ~bOk
			error('das3:io', 'das3.examples: could not copy %s to %s: %s', cName{i}, sDir, sMsg);
		end
		% A copy takes on the attributes of the original, and an installed
		% add-on can be read-only.  On unix the owner alone gets to write.
		if isunix
			fileattrib(sTo, '+w', 'u');
		else
			fileattrib(sTo, '+w');
		end
		cNew{end+1} = cName{i}; %#ok<AGROW>
	end

	if ~isempty(cNew)
		fprintf('Copied to %s: %s\n', sDir, strjoin(cNew, ', '));
	end
	if ~isempty(cKept)
		fprintf(['Already in %s and left as they are: %s\n' ...
			'das3.examples(..., ''replace'', true) copies over them.\n'], sDir, ...
			strjoin(cKept, ', '));
	end
	fprintf(['Start with %s: in the Current Folder browser right-click it and\n' ...
		'choose Open as Live Script.\n'], cName{1});

	% There is an editor to open only in the desktop
	if bOpen && usejava('desktop')
		edit(fullfile(sDir, cName{1}));
	end

	if nargout > 0, sOut = sDir; end
end

function [b] = istext(v)
	b = ischar(v) || (isstring(v) && isscalar(v));
end

% True if folder sDir is sTop or below it.  Windows does not tell A from a.
function [b] = isinside(sDir, sTop)
	if ispc, sDir = lower(sDir); sTop = lower(sTop); end
	b = strcmp(sDir, sTop) || strncmp(sDir, [sTop filesep], numel(sTop) + 1);
end
