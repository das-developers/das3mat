function [sNode] = node(sPath)
% DAS3.NODE  Look at a catalog node: a catalog's children or a source's form
%
%   das3.node                 where paths start, the root of the das catalog
%   das3.node(PATH)           print what is at PATH
%   s = das3.node(PATH)       return it as a struct instead
%
% PATH is a catalog path, not a web path.  Any of these forms work:
%
%   site:/uiowa/juno/wav/survey       'site:' and 'test:' are short for
%                                     the full form below
%   tag:das2.org,2012:site:/uiowa     a full catalog name
%   juno/wav/survey                   relative to the seed, once das3.seed
%                                     has named one
%   https://host/some/node.json       a node by direct URL
%   ./local_node.json                 a node file on disk
%
% Catalog names are URIs (RFC 3986) of the kind that name a thing without
% saying which server has it, so a path keeps working when its data
% moves.  The das catalog's names are in the 'tag' scheme of RFC 4151,
% which needs no central authority: whoever held das2.org in 2012 may
% coin names under tag:das2.org,2012:, and other groups do the same under
% their own domains.  Names in other URI schemes, a DOI for one, are
% looked up the same way.
%
% Names are taken as written.  A name does not end with the separator its
% children are joined by: 'site:/uiowa', not 'site:/uiowa/'.  The one
% exception is 'site:/' by itself, which lists the sites.
%
% The struct has the node's type, name (the key its parent lists it under,
% '' for a node with no parent), label, title, uri ('' for a root), url
% and a children struct array with each child's name, uri (what to give
% das3.node to look at it), type, title, whether this binding can load it,
% and the media types it provides.
%
% When PATH names a data source, or a collection of them, the printed form
% is that of das3.source: the examples and the query keys.  A collection
% shows the source das3.get would use; add a child's name to the path to
% see another.  das3.show prints a struct returned earlier.
%
% See also das3.source, das3.get, das3.show, das3.seed

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-29  CF 5.2  Full catalog names and the site: shorthand
% 2026-12-01  CF 5.2, CP  Says what kind of name a path is
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin < 1, sPath = ''; end
	s = das3mex('node', char(sPath));
	if nargout > 0
		sNode = s;
		return
	end

	bSrcSet = s.iscatalog && any(strcmp(s.type, {'SourceSet', 'Collection'}));
	if s.issource || bSrcSet
		try
			das3.source(sPath);
			return
		catch e
			% A collection with nothing readable: fall through to the listing,
			% the message says which children exist
			fprintf('%s\n\n', e.message);
		end
	end
	das3.show(s);
end
