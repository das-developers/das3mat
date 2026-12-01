function [nGone] = logout(where)
% DAS3.LOGOUT  Forget credentials, in this session and in the saved file
%
%   das3.logout(PATH)       those the data source at PATH uses
%   das3.logout(C)          ones picked from the array das3.credentials returns
%   n = das3.logout(...)    how many were forgotten
%
% PATH is the catalog path of a data source, as for das3.login.
% Credentials are for a realm on a server, so forgetting those a source
% uses forgets them for every source that server keeps under the same
% realm.  Those for other realms on the server are left alone.
%
% The second form is for what a path does not reach: a server that has
% left the catalog, or one holding credentials for several realms where
% the catalog does not say which are this source's:
%
%   c = das3.credentials;
%   das3.logout(c(3))
%   das3.logout(c([c.rejected]))
%
% The saved file is rewritten at once, so das_fetch forgets them too.
% Forgetting what was never there is not an error; n is 0.
%
% See also das3.login, das3.credentials

% History
%
% 2026-11-29  CF 5.2  First version
% 2026-11-30  CF 5.2, CP  Credentials are per server and realm
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin ~= 1
		error('das3:argcheck', 'das3.logout takes a catalog path or entries from das3.credentials');
	end
	n = 0;
	if isstruct(where)
		if ~all(isfield(where, {'server', 'realm'}))
			error('das3:argcheck', 'Expected entries as das3.credentials returns them');
		end
		for i = 1:numel(where)
			n = n + das3mex('logout', where(i).server, where(i).realm);
		end
	else
		n = das3mex('logout', char(where));
	end
	if nargout > 0
		nGone = n;
	else
		fprintf('Credentials forgotten for %d server and realm pair(s)\n', n);
	end
end
