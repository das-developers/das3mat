function [sUser, sPass] = credprompt(sWhat, sRealm, sUser, sMsg)
% CREDPROMPT  Ask the user for a login, called from the das3mex mex file
%
% sWhat is what asked for the login, the catalog path of a data source
% where there is one, and sRealm the realm the server named: the login is
% for every source the server keeps under that realm.  When sUser is not
% empty the user name is settled and only the password is asked for.
%
% Returns empty strings when the user cancels.  With a desktop a dialog is
% used, without one the command window.  Neither hides the password while
% it is typed: MATLAB has no masked input and the java tricks that provide
% one are fragile across releases.  das logins are a light gate, not an
% institutional password, see das3.login.

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-30  CF 5.2, CP  Shows the source and the realm, not the server
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	sPass = '';
	if nargin < 3, sUser = ''; end
	if nargin < 4, sMsg = ''; end
	sUser = char(sUser);
	bUser = ~isempty(sUser);
	if isempty(sRealm), sRealm = sWhat; end

	sTitle = sprintf('Log in to "%s"', sRealm);
	sLine = sprintf('Asked for by %s', sWhat);
	if ~isempty(sMsg), sLine = sprintf('%s\n%s', sMsg, sLine); end
	% People should know a password is about to be written down, and where
	sKeep = sprintf('Once the server takes them, the credentials are saved for next time\n(das3.credentials lists, das3.logout forgets).');

	if usejava('desktop')
		sHead = [sLine newline sKeep newline newline];
		if bUser
			answer = inputdlg({sprintf('%sPassword for %s:', sHead, sUser)}, sTitle, [1 70]);
			if isempty(answer), sUser = ''; return; end
			sPass = answer{1};
		else
			answer = inputdlg({[sHead 'Username:'], 'Password:'}, sTitle, [1 70; 1 70]);
			if isempty(answer), return; end
			sUser = strtrim(answer{1});
			sPass = answer{2};
		end
	else
		fprintf('%s\n%s\n', sLine, sKeep);
		if bUser
			sPass = input(sprintf('Password for "%s" (user %s): ', sRealm, sUser), 's');
		else
			fprintf('%s\n', sTitle);
			sUser = strtrim(input('Username: ', 's'));
			if isempty(sUser), return; end
			sPass = input('Password: ', 's');
		end
	end

	% Nothing typed is how a person backs out of a password prompt
	if isempty(sPass), sUser = ''; end
end
