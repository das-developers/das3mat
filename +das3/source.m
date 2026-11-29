function [sSrc] = source(sPath, varargin)
% DAS3.SOURCE  Describe a data source: its examples and query keys
%
%   das3.source(PATH)                print the source's form
%   s = das3.source(PATH)            return it as a struct
%   das3.source(PATH, 'accept', T)   when PATH is a collection, pick the
%                                    child providing one of the media types
%                                    in T (char, comma separated, or cellstr).
%                                    An item without a '/' matches anywhere
%                                    in a type, so 'csv' finds text/csv
%   das3.source(PATH, 'all', true)   also print fixed properties and the
%                                    formats section
%
% The struct fields:
%
%   name, title, summary, version, uri, url
%   servers       base URLs the source is served from, mirrors after the first
%   authrequired  true if the node says a login is required.  That means
%                 the server may ask for one, not that it always does: a
%                 source can hold back only part of its data, the newest
%                 months say.  See das3.login
%   authrealm     the HTTP realm it announces, if known
%   mime          the media type the default query produces
%   examples      struct array: label, and keys (the KEY=VALUE list that
%                 reproduces it, usable as das3.get(PATH, keys{:}))
%   coords, data, formats, options
%                 struct arrays, one row per property, with fields key,
%                 group, name, type, units, default, required, fixed,
%                 values (enum choices), min, max (a range), multi (true
%                 for a property that takes a list of values), count (how
%                 many a list may have, [fewest most]), title
%
% Keys are what das3.get takes.  The section prefix may be
% dropped when unambiguous, so 'time.min' for 'coords.time.min', and a
% coordinate name alone takes a MIN,MAX[,STEP] range:
%
%   das3.get(PATH, 'time', {'2021-02-21', '2021-02-22'})
%
% See also das3.node, das3.get, das3.show

% History
%
% 2026-10-31  CF 5.1  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	p = inputParser;
	p.addParameter('accept', '', @(x) ischar(x) || isstring(x) || iscellstr(x));
	p.addParameter('all', false, @islogical);
	p.parse(varargin{:});
	sAccept = char(strjoin(string(p.Results.accept), ','));

	s = das3mex('source', char(sPath), sAccept);
	if nargout > 0
		sSrc = s;
		return
	end
	if p.Results.all
		s.showall = true;   % das3.show prints fixed properties and formats too
	end
	das3.show(s);
end
