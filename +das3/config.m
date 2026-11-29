function [sCfg] = config(varargin)
% DAS3.CONFIG  Get or change the settings of the catalog session
%
%   das3.config                      print the current settings
%   s = das3.config                  return them as a struct
%   das3.config(NAME, VALUE, ...)    change one or more
%   das3.config('reset')             drop the session, back to defaults
%
% Settings:
%
%   'timeout'  Connection timeout in seconds, default 10.
%   'quiet'    true to suppress progress messages.
%   'prompt'   false to never ask for a password; a source that wants a
%              login nobody gave then fails with das3:auth.  For batch
%              jobs.
%   'loglevel' How much of das2C's own log to show: 'error', 'warn',
%              'info', 'debug' or 'trace'.  Default 'warn'.  'debug'
%              includes each request as it is made.
%   'cache'    Directory for saved copies of catalog nodes, 'none' for no
%              saved copies, 'default' for the one the das programs share,
%              cache/nodes under 'userdir'.  On by default: walking the
%              catalog costs a request per level, and saved copies are
%              what make the second session of the day start fast.
%   'fresh'    true to check saved copies with their servers even when
%              under an hour old.  Changed ones are downloaded again, the
%              rest kept, and an unreachable server leaves the saved copy
%              in use with a warning.  Nodes already loaded in this
%              session are not asked about again; das3.expire('catalog')
%              lets go of them.
%   'agent'    The HTTP user agent string to send.
%   'userdir'  Where das keeps things for you: saved logins and, by
%              default, the node cache.  Normally .das under your home
%              directory, shared with das_fetch.  Changing it starts a new
%              session that knows nothing of the old one: nodes loaded so
%              far, the seed, the mounts, any login not yet saved, and the
%              'cache', 'fresh' and 'agent' settings are let go.  Settings
%              given in the same call apply to the new session.  Handy
%              for tests, which get a clean slate in a directory of their
%              own.
%
% Where paths start and what is mounted are not settings, see das3.seed
% and das3.mount.  Warnings from das2C are MATLAB warnings with the
% identifier das3:lib, so warning('off', 'das3:lib') silences them.
%
% 'reset' lets go of everything the session holds: loaded nodes, the seed,
% the mounts, logins not yet saved, and these settings.
%
% See also das3.seed, das3.mount, das3.login, das3.expire

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-29  CF 5.2  Settings only, seed and mounts moved out; adds userdir
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if (nargin == 1) && (ischar(varargin{1}) || isstring(varargin{1})) ...
			&& strcmpi(char(varargin{1}), 'reset')
		das3mex('reset');
		s = das3mex('config');
		if nargout > 0, sCfg = s; end
		return
	end

	if nargin == 0
		s = das3mex('config');
		if nargout == 0
			prn(s);
		else
			sCfg = s;
		end
		return
	end

	if mod(nargin, 2) ~= 0
		error('das3:argcheck', 'das3.config takes NAME, VALUE pairs');
	end

	% Only the settings named go to the mex file.  Sending back values read
	% a moment ago would, for one, pin the cache to its old directory when
	% 'userdir' moves.
	sNew = struct();
	for i = 1:2:nargin
		sName = lower(char(varargin{i}));
		v = varargin{i+1};
		switch sName
		case 'cache'
			v = char(v);
			if isempty(v), v = 'default'; end
			sNew.cache = v;
		case 'fresh'
			sNew.fresh = flag(sName, v);
		case 'agent'
			sNew.agent = char(v);
		case 'timeout'
			if ~(isnumeric(v) && isscalar(v))
				error('das3:argcheck', 'timeout takes a number of seconds');
			end
			sNew.timeout = double(v);
		case 'quiet'
			sNew.quiet = flag(sName, v);
		case 'prompt'
			sNew.prompt = flag(sName, v);
		case 'loglevel'
			sNew.loglevel = char(v);
		case 'userdir'
			sNew.userdir = char(v);
		otherwise
			error('das3:argcheck', 'Unknown setting ''%s''', sName);
		end
	end
	s = das3mex('config', sNew);
	if nargout > 0
		sCfg = s;
	end
end

function b = flag(sName, v)
	if ~((islogical(v) || isnumeric(v)) && isscalar(v))
		error('das3:argcheck', '%s takes true or false', sName);
	end
	b = logical(v);
end

function prn(s)
	fprintf('timeout:   %g s\n', s.timeout);
	fprintf('quiet:     %s\n', tf(s.quiet));
	fprintf('prompt:    %s\n', tf(s.prompt));
	fprintf('loglevel:  %s\n', s.loglevel);
	fprintf('cache:     %s\n', s.cache);
	fprintf('fresh:     %s\n', tf(s.fresh));
	fprintf('agent:     %s\n', s.agent);
	fprintf('userdir:   %s\n', s.userdir);
end

function s = tf(b)
	if b, s = 'true'; else, s = 'false'; end
end
