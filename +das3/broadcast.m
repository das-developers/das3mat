function [a] = broadcast(ds, name, sRole)
% DAS3.BROADCAST  A variable's values at every position of its dataset
%
%   a = das3.broadcast(DS, NAME)
%   a = das3.broadcast(DS, NAME, ROLE)
%   a = das3.broadcast(DS, VAR)
%
% Every variable of a dataset has a value at every position in it, but
% values holds only the ones that differ: in a spectrogram of 43
% frequencies at 300 times, 43 x 300 here, the frequencies are 43 x 1,
% since they are the same at every time.  That is all arithmetic needs.
% When a function wants arrays that match element for element, a scatter
% plot say, this repeats the values over the indices the variable does
% not vary with:
%
%   ds = das3.get('site:/uiowa/juno/wav/survey', 'example', 0);
%   t = das3.broadcast(ds(1), 'time');          % 43 x 300
%   f = das3.broadcast(ds(1), 'frequency');     % 43 x 300
%   z = das3.broadcast(ds(1), 'spec_dens');     % 43 x 300, as it was
%   scatter(das3.datetime(t(:)), f(:), 4, log10(z(:)))
%
% The result has the size of the dataset, DS.shape, with the sizes of a
% value's components before it if it has any: a vector at each of those
% positions comes out 3 x 43 x 300.  It is a copy as large as the data,
% which is why it is made here, when asked for, and not kept in DS.
%
% Arrays are in the order the stream sent them, the record index last, so
% one long list in that order needs nothing from das3:
%
%   t(:)                  every value, record by record
%   reshape(B, 3, [])     vectors: 3 x the number of positions
%
% Neither copies anything.  That is what a line plot wants when each
% record holds several samples: plot(das3.datetime(t(:)), y(:)).
%
% DS is one dataset, ds(1) not ds.  NAME says which dimension, and is
% looked for as, in order:
%
%   the field name          'time' for DS.coords.time, 'B_gse' for DS.data.B_gse
%   the stream's name       'Time', capitals ignored
%
% Coordinates are looked at before data.  There is one shape to broadcast
% to, the dataset's, so NAME only ever says whose values are wanted.  A
% physical dimension is not a name: several dimensions may share one.
%
% ROLE picks the variable of the dimension, 'reference' say.  Without it
% the center is used, or failing that the mean, median or mode, or the
% dimension's only variable.
%
% VAR, a variable itself, DS.coords.time.offset, is broadcast as it is.
%
% See also das3.get, das3.show

% History
%
% 2026-11-29  CF 5.2, CP  First version
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if ~(isstruct(ds) && isfield(ds, 'coords') && isfield(ds, 'data') && isfield(ds, 'shape'))
		error('das3:argcheck', 'das3.broadcast takes a dataset from das3.get or das3.read first');
	end
	if ~isscalar(ds)
		error('das3:argcheck', ['das3.broadcast takes one dataset and this is %d of them; ' ...
			'pick one, ds(1)'], numel(ds));
	end

	if isstruct(name)
		if ~(isscalar(name) && isfield(name, 'values') && isfield(name, 'varies'))
			error('das3:argcheck', 'The second argument is a dimension''s name or one variable');
		end
		v = name;
	else
		[dim, sField] = findDim(ds, char(name));
		if nargin < 3, sRole = ''; end
		v = pickVar(dim, sField, char(sRole));
	end

	nRank = numel(ds.shape);
	if numel(v.varies) ~= nRank
		error('das3:argcheck', 'That variable is not from this dataset: it has %d indices, the dataset %d', ...
			numel(v.varies), nRank);
	end

	% What the variable holds along each of the dataset's indices: all of
	% it where it varies, one value where it does not
	nOwn = ones(1, nRank);
	nOwn(v.varies) = ds.shape(v.varies);
	nParts = partDims(size(v.values), nOwn);
	if nParts < 0
		error('das3:argcheck', ['That variable''s values are [%s], which does not fit a ' ...
			'dataset of [%s]'], strjoin(string(size(v.values)), ' x '), strjoin(string(ds.shape), ' x '));
	end

	% Repeat along each index the variable ignores.  A value's components
	% are the dimensions before the dataset's and are left as they are.
	nReps = ones(1, nParts + nRank);
	nReps(nParts + find(~v.varies)) = ds.shape(~v.varies);
	a = repmat(v.values, nReps);
