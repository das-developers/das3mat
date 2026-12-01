function login(sPath, sUser, sPass)
% DAS3.LOGIN  Give the user name and password a data source asks for
%
%   das3.login(PATH)               asks for both
%   das3.login(PATH, USER)         asks for the password
%   das3.login(PATH, USER, PASS)   asks nothing, for scripts
%
% PATH is the catalog path of a data source, the one das3.get takes.
%
% The login is tried at once.  das3.login sends the source's first example
% request, the server answers with the name of the realm the source is
% kept under, you are asked for a login for that realm, and the request is
% sent again with it.  No data is downloaded.  If the server takes the
% login it is saved; if not, nothing is kept and das3:auth is raised.
%
%   >> das3.login('site:/uiowa/tracers/tracers-1/ql/mag/bdc_roi', 'me')
%   Password for "TRACERS Mission Team" (user me):
%   das3: credentials for "TRACERS Mission Team" saved in /home/me/.das/creds
%
% A login is for a realm on a server, not for one data source: every
% source that server keeps under the same realm then works, in this
% session and later ones, and from das_fetch at the command line, which
% reads the same file.  So one das3.login is enough for a whole mission.
%
% Some sources ask only some of the time, for their newest data say.  If
% the example request gets through without a login there is nothing to try
% one against: you are asked later, by the first request that needs one.
% A login given outright with the three argument form is held for the
% session until then.
%
% You do not have to call this.  Any das3.get that meets a server wanting a
% login it does not have asks for one on the spot and saves it once the
% server has taken it.  das3.login is for setting up ahead of time: before
% a script runs unattended, or with das3.config('prompt', false).
%
% Saved credentials are in the file 'creds' under das3.config's userdir,
% normally ~/.das/creds.  The file is plain text that only you can read,
% protected the way ssh keys are, not by encryption.
%
% das logins are a light gate on pre-release data.  Do not use a password
% here that guards anything else.  They are sent only over https; a source
% served over plain http is refused with das3:auth.
%
% See also das3.credentials, das3.logout, das3.get

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-29  CF 5.2  Takes a catalog path, not a server
% 2026-11-30  CF 5.2, CP  Tries the credentials with the source's example
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin < 1
		error('das3:argcheck', 'das3.login needs the catalog path of a data source');
	end
	if nargin < 2, sUser = ''; end
	if nargin < 3, sPass = ''; end

	% With no password given the mex file asks, once the server has said
	% which realm the login is for
	das3mex('login', char(sPath), char(sUser), char(sPass), nargin < 3);
end
