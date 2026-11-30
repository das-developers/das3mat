function [nTt2k] = tt2000(t)
% DAS3.TT2000  Convert MATLAB datetimes or time text to das times
%
%   n = das3.tt2000(T)
%
% T is a datetime array, or text any das program would take as a time:
% '2026-06-08', '2026-159T12:00', a string array or cellstr of them.  The
% result is int64 TT2000, the type times in a dataset have, the same size
% as T.  A datetime with no time zone is taken as UTC.
%
%   t = ds(1).coords.time.center.values;
%   k = (t >= das3.tt2000('2026-06-08T00:10')) & (t < das3.tt2000('2026-06-08T00:20'));
%
% NaT becomes intmin('int64'), the fill value for times.
%
% See also das3.datetime, das3.get

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	% Text goes to das2C's own reader, which knows forms datetime does not
	if ischar(t) || isstring(t) || iscellstr(t)
		nTt2k = das3mex('str2tt2k', cellstr(t));
		return
	end
	if ~isdatetime(t)
		error('das3:argcheck', 'das3.tt2000 takes datetimes or time text, not %s', class(t));
	end
	if isempty(t.TimeZone)
		t.TimeZone = 'UTC';
	end

	% Whole seconds and the fraction apart, see das3.datetime
	tWhole = dateshift(t, 'start', 'second');
	nTt2k = das3mex('posix2tt2k', posixtime(tWhole), seconds(t - tWhole));
end
