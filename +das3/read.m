function [ds, hdr] = read(sFile)
% DAS3.READ  Read a das stream from a file into memory
%
%   ds = das3.read(FILE)
%   [ds, hdr] = das3.read(FILE)      and the stream's own description
%   das3.read(FILE)                  print what the file holds
%
% Reads das3 streams, binary or text, and das2 streams, which come up in
% the das3 layout.  The result is the one das3.get gives for the same
% stream from a server, see das3.get for the layout of ds and hdr.
%
% hdr.source is the file's name.
%
% See also das3.get, das3.show, das3.datetime

% History
%
% 2026-11-29  CF 5.2  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	sFile = char(sFile);
	if ~isfile(sFile)
		error('das3:io', 'No file named ''%s''', sFile);
	end
	r = das3mex('read', sFile);
	h = r.stream;
	h.source = sFile;
	if nargout == 0
		das3.show(r.datasets, h);
		return
	end
	ds = r.datasets;
	hdr = h;
end
