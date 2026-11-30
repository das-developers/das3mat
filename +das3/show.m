function show(s, hdr)
% DAS3.SHOW  Print a catalog node, source, dry run or dataset the readable way
%
%   das3.show(das3.node(PATH))
%   das3.show(das3.source(PATH))
%   das3.show(das3.get(PATH, ..., 'dryrun', true))
%   das3.show(ds)                    datasets from das3.get or das3.read
%   das3.show(ds, hdr)               with the stream they came in
%
% The same text das3.node, das3.source, das3.get and das3.read print when
% called with no output, for a struct you already hold.  Unknown structs
% fall back to disp.
%
% For datasets each line is one variable: its role in its dimension, the
% class and size of its values as MATLAB holds them, and its units.  Sizes
% read as das3.get describes: a value's components first, then the
% dataset's indices with the record index last.  A size of 1 marks an
% index the variable does not depend on, and MATLAB shows none at the end.

% History
%
% 2026-10-31  CF 5.1  First version
% 2026-11-29  CF 5.2  Shows the root, list-valued keys, dry run reasons,
%                     datasets
%
% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	if ~isstruct(s)
		disp(s);
		return
	end
	if nargin > 1
		prnStream(hdr);
		prnDatasets(s);
		return
	end
	% A source has coords and data too, its keys; a dataset has a shape
	if isfield(s, 'coords') && isfield(s, 'data') && isfield(s, 'shape')
		prnDatasets(s);
	elseif isfield(s, 'children')
		prnNode(s);
	elseif isfield(s, 'examples')
		prnSource(s, isfield(s, 'showall') && s.showall);
	elseif isfield(s, 'keys') && isfield(s, 'ok')
		prnExplain(s);
	else
		disp(s);
	end
end

%% Catalog node ----------------------------------------------------------

function prnNode(s)
	sVer = s.version;
	if ~isempty(sVer), sVer = [' ' sVer]; end
	fprintf('%s%s:  %s\n', s.type, sVer, s.label);
	if ~isempty(s.title), fprintf('Title:    %s\n', s.title); end
	if isempty(s.uri)
		fprintf('URI:      (a root, from %s)\n', s.url);
	else
		fprintf('URI:      %s\n', s.uri);
	end

	n = numel(s.children);
	if n == 0
		fprintf('\nNo children listed.\n');
		return
	end
	wName = max(4, max(cellfun(@length, {s.children.name})));
	wType = max(4, max(cellfun(@length, {s.children.type})));
	% The separator is the node's, not part of its name, so it is shown
	% here, where it is used.  das3.node takes children(i).uri as is.
	if isempty(s.uri) || isempty(s.separator)
		fprintf('\nChildren (%d), named in full:\n\n', n);
	else
		fprintf('\nChildren (%d), after the separator ''%s'':\n\n', n, s.separator);
	end
	bUnsupported = false;
	for i = 1:n
		c = s.children(i);
		if c.loadable, sMark = ' '; else, sMark = '*'; bUnsupported = true; end
		fprintf('  %-*s  %-*s%s  %s\n', wName, c.name, wType, c.type, sMark, c.title);
	end
	if bUnsupported
		fprintf('\n  * this node type can be listed but not loaded or queried by das3\n');
	end
end

%% Data source -----------------------------------------------------------

function prnSource(s, bAll)
	sVer = s.version;
	if ~isempty(sVer), sVer = [' ' sVer]; end
	fprintf('HttpStreamSrc%s:  %s\n', sVer, s.name);
	if ~isempty(s.title),   fprintf('Title:    %s\n', s.title); end
	if ~isempty(s.summary), fprintf('Summary:  %s\n', s.summary); end
	if isempty(s.uri)
		fprintf('URI:      (none, read from %s)\n', s.url);
	else
		fprintf('URI:      %s\n', s.uri);
	end
	% The node's word is that the server may ask.  Whether it does is up to
	% the source, request by request: one may hold back only its newest data.
	if s.authrequired
		if isempty(s.authrealm)
			fprintf('Auth:     may ask for a login\n');
		else
			fprintf('Auth:     may ask for a login, realm "%s"\n', s.authrealm);
		end
	else
		fprintf('Auth:     none\n');
	end
	if ~isempty(s.formats)
		lGroups = unique({s.formats.group}, 'stable');
		fprintf('Formats:  %s\n', strjoin(lGroups, ' '));
	elseif ~isempty(s.mime)
		fprintf('Formats:  %s\n', s.mime);
	end

	% Examples: the number is what 'example', N selects
	n = numel(s.examples);
	if n > 0
		fprintf('\nexamples:\n  Key  Provides\n  ---  --------\n');
		for i = 1:n
			fprintf('  %-3d  %s\n', i - 1, s.examples(i).label);
			if bAll
				fprintf('       %s\n', strjoin(s.examples(i).keys, ' '));
			end
		end
	end

	lSec = {'coords', 'data', 'formats', 'options'};
	nCtrls = 0;
	for i = 1:numel(lSec)
		t = s.(lSec{i});
		if isempty(t), continue; end
		if ~bAll && strcmp(lSec{i}, 'formats'), continue; end
		if ~bAll, t = t(~[t.fixed]); end
		if isempty(t), continue; end
		nCtrls = nCtrls + sum(~[t.fixed]);
		prnSection(lSec{i}, t);
	end
	if nCtrls == 0
		fprintf('\nThis source takes no query parameters.\n');
	end
