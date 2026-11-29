function [sMounts] = unmount(sNameOrUrl)
% DAS3.UNMOUNT  Remove a catalog mount, by name or by location
%
%   das3.unmount(NAME)      the mount at exactly that catalog name
%   das3.unmount(FILE)      every mount loaded from that file or URL
%
% NAME is matched whole: 'site:/uiowa' removes a mount at site:/uiowa and
% none below it.  Removing what is not mounted is an error, das3:argcheck,
% since it is most likely a typo.  The seed is not a mount, see das3.seed.
%
% See also das3.mount, das3.mounts

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin ~= 1
		error('das3:argcheck', 'das3.unmount takes the name or the location of a mount');
	end
	s = das3mex('unmount', char(sNameOrUrl));
	if nargout > 0
		sMounts = s;
	end
end
