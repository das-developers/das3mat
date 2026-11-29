function login(sPath, sUser, sPass)
% DAS3.LOGIN  Give the user name and password a data source asks for
%
%   das3.login(PATH)               asks for both
%   das3.login(PATH, USER)         asks for the password
%   das3.login(PATH, USER, PASS)   asks nothing, for scripts
%
% PATH is the catalog path of the data source, the one das3.get takes.
% Which servers that means, and there may be several, is looked up in the
% catalog.
%
% You rarely need this.  A source that wants a login das3 does not have
% asks for one the first time it is used, and once the server has taken a
% login it is saved and not asked for again, in this session or the next.
% das3.login is for giving one ahead of time: in a script, or with
% das3.config('prompt', false).
%
% A login given here is used at once and saved when a server first takes
% it.  Saved logins are in the file 'servers' under das3.config's userdir,
% normally ~/.das/servers, which das_fetch reads too, so the command line
% and MATLAB share them.  The file is plain text that only you can read,
% protected the way ssh keys are, not by encryption.
%
% das logins are a light gate on pre-release data.  Do not use a password
% here that guards anything else.  They are sent only over https; a source
% served over plain http is refused with das3:auth.
%
% See also das3.logins, das3.logout, das3.get

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-29  CF 5.2  Takes a catalog path, not a server
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin < 1
		error('das3:argcheck', 'das3.login needs the catalog path of a data source');
	end
	sPath = char(sPath);
	if nargin < 2, sUser = ''; end
	if nargin < 3, sPass = ''; end
	sUser = char(sUser);
	sPass = char(sPass);

	if isempty(sUser) || (nargin < 3)
		% Resolve first: a typo in the path should not cost a typed password
		s = das3.source(sPath);
		sServer = '';
		if ~isempty(s.servers), sServer = strtok(s.servers{1}, '?'); end
		if isempty(sUser)
			[sUser, sPass] = credprompt(sServer, s.authrealm, '', '');
			if isempty(sUser), return; end
		else
			sPass = input(sprintf('Password for %s at %s: ', sUser, sServer), 's');
		end
	end

	das3mex('login', sPath, sUser, sPass);
end
