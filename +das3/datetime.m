function [t] = datetime(nTt2k)
% DAS3.DATETIME  Convert das times, int64 TT2000, to MATLAB datetimes
%
%   t = das3.datetime(TT2000)
%
% Times in a dataset are int64 TT2000: nanoseconds, leap seconds counted,
% one type whatever the stream held.  They compare and subtract exactly,
% which is why they are left that way.  This makes datetimes of them, UTC,
% the same size as the input, for plotting and printing:
%
%   ds = das3.read('ex.d3b');
%   t = das3.datetime(ds(1).coords.time.center.values);
%   plot(t, ds(1).data.Bx.center.values)
%
% Fill, intmin('int64'), becomes NaT.  A datetime cannot show a leap
% second in the UTC zone, so 23:59:60.5 comes out as 00:00:00.5 of the
% next day; no other time is changed.  Nanoseconds are kept.
%
% See also das3.tt2000, das3.get, datetime

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if ~isa(nTt2k, 'int64')
		error('das3:argcheck', 'das3.datetime takes int64 TT2000 times, not %s', class(nTt2k));
	end
	c = das3mex('tt2k2posix', nTt2k);

	% Whole seconds and the fraction go in apart: a double cannot hold both
	% to the nanosecond, a datetime can
	t = datetime(c{1}, 'ConvertFrom', 'posixtime', 'TimeZone', 'UTC') + seconds(c{2});
	t.Format = 'uuuu-MM-dd''T''HH:mm:ss.SSSSSSSSS';
end
