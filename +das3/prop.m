function [value, units] = prop(s, sName, default)
% DAS3.PROP  Look up a property by name
%
%   v = das3.prop(S, NAME)
%   [v, units] = das3.prop(S, NAME)
%   v = das3.prop(S, NAME, DEFAULT)      DEFAULT if S has no such property
%
% S is anything from das3.get or das3.read that has properties: the stream
% header, a dataset, a dimension or a variable.
%
%   ds = das3.get('site:/uiowa/juno/wav/survey', 'example', 0);
%   das3.prop(ds(1).data.spec_dens, 'label')
%   [r, u] = das3.prop(ds(1).coords.frequency, 'validMax');
%   sScale = das3.prop(ds(1).coords.frequency, 'scaleType', 'linear');
%
% Properties are data the stream carries, so their names are text to look
% up, not field names: S.props is a struct array with one record per
% property, each with name, value and units.  {S.props.name} lists them and
% struct2table(S.props) shows them all.
%
% Names match exactly, capitals included.  Without a DEFAULT a missing
% property is the error das3:noprop.
%
% See also das3.get, das3.show

% History
%
% 2026-11-29  CF 5.2, CP  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if isstruct(s) && isscalar(s) && isfield(s, 'props')
		lProps = s.props;
	elseif isstruct(s) && all(isfield(s, {'name', 'value', 'units'}))
		lProps = s;        % the records themselves
	else
		error('das3:argcheck', ['das3.prop takes one thing that has properties: a stream ' ...
			'header, a dataset such as ds(1), a dimension or a variable']);
	end
	sName = char(sName);

	i = find(strcmp({lProps.name}, sName), 1);
	if isempty(i)
		if nargin < 3
			error('das3:noprop', 'No property named ''%s''.  There are: %s', sName, ...
				strjoin({lProps.name}, ', '));
		end
		value = default;
		units = '';
		return
	end
	value = lProps(i).value;
	units = lProps(i).units;
end
