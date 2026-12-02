function varargout = das3mex(varargin) %#ok<STOUT>
% DAS3MEX  Stand-in for the compiled gateway on a platform that has none
%
% Every das3 function works through a compiled file in this folder,
% das3mex.<mexext>.  MATLAB calls a compiled file ahead of an .m file of
% the same name, so this code runs only where the file for the running
% platform is absent.  It raises das3:nomex, naming the file MATLAB looked
% for and the ones that are here, in place of "Undefined function das3mex".

% History
%
% 2026-12-01  CF 5.2, CP  First version
% 2026-12-02  CF 5.2, CP  The build page is docs/building.md
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	sHere = fileparts(mfilename('fullpath'));
	sHave = dir(fullfile(sHere, 'das3mex.mex*'));

	if isempty(sHave)
		sHas = ['It has none for any platform: this is a source tree that has ' ...
			'not been built.  docs/building.md in it says how.'];
	else
		sHas = sprintf(['It has %s.  docs/building.md in the das3mat source says how ' ...
			'to build one for this platform.'], strjoin({sHave.name}, ', '));
	end

	error('das3:nomex', ['This copy of das3mat has no compiled gateway for this ' ...
		'platform, %s.  MATLAB here needs das3mex.%s in %s.  %s'], ...
		computer('arch'), mexext, sHere, sHas);
end
