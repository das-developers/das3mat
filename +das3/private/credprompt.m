function [sUser, sPass] = credprompt(sServer, sRealm, sDataset, sMsg)
% CREDPROMPT  Ask the user for a login, called from the das3mex mex file
%
% Returns empty strings when the user cancels.  With a desktop a dialog is
% used, without one the command window.  Neither hides the password while
% it is typed: MATLAB has no masked input and the java tricks that provide
% one are fragile across releases.  das logins are a light gate, not an
% institutional password, see das3.login.

% History
%
% 2026-10-31  CF 5.1  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	sUser = '';
	sPass = '';
	if nargin < 4, sMsg = ''; end
	if isempty(sRealm), sRealm = sServer; end

	sTitle = sprintf('Login for %s', sRealm);
	sLine = sprintf('Server: %s', sServer);
	if ~isempty(sDataset), sLine = sprintf('%s, dataset %s', sLine, sDataset); end
	if ~isempty(sMsg), sLine = sprintf('%s\n%s', sMsg, sLine); end
	% People should know a password is about to be written down, and where
	sKeep = 'Once the server takes it, it is saved for next time (das3.logins lists, das3.logout forgets).';

	if usejava('desktop')
		answer = inputdlg({[sLine newline sKeep newline newline 'Username:'], 'Password:'}, ...
			sTitle, [1 70; 1 70]);
		if isempty(answer), return; end
		sUser = strtrim(answer{1});
		sPass = answer{2};
	else
		fprintf('%s\n%s\n%s\n', sTitle, sLine, sKeep);
		sUser = strtrim(input('Username: ', 's'));
		if isempty(sUser), return; end
		sPass = input('Password: ', 's');
	end
end