end

function prnSection(sName, t)
	n = numel(t);
	lKey = cell(1, n); lReq = cell(1, n); lVals = cell(1, n); lType = cell(1, n);
	for i = 1:n
		k = t(i).key;
		iDot = find(k == '.', 1);
		if isempty(iDot), lKey{i} = k; else, lKey{i} = k(iDot+1:end); end
		if t(i).fixed
			lReq{i} = 'fixed';
		elseif t(i).required
			lReq{i} = 'yes';
		else
			lReq{i} = '';
		end
		if ~isempty(t(i).values)
			lVals{i} = strjoin(t(i).values, ', ');
		elseif ~isempty(t(i).min) || ~isempty(t(i).max)
			lVals{i} = sprintf('%s to %s', t(i).min, t(i).max);
		elseif strcmp(t(i).type, 'boolean')
			lVals{i} = 'true, false';
		else
			lVals{i} = '';
		end
		if length(lVals{i}) > 40, lVals{i} = [lVals{i}(1:37) '...']; end
		% A list is named for its items, 'key', {'a', 'b'} sets one, and
		% says how many it takes when the node bounds that
		lType{i} = t(i).type;
		if t(i).multi
			lType{i} = [t(i).type ' list'];
			lVals{i} = strtrim([lVals{i} ' ' countNote(t(i).count)]);
		end
	end
	lUnits = {t.units}; lDef = {t.default};
	w = [ max(3, max(cellfun(@length, lKey))), max(4, max(cellfun(@length, lType))), ...
	      max(5, max(cellfun(@length, lUnits))), max(7, max(cellfun(@length, lDef))), ...
	      max(3, max(cellfun(@length, lReq))), max(6, max(cellfun(@length, lVals))) ];
	fprintf('\n%s:\n', sName);
	fprintf('  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %s\n', w(1), 'Key', w(2), 'Type', ...
		w(3), 'Units', w(4), 'Default', w(5), 'Req', w(6), 'Values', 'Description');
	fprintf('  %s  %s  %s  %s  %s  %s  %s\n', repmat('-', 1, w(1)), repmat('-', 1, w(2)), ...
		repmat('-', 1, w(3)), repmat('-', 1, w(4)), repmat('-', 1, w(5)), repmat('-', 1, w(6)), ...
		repmat('-', 1, 24));
	for i = 1:n
		fprintf('  %-*s  %-*s  %-*s  %-*s  %-*s  %-*s  %s\n', w(1), lKey{i}, w(2), lType{i}, ...
			w(3), lUnits{i}, w(4), lDef{i}, w(5), lReq{i}, w(6), lVals{i}, t(i).title);
	end
end

function s = countNote(c)
% How many items a list may have, '' when the node sets no bounds
	s = '';
	if isinf(c(2))
		if c(1) > 1, s = sprintf('(%d or more)', c(1)); end
	elseif c(1) == c(2)
		s = sprintf('(%d values)', c(1));
	elseif c(1) > 1
		s = sprintf('(%d to %d)', c(1), c(2));
	else
		s = sprintf('(up to %d)', c(2));
	end
end

%% Dry run ---------------------------------------------------------------

function prnExplain(s)
	fprintf('Source:   %s\n', s.source);
	if ~isempty(s.label), fprintf('Example:  %s\n', s.label); end
	if ~isempty(s.mime),  fprintf('Produces: %s\n', s.mime); end
	if s.ok
		fprintf('Status:   ok\n');
	else
		% why is what das2C logged when it refused, a line per problem
		fprintf('Status:   NOT OK\n');
		lWhy = strsplit(s.why, newline);
		for i = 1:numel(lWhy)
			if ~isempty(lWhy{i}), fprintf('          %s\n', lWhy{i}); end
		end
	end
	if ~isempty(s.keys)
		w = max(cellfun(@length, {s.keys.key}));
		fprintf('\nkeys:\n');
		for i = 1:numel(s.keys)
			k = s.keys(i);
			if k.derived, sFrom = '  (derived)'; else, sFrom = ''; end
			if strcmp(k.verdict, 'bad')
				fprintf('  %-*s = %s   <- bad: %s\n', w, k.key, k.value, k.why);
			else
				fprintf('  %-*s = %s%s\n', w, k.key, k.value, sFrom);
			end
		end
	end
	if ~isempty(s.raw)
		w = max(cellfun(@length, {s.raw.name}));
		fprintf('\nraw parameters (sent as given):\n');
		for i = 1:numel(s.raw)
			fprintf('  %-*s = %s\n', w, s.raw(i).name, s.raw(i).value);
		end
	end
