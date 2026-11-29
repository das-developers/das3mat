function [sMounts] = mount(sUrl, sName)
% DAS3.MOUNT  Load a branch of the catalog from a location of your choosing
%
%   das3.mount(FILE, NAME)
%
% The node in FILE, a file or URL, stands in for the catalog node NAME.
% Paths under NAME load from it and shadow what the catalog says for them;
% everything else resolves as before.  Handy for a development server or a
% local copy of a branch:
%
%   das3.mount('https://dev.example.org/tracers.json', 'site:/uiowa/tracers')
%   das3.node('site:/uiowa/tracers/tracers-2')     % from the dev server
%   das3.node('site:/uiowa/juno')                  % from the das catalog
%
% NAME is a full catalog name, 'site:' being short for
% 'tag:das2.org,2012:site:'.  It does not end with the separator its
% children are joined by: 'site:/uiowa', not 'site:/uiowa/'.  It is not
% joined to the seed's name, and a mount does not move where paths start.
%
% May be called at any time.  Mounting at a name already mounted replaces
% the earlier mount.  Nothing is fetched until a path under NAME is used,
% so a location that doesn't answer is found out then, not here.
%
% Mounts last for the MATLAB session.
%
% See also das3.unmount, das3.mounts, das3.seed

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if nargin ~= 2
		error('das3:argcheck', 'das3.mount takes a location and the catalog name it stands for');
	end
	s = das3mex('mount', char(sUrl), char(sName));
	if nargout > 0
		sMounts = s;
	end
end
