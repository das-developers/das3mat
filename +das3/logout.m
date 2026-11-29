function [nGone] = logout(where)
% DAS3.LOGOUT  Forget a login, in this session and in the saved file
%
%   das3.logout(PATH)       the logins for the data source at PATH
%   das3.logout(L)          logins picked from the array das3.logins returns
%   n = das3.logout(...)    how many were forgotten
%
% PATH is the catalog path of a data source, as for das3.login.  The login
% for each of the source's servers is forgotten.
%
% The second form is for what a path does not reach, a server that has
% left the catalog for one:
%
%   l = das3.logins;
%   das3.logout(l(3))
%   das3.logout(l([l.rejected]))
%
% The saved file is rewritten at once, so das_fetch forgets the login too.
% Forgetting a login that was never there is not an error; n is 0.
%
% See also das3.login, das3.logins

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin ~= 1
		error('das3:argcheck', 'das3.logout takes a catalog path or logins from das3.logins');
	end
	n = 0;
	if isstruct(where)
		if ~all(isfield(where, {'server', 'realm', 'dataset'}))
			error('das3:argcheck', 'Expected logins as das3.logins returns them');
		end
		for i = 1:numel(where)
			n = n + das3mex('logout', where(i).server, where(i).realm, where(i).dataset);
		end
	else
		n = das3mex('logout', char(where));
	end
	if nargout > 0
		nGone = n;
	else
		fprintf('%d login(s) forgotten\n', n);
	end
end