end

%% Streams and datasets --------------------------------------------------

function prnStream(h)
	fprintf('%s %s', h.type, h.version);
	if isfield(h, 'source') && ~isempty(h.source), fprintf(',  %s', h.source); end
	fprintf('\n');
	sTitle = das3.prop(h, 'title', '');
	if ischar(sTitle) && ~isempty(sTitle)
		fprintf('Title:    %s\n', sTitle);
	end
	lProps = {h.props.name};
	if ~isempty(lProps)
		fprintf('Props:    %s\n', wrapList(lProps, 68, '          '));
	end
end

function prnDatasets(ds)
	if isempty(ds)
		fprintf('\nNo datasets.\n');
		return
	end
	for k = 1:numel(ds)
		d = ds(k);
		fprintf('\nds(%d)  %s  [%s]', k, d.name, sizeStr(d.shape));
		if ~isempty(d.plot), fprintf('  plot: %s', d.plot); end
		fprintf('\n');
		sTitle = das3.prop(d, 'title', das3.prop(d, 'label', ''));
		if ischar(sTitle) && ~isempty(sTitle)
			fprintf('  %s\n', sTitle);
		end
		prnDims(d.coords, 'coords');
		prnDims(d.data, 'data');
	end
end

function prnDims(sDims, sKind)
	lDims = fieldnames(sDims);
	if isempty(lDims), return; end
	fprintf('  %s\n', sKind);
	for i = 1:numel(lDims)
		dim = sDims.(lDims{i});
		sLine = sprintf('    %s', lDims{i});
		if ~strcmp(dim.physdim, lDims{i}), sLine = [sLine sprintf(' (%s)', dim.physdim)]; end %#ok<AGROW>
		if ~isempty(dim.axis), sLine = [sLine '  axis ' strjoin(dim.axis, ',')]; end %#ok<AGROW>
		% A coordinate that is not a primary one rides along: a label for
		% the others, not something the data is laid out over
		if strcmp(sKind, 'coords') && ~dim.primary, sLine = [sLine '  annotation']; end %#ok<AGROW>
		fprintf('%s\n', sLine);

		wRole = max(cellfun(@length, [dim.roles {''}]));
		for j = 1:numel(dim.roles)
			v = dim.(dim.roles{j});
			sNote = '';
			if ~isempty(v.symbols)
				sNote = ['  ' v.form.kind ' ' strjoin(reshape(v.symbols, 1, []), ',')];
			elseif strcmp(v.form.kind, 'complex') && isfield(v.form, 'system')
				sNote = ['  sent as ' char(string(v.form.system))];
			elseif ~any(strcmp(v.form.kind, {'', 'linear', 'point'}))
				sNote = ['  ' v.form.kind];
			end
			if isfield(v.form, 'frame') && ~isempty(v.form.frame), sNote = [sNote ' in ' char(string(v.form.frame))]; end %#ok<AGROW>
			if v.derived, sNote = [sNote '  (made here)']; end %#ok<AGROW>
			sClass = class(v.values);
			if ~isreal(v.values), sClass = ['complex ' sClass]; end
			fprintf('      %-*s  %-7s %-14s %s%s\n', wRole, dim.roles{j}, sClass, ...
				['[' sizeStr(size(v.values)) ']'], v.units, sNote);
		end
	end
end

function s = sizeStr(n)
	s = strjoin(arrayfun(@(x) sprintf('%d', x), n, 'UniformOutput', false), 'x');
end

function s = wrapList(l, nWidth, sIndent)
	s = '';
	nLine = 0;
	for i = 1:numel(l)
		if (nLine > 0) && (nLine + length(l{i}) + 2 > nWidth)
			s = [s newline sIndent]; %#ok<AGROW>
			nLine = 0;
		end
		if nLine > 0, s = [s ', ']; nLine = nLine + 2; end %#ok<AGROW>
		s = [s l{i}]; %#ok<AGROW>
		nLine = nLine + length(l{i});
	end
end
