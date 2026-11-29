function [sVer] = version()
% DAS3.VERSION  Version of das3mat and of the das2C library behind it
%
%   das3.version          prints both
%   v = das3.version      returns a struct with fields das3mat and das2C

	s = das3mex('version');
	if nargout == 0
		fprintf('das3mat %s (das2C %s)\n', s.das3mat, s.das2C);
	else
		sVer = s;
	end
end
