function expire(sWhat)
% DAS3.EXPIRE  Stop trusting something das3 has kept
%
%   das3.expire('catalog')      let go of every catalog node
%
% What to expire has to be named.  Leaving it out is an error, not "all of
% it", so that a script written today does not start throwing away things
% this function learns to expire later.
%
% 'catalog'
%     A node read once is kept for the rest of the MATLAB session, and a
%     copy of it on disk is used for an hour without asking its server.
%     That is what makes paths resolve fast, and it is also why an edit to
%     a node, yours or a site's, does not show up.  After
%     das3.expire('catalog') nothing loaded is kept, and each copy on disk
%     is checked with its server before it is used again: a changed node
%     is downloaded, an unchanged one costs a round trip.  The copies are
%     not deleted, so a server that can't be reached still leaves the old
%     one usable, with a warning, and the das programs sharing the
%     directory lose nothing.
%
%     The seed, the mounts, the settings and the logins, saved or not, all
%     stay as they are.  A node read from a file is read again.
%
% See also das3.config, das3.node, das3.seed

% History
%
% 2026-11-29  CF 5.2, CP  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	lWhat = {'catalog'};
	if nargin < 1
		error('das3:argcheck', 'das3.expire needs to be told what to expire.  The choices are: %s', ...
			strjoin(strcat('''', lWhat, ''''), ', '));
	end
	if ~(ischar(sWhat) || (isstring(sWhat) && isscalar(sWhat))) || ~any(strcmpi(char(sWhat), lWhat))
		error('das3:argcheck', 'das3.expire does not know that one.  The choices are: %s', ...
			strjoin(strcat('''', lWhat, ''''), ', '));
	end
	das3mex('expire', lower(char(sWhat)));
end
