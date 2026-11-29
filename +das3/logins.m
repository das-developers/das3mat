function [sLogins] = logins()
% DAS3.LOGINS  List the logins das3 holds
%
%   das3.logins             print them
%   l = das3.logins         a struct array
%
% Saved logins and those given this session.  The struct fields:
%
%   server    the server, a URL without its query
%   realm     the realm the server announced, '' for any
%   dataset   for das2 servers, which give each dataset its own login
%   scheme    'basic' or 'bearer', 'none' for a record with no secret
%   user      the user name of a basic login
%   rejected  true once the server has refused it.  A rejected login is
%             not sent again; the next use asks for a new one
%   expired   true when it has run out
%   saved     false while it waits for a server to take it, see das3.login
%
% Passwords are not shown and never leave the mex file.  An element of the
% array can be handed to das3.logout to forget that one login.
%
% See also das3.login, das3.logout

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	s = das3mex('logins');
	if nargout > 0
		sLogins = s;
		return
	end
	if isempty(s)
		fprintf('No logins.\n');
		return
	end
	for i = 1:numel(s)
		sWhere = s(i).server;
		if ~isempty(s(i).dataset), sWhere = sprintf('%s, dataset %s', sWhere, s(i).dataset); end
		lNote = {};
		if ~isempty(s(i).realm), lNote{end+1} = sprintf('realm "%s"', s(i).realm); end %#ok<AGROW>
		if s(i).rejected, lNote{end+1} = 'REJECTED by the server'; end %#ok<AGROW>
		if s(i).expired,  lNote{end+1} = 'EXPIRED'; end %#ok<AGROW>
		if ~s(i).saved,   lNote{end+1} = 'not saved yet'; end %#ok<AGROW>
		sUser = s(i).user;
		if isempty(sUser), sUser = ['(' s(i).scheme ')']; end
		fprintf('%-12s  %s\n', sUser, sWhere);
		if ~isempty(lNote), fprintf('%-12s  %s\n', '', strjoin(lNote, ', ')); end
	end
end
