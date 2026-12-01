function [sCreds] = credentials()
% DAS3.CREDENTIALS  List the credentials das3 holds
%
%   das3.credentials        print them
%   c = das3.credentials    a struct array
%
% Saved credentials and those given this session.  Credentials are for a
% realm on a server and are sent to every data source that server keeps
% under that realm.  The struct fields:
%
%   server    the server: scheme, host, and port if it is not the usual
%   realm     the realm the server named when it asked, '' if it has not
%             asked yet
%   scheme    'basic' or 'bearer', 'none' for a record with no secret
%   user      the user name of a basic login
%   rejected  true once the server has refused them.  Rejected credentials
%             are not sent again; the next use asks for new ones
%   expired   true when it has run out
%   saved     false while they wait for a server to take them, see das3.login
%
% Passwords are not shown and never leave the mex file.  An element of the
% array can be handed to das3.logout to forget that one entry.
%
% See also das3.login, das3.logout

% History
%
% 2026-11-29  CF 5.2  First version
% 2026-11-30  CF 5.2, CP  Per server and realm, named das3.credentials
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	s = das3mex('credentials');
	if nargout > 0
		sCreds = s;
		return
	end
	if isempty(s)
		fprintf('No credentials.\n');
		return
	end
	for i = 1:numel(s)
		sWhere = s(i).server;
		if ~isempty(s(i).realm), sWhere = sprintf('"%s" at %s', s(i).realm, sWhere); end
		lNote = {};
		if s(i).rejected, lNote{end+1} = 'REJECTED by the server'; end %#ok<AGROW>
		if s(i).expired,  lNote{end+1} = 'EXPIRED'; end %#ok<AGROW>
		if ~s(i).saved,   lNote{end+1} = 'not saved yet'; end %#ok<AGROW>
		sUser = s(i).user;
		if isempty(sUser), sUser = ['(' s(i).scheme ')']; end
		fprintf('%-12s  %s\n', sUser, sWhere);
		if ~isempty(lNote), fprintf('%-12s  %s\n', '', strjoin(lNote, ', ')); end
	end
end
