function [sList] = list(sPath)
% DAS3.LIST  List everything under a point in the catalog
%
%   das3.list(PATH)         print the path and title of each item
%   L = das3.list(PATH)     return them as a struct array
%
% PATH is a catalog path as das3.node takes it:
%
%   das3.list('site:/uiowa/juno')
%   L = das3.list('site:/uiowa');
%   L(contains({L.title}, 'magnetic', 'IgnoreCase', true)).path
%
% An item is anything under PATH that is not a catalog, which today means
% a source set: the thing das3.source describes and das3.get reads.  If
% PATH is itself an item, it is the only one listed.
%
% Only the catalogs are loaded, one request each, since a catalog says
% enough about its children to list them.  site:/uiowa has some 130
% catalogs holding over 400 items.  Loaded catalogs are kept, so a second
% listing in the same session costs nothing, see das3.expire.
%
% PATH has to be given.  '' means where paths start, as it does for
% das3.node, and with no seed set that is the root of the das catalog:
% the walk then covers every catalog the root names, not das2.org alone.
%
% The struct array has one element per item, in catalog order:
%
%   path    what to give das3.source, das3.get or das3.node.  'site:' and
%           'test:' paths are in their short form
%   uri     the full catalog name
%   type    the kind of node, 'SourceSet' for example
%   title   one line saying what it is
%
% A catalog that can't be loaded is passed over with a warning, das3:list,
% and the rest of the listing is still made.  If PATH itself can't be
% loaded that is an error, das3:node.
%
% See also das3.node, das3.source, das3.get, das3.seed

% History
%
% 2026-11-30  CF 5.2, CP  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin < 1 || ~(ischar(sPath) || (isstring(sPath) && isscalar(sPath)))
		error('das3:argcheck', ['das3.list needs a catalog path to list under, ' ...
			'''site:/uiowa'' for example']);
	end

	% Rows of {uri, type, title}.  Catalogs load from more than one server,
	% so one that is down costs its own branch and no more.
	cRows = cell(0, 3);
	nCats = 0;
	nSkip = 0;

	sTop = das3.node(char(sPath));
	if strcmp(sTop.type, 'Catalog')
		nCats = 1;
		walk(sTop, 1);
	else
		cRows = {sTop.uri, sTop.type, sTop.title};
	end

	s = struct('path', reshape(shortForm(cRows(:, 1)), [], 1), 'uri', cRows(:, 1), ...
		'type', cRows(:, 2), 'title', cRows(:, 3));

	if nargout > 0
		sList = s;
		return
	end

	% The type column only says something when the items differ in kind
	bTypes = numel(unique(cRows(:, 2))) > 1;
	wPath = max([0; cellfun(@length, {s.path}')]);
	wType = max([0; cellfun(@length, {s.type}')]);
	for i = 1:numel(s)
		if bTypes
			fprintf('%-*s  %-*s  %s\n', wPath, s(i).path, wType, s(i).type, s(i).title);
		else
			fprintf('%-*s  %s\n', wPath, s(i).path, s(i).title);
		end
	end
	if ~isempty(s), fprintf('\n'); end
	fprintf('%d %s in %d %s', numel(s), plural(numel(s), 'item'), ...
		nCats, plural(nCats, 'catalog'));
	if nSkip > 0
		fprintf(', %d %s passed over', nSkip, plural(nSkip, 'catalog'));
	end
	fprintf('\n');

	function walk(sCat, nDepth)
		% Catalog names are paths, so two catalogs that list each other make
		% a path without end.  No real tree is anywhere near this deep.
		if nDepth > 32
			warning('das3:list', 'Stopped at %s, more than 32 catalogs deep', sCat.uri);
			nSkip = nSkip + 1;
			return
		end
		for k = 1:numel(sCat.children)
			sKid = sCat.children(k);
			if ~strcmp(sKid.type, 'Catalog')
				cRows(end+1, :) = {sKid.uri, sKid.type, sKid.title}; %#ok<AGROW>
				continue
			end
			try
				sSub = das3.node(sKid.uri);
			catch e
				warning('das3:list', 'Passed over %s: %s', sKid.uri, firstLine(e.message));
				nSkip = nSkip + 1;
				continue
			end
			nCats = nCats + 1;
			walk(sSub, nDepth + 1);
		end
	end
end

% The form das3.node documents for paths under the das2.org tag
function c = shortForm(cUri)
	c = regexprep(cUri, '^tag:das2\.org,2012:(?=(site|test):)', '');
end

function s = firstLine(sMsg)
	s = strtrim(strtok(sMsg, newline));
end

function s = plural(n, sWord)
	s = sWord;
	if n ~= 1, s = [sWord 's']; end
end