end

function n = partDims(nSize, nOwn)
% How many leading dimensions of an array are a value's components
%
% The rule is components first, then the dataset's indices.  ndims() cannot
% be subtracted from to find where one ends: MATLAB drops trailing sizes
% of 1, and a variable the record index does not move, or a dataset of one
% record, loses dimensions that way.  So the sizes are lined up against
% what the variable must hold along the dataset's indices, nOwn, and the
% number of dimensions left over in front is the answer.  -1 for no fit.
	nRank = numel(nOwn);
	for n = 0:numel(nSize)
		nAll = [nSize ones(1, n + nRank)];
		if isequal(nAll(n+1:n+nRank), nOwn) && all(nAll(n+nRank+1:end) == 1)
			return
		end
	end
	n = -1;
end

function [dim, sField] = findDim(ds, sName)
	% By field name.  Coordinate fields are lower case, so a name that
	% differs only in capitals still finds one
	lKinds = {'coords', 'data'};
	for i = 1:2
		sDims = ds.(lKinds{i});
		if isfield(sDims, sName)
			dim = sDims.(sName); sField = sName; return
		end
	end
	if isfield(ds.coords, lower(sName))
		dim = ds.coords.(lower(sName)); sField = lower(sName); return
	end

	% By the stream's name for it, which differs from the field name when
	% the stream's spelling could not be one.  Physical dimensions are
	% left out on purpose: they are shared (19 traces of the TRACERS LVPS
	% are 'current', 'voltage' or 'temperature') and so name nothing.
	lHits = {};
	for i = 1:2
		sDims = ds.(lKinds{i});
		lFields = fieldnames(sDims);
		for j = 1:numel(lFields)
			if strcmpi(sDims.(lFields{j}).name, sName)
				lHits(end+1, :) = {lKinds{i}, lFields{j}}; %#ok<AGROW>
			end
		end
	end
	if size(lHits, 1) == 1
		dim = ds.(lHits{1, 1}).(lHits{1, 2}); sField = lHits{1, 2}; return
	end
	if size(lHits, 1) > 1
		error('das3:ambiguous', ['More than one dimension of %s is named ''%s'' in the ' ...
			'stream: %s.  Use the field name of the one you mean.'], ds.name, sName, ...
			strjoin(strcat(lHits(:, 1), '.', lHits(:, 2))', ', '));
	end

	lAll = [strcat('coords.', fieldnames(ds.coords)); strcat('data.', fieldnames(ds.data))];
	error('das3:nodim', '%s has no dimension ''%s''.  It has: %s', ds.name, sName, strjoin(lAll', ', '));
end

function v = pickVar(dim, sField, sRole)
	if ~isempty(sRole)
		if ~any(strcmp(dim.roles, sRole))
			error('das3:nodim', '%s has no ''%s''.  It has: %s', sField, sRole, strjoin(dim.roles, ', '));
		end
		v = dim.(sRole);
		return
	end
	% The ones that say where a point is, as das2C's DasDim_pointVar() has it
	lPoint = {'center', 'mean', 'median', 'mode'};
	for i = 1:numel(lPoint)
		if any(strcmp(dim.roles, lPoint{i}))
			v = dim.(lPoint{i});
			return
		end
	end
	if numel(dim.roles) == 1
		v = dim.(dim.roles{1});
		return
	end
	error('das3:ambiguous', '%s has no center.  Say which of its variables you mean: %s', ...
		sField, strjoin(dim.roles, ', '));
end
