function [sResult] = get(sPath, varargin)
% DAS3.GET  Get data from a data source
%
%   das3.get(PATH, KEY, VALUE, ...)              (in memory: not yet)
%   info = das3.get(PATH, ..., 'file', FILE)     response body to a file
%   info = das3.get(PATH, ..., 'dryrun', true)   resolve only, no network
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
% Errors: das3:node (no such path), das3:query (the source or the server
% refused the request), das3:auth, das3:server, das3:io.
%
% See also das3.node, das3.source, das3.login, das3.config

% History
%
% 2026-10-31  CF 5.1  First version, as das3.query
% 2026-11-29  CF 5.2  Renamed das3.get; a dry run says ok and why
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	[lKeys, sOpts, sLocal] = reqargs(varargin{:});

	if sLocal.dryrun
		sResult = das3mex('explain', char(sPath), lKeys, sOpts);
		return
	end
	if ~isempty(sLocal.file)
		sResult = das3mex('get', char(sPath), lKeys, sOpts, sLocal.file);
		return
	end
	error('das3:notimp', ['Results in memory are not implemented yet; ' ...
		'use ''file'', NAME to save the response, or ''dryrun'', true']);
end
