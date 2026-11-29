function [sSeed] = seed(sFirst, sName)
% DAS3.SEED  Set or show the catalog seed, the node that paths start at
%
%   das3.seed                   show where paths start
%   s = das3.seed               return it as a struct
%   das3.seed(NAME)             start at a node of the das catalog
%   das3.seed(FILE)             a node from a file or URL becomes a root
%   das3.seed(FILE, NAME)       the same, standing for the catalog node NAME
%   das3.seed('default')        back to the root of the das catalog
%
% In a new session paths start at the root of the das catalog, so every
% path is a full name: 'site:/uiowa/juno/wav/survey', where 'site:' is
% short for 'tag:das2.org,2012:site:'.  A seed changes that:
%
%   das3.seed('site:/uiowa')
%       starts at that node, so 'juno/wav/survey' is
%       site:/uiowa/juno/wav/survey.  Full names under the seed still
%       work.  The rest of the catalog can't be reached, except through
%       mounts.
%
%   das3.seed('./uiowa.json', 'site:/uiowa')
%       does the same from a file, which with das3.mount is how an offline
%       catalog is put together.  Children load from the URLs the file
%       lists, so one local file doesn't make the tree below it local.
%
%   das3.seed('https://space.physics.uiowa.edu/das/stream/source/tracers.json')
%       makes that node a root: it has no name and paths are names from
%       it, 'tracers-2/spice/geomagcoords'.  A project can publish a
%       root.json of its own and have users start there.
%
% FILE is told from NAME by its form: a URL, anything starting with '.' or
% '/', anything ending in '.json', or a file that exists.  A host and path
% with no scheme is taken to be https.
%
% Mounts are kept.  Nothing is fetched until a lookup needs the seed, so a
% wrong location is found out by the next das3.node, not here.
%
% The seed lasts for the MATLAB session and is stored nowhere else: not in
% preferences, not read from the environment.  Two people trading a script
% see the same paths resolve the same way because the seed in use is the
% one the script set, in a line they can both read.
%
% The struct has url, the location given or '' when the seed is found
% through the das catalog root; uri, its catalog name or '' for a root;
% and builtin, the locations the das catalog root itself is looked for.
%
% See also das3.mount, das3.node, das3.config

% History
%
% 2026-10-31  CF 5.1      First version, as das3.root
% 2026-11-29  CF 5.2, CP  Renamed das3.seed; a seed can be a catalog name
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin == 0
		s = das3mex('seed');
	else
		sFirst = char(sFirst);
		if nargin < 2
			if any(strcmpi(sFirst, {'default', ''}))
				s = das3mex('seed', '', '');
			elseif isLocation(sFirst)
				s = das3mex('seed', withScheme(sFirst), '');
			else
				s = das3mex('seed', '', sFirst);
			end
		else
			s = das3mex('seed', withScheme(sFirst), char(sName));
		end
	end

	% Setting is silent, as MATLAB's own setters are; asking prints
	if nargout > 0
		sSeed = s;
		return
	end
	if nargin > 0, return; end
	if isempty(s.url) && isempty(s.uri)
		fprintf('Paths start at the root of the das catalog\n');
		fprintf('  %s\n', s.builtin{:});
	elseif isempty(s.url)
		fprintf('Paths start at %s, a node of the das catalog\n', s.uri);
	elseif isempty(s.uri)
		fprintf('Paths start at %s, as a root\n', s.url);
	else
		fprintf('Paths start at %s, as %s\n', s.url, s.uri);
	end
end

function b = isLocation(s)
% The rule das2C uses for telling a location from a catalog name, plus
% "a file by that name exists", which only MATLAB can check
	b = contains(s, '://') || any(s(1) == './\') || endsWith(s, '.json', 'IgnoreCase', true) ...
		|| ~isempty(regexp(s, '^[A-Za-z]:[\\/]', 'once')) || isfile(s);
end

function sUrl = withScheme(sUrl)
% A bare host/path is meant as https; a file is left alone
	if isempty(sUrl) || contains(sUrl, '://') || any(sUrl(1) == './\') || isfile(sUrl) ...
			|| ~isempty(regexp(sUrl, '^[A-Za-z]:[\\/]', 'once'))
		return
	end
	sUrl = ['https://' sUrl];
end
