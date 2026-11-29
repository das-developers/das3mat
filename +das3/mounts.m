function [sMounts] = mounts()
% DAS3.MOUNTS  List the catalog mounts
%
%   das3.mounts             print them
%   m = das3.mounts         a struct array with fields url and uri
%
% In the order mounted.  uri is the full catalog name, 'site:' spelled
% out.  The seed is not a mount, see das3.seed.
%
% See also das3.mount, das3.unmount

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	s = das3mex('mounts');
	if nargout > 0
		sMounts = s;
		return
	end
	if isempty(s)
		fprintf('No mounts.\n');
		return
	end
	w = max(cellfun(@length, {s.uri}));
	for i = 1:numel(s)
		fprintf('%-*s  from %s\n', w, s(i).uri, s(i).url);
	end
end
