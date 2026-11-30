classdef (TestTags = {'offline'}) ReadTest < matlab.unittest.TestCase
	% Streams read into memory, from the example files that come with
	% das2C.  The numbers checked were read off das3_csv's output for the
	% same files, so these tests say the two programs agree.
	%
	% Arrays are in the stream's order, so their indices are the stream's
	% backwards: a stream's i:4, j:47, k:16 is 16 x 47 x 4 here, with a
	% value's components in front of that.

	% History
	%
	% 2026-11-29  CF 5.2  First version
	% 2026-11-30  CF 5.2  Whole vectors and rotations, intern and extern
	%
	% CF - Claude Fable, CO - Claude Opus, CP - C. Piker

	properties
		sEx
	end

	methods (TestClassSetup)
		function setup(tc)
			sHere = fileparts(mfilename('fullpath'));
			tc.sEx = fullfile(fileparts(sHere), 'deps', 'das2C', 'examples');
			tc.assumeTrue(isfolder(tc.sEx), 'the das2C examples are not checked out');
			das3.config('reset');
			das3.config('quiet', true, 'prompt', false);
			% The examples include streams das2C has things to say about,
			% which are not what is being tested
			w = warning('off', 'das3:lib');
			tc.addTeardown(@() warning(w));
		end
	end

	methods
		function s = ex(tc, sName)
			s = fullfile(tc.sEx, sName);
		end
	end

	methods (Static)
		function l = foreign(x)
			% The classes in x, at any depth, that are not plain MATLAB
			l = {};
			if isstruct(x)
				lF = fieldnames(x);
				for i = 1:numel(x)
					for j = 1:numel(lF)
						l = [l das3test.ReadTest.foreign(x(i).(lF{j}))]; %#ok<AGROW>
					end
				end
			elseif iscell(x)
				for i = 1:numel(x)
					l = [l das3test.ReadTest.foreign(x{i})]; %#ok<AGROW>
				end
			elseif ~(isnumeric(x) || islogical(x) || ischar(x))
				l = {class(x)};
			end
		end
	end

	methods (Test)
		function rankThree(tc)
			% i:4, j:47, k:16 in the stream, 16 x 47 x 4 here.  Energy
			% depends on j alone, the look direction on k, and time on i
			% AND j: each energy step of a sweep has its own time.
			sFile = tc.ex('ex20_tracers_aci.d3t');
			[ds, hdr] = das3.read(sFile);
			tc.verifyEqual(hdr.type, 'das-basic-stream');
			tc.verifyEqual(hdr.version, '3.0');
			tc.verifyEqual(hdr.source, sFile);
			tc.verifyEqual(das3.prop(hdr, 'instrument'), 'ACI');

			tc.verifySize(ds, [1 1]);
			tc.verifyEqual(ds.name, 'IPD');
			tc.verifyEqual(ds.id, 31);
			tc.verifyEqual(ds.rank, 3);
			tc.verifyEqual(ds.shape, [16 47 4]);
			tc.verifyEqual(ds.plot, 'cylindrical');
			tc.verifyEqual(fieldnames(ds.data), {'flux'});
			tc.verifyTrue(all(ismember({'energy', 'anode', 'time', 'location'}, fieldnames(ds.coords))));

			v = ds.data.flux.center;
			tc.verifyClass(v.values, 'single');
			tc.verifySize(v.values, [16 47 4]);
			tc.verifyEqual(v.values(1:4, 1, 1)', single([3.496e7 7.6e6 3.04e6 1.9e6]));
			% The order the stream sent them: no rearranging on the way in
			tc.verifyEqual(v.values(1:4), single([3.496e7 7.6e6 3.04e6 1.9e6]));
			tc.verifyEqual(v.units, 'cm**-2 s**-1 sr**-1');
			tc.verifyEqual(v.type, 'float');
			tc.verifyTrue(isnan(v.fill));
			tc.verifyFalse(v.derived);

			% An index a variable does not depend on has size 1
			tc.verifySize(ds.coords.energy.center.values, [1 47]);
			tc.verifyEqual(ds.coords.energy.center.values(1), 8.393);
			tc.verifyEqual(ds.coords.energy.center.units, 'eV');
			% The look direction is a spherical vector the stream sends
			% as its polar angle alone.  Here it is whole: radius 1, the
			% angle sent, azimuth 0
			v = ds.coords.anode.center;
			tc.verifySize(v.values, [3 16]);
			tc.verifyEqual(v.form.kind, 'vector');
			tc.verifyEqual(v.form.system, 'spherical');
			tc.verifyEqual(v.comps, {'r'; 'theta'; 'phi'});
			tc.verifyEqual(v.symbols, {'r'; char(952); char(966)});
			tc.verifyEqual(v.values(1, :), ones(1, 16));
			tc.verifyEqual(v.values(2, 1), -90);
			tc.verifyEqual(v.values(3, :), zeros(1, 16));
			% One anode looks along 0 degrees: in a table sent in the header
			% a 0 is a value, not fill
			tc.verifyEqual(v.values(2, 4:6), [-22.5 0 22.5]);
			% The stream calls its one angle degrees.  Units go with the
			% lengths, and a radius of 1 that was never sent has none
			tc.verifyEqual(v.units, '');
			tc.verifyEqual(v.intern, 3);
			tc.verifyEqual(v.extern, [16 1 1]);
			tc.verifyFalse(isfield(v.form, 'sysorder'));
			tc.verifyTrue(contains(v.form.info, 'colatitude'));
			% A plain number has no parts, and every size along the dataset
			tc.verifyEqual(ds.coords.energy.center.intern, zeros(1, 0));
			tc.verifyEqual(ds.coords.energy.center.extern, [1 47 1]);
			tc.verifyEqual(ds.coords.energy.center.form.info, '');
			tc.verifyEqual(ds.data.flux.center.extern, [16 47 4]);
			tc.verifyEqual(ds.coords.anode.physdim, 'direction');
			tc.verifyEqual(ds.coords.anode.name, 'anode');

			% Properties are records, looked up by name
			tc.verifyEqual(fieldnames(ds.data.flux.props)', {'name', 'value', 'units'});
			tc.verifySize(ds.data.flux.props, [14 1]);
			tc.verifyEqual(ds.data.flux.props(1).name, 'DICT_KEY');
			tc.verifyEqual(das3.prop(ds.data.flux, 'scaleMax'), 4000);
			[r, sUnits] = das3.prop(ds.coords.energy, 'validMax');
			tc.verifyEqual(r, 2.0e4);
			tc.verifyEqual(sUnits, 'eV');
			tc.verifyEqual(das3.prop(ds.data.flux, 'scaleType'), 'log');
			tc.verifyEqual(das3.prop(ds.data.flux.props, 'scaleType'), 'log');
			[n, sUnits] = das3.prop(hdr, 'TisDecomp_revdate');
			tc.verifyClass(n, 'int64');
			tc.verifyEqual(sUnits, 'TT2000');
			tc.verifyEqual(n, das3.tt2000('2024-09-24'));
			tc.verifyEqual(das3.prop(ds, 'label'), 'Ion Energy-Angle Distribution');

			% One that is not there: an error, or the default given
			tc.verifyError(@() das3.prop(ds, 'no_such'), 'das3:noprop');
			tc.verifyEqual(das3.prop(ds, 'no_such', 7), 7);
			tc.verifyError(@() das3.prop(5, 'x'), 'das3:argcheck');
			% A variable with none still has the array, empty
			tc.verifySize(ds.data.flux.center.props, [0 1]);
			tc.verifyEqual(das3.prop(ds.data.flux.center, 'x', ''), '');

			% A coordinate that only annotates is marked
			tc.verifyTrue(ds.coords.time.primary);
			tc.verifyFalse(ds.coords.location.primary);
			tc.verifyEqual(ds.coords.energy.axis, {char(961)});   % rho: UTF-8 in the stream
			tc.verifySize(ds.coords.location.center.values, [3 1 1 4]);
			tc.verifyEqual(ds.coords.location.center.form.kind, 'position');
		end

		function referencePlusOffset(tc)
			% A center is made where the stream gives only the parts
			ds = das3.read(tc.ex('ex20_tracers_aci.d3t'));
			t = ds.coords.time;
			tc.verifyEqual(t.roles, {'offset', 'reference', 'center'});
			tc.verifySize(t.reference.values, [1 1 4]);
			tc.verifySize(t.offset.values, [1 47]);
			tc.verifySize(t.center.values, [1 47 4]);
			tc.verifyEqual(t.offset.units, 'ns');
			tc.verifyTrue(t.center.derived);
			tc.verifyFalse(t.reference.derived);
			tc.verifyClass(t.center.values, 'int64');
			tc.verifyEqual(t.center.units, 'TT2000');
			tc.verifyEqual(t.center.type, 'time');
			tc.verifyEqual(t.center.values, t.reference.values + int64(t.offset.values));
			tc.verifyEqual(char(das3.datetime(t.center.values(1, 1))), '2026-10-14T01:56:04.706881000');

			% The same for a waveform, with the offset in other units
			ds = das3.read(tc.ex('ex18_juno_waves_wfrm.d3b'));
			tc.verifyEqual(ds.shape, [6144 32]);
			t = ds.coords.time;
			tc.verifySize(t.reference.values, [1 32]);
			tc.verifySize(t.offset.values, [6144 1]);
			tc.verifySize(t.center.values, [6144 32]);
			tc.verifyEqual(t.center.values, t.reference.values + int64(t.offset.values)*1000);
			tc.verifySize(ds.data.Ey.center.values, [6144 32]);
			% A record is a column, and (:) runs through them in turn:
			% the first record's samples, then the second's
			c = t.center.values;
			tc.verifyEqual(c(:, 2), t.reference.values(2) + int64(t.offset.values)*1000);
			tc.verifyEqual(c(6145), t.reference.values(2));
			tc.verifyTrue(all(diff(c(1:6144)) > 0));
		end

		function das2Stream(tc)
			% Four packets with different frequencies are four datasets
			[ds, hdr] = das3.read(tc.ex('ex09_juno_waves_survey.d2t'));
			tc.verifyEqual(hdr.version, '2.2');
			tc.verifySize(ds, [4 1]);
			tc.verifyEqual({ds.name}, {'spec_dens_10', 'spec_dens_20', 'spec_dens_30', 'spec_dens_40'});
			tc.verifyEqual(vertcat(ds.shape), [43 300; 18 300; 27 300; 38 300]);

			d = ds(1);
			tc.verifySize(d.coords.time.center.values, [1 300]);
			tc.verifySize(d.coords.frequency.center.values, [43 1]);
			tc.verifySize(d.data.spec_dens.center.values, [43 300]);
			tc.verifyEqual(d.coords.frequency.center.values(1:2)', single([48.83 97.66]), 'RelTol', single(1e-6));
			tc.verifyEqual(d.data.spec_dens.center.values(1:2, 1)', single([2.287e-12 7.82e-13]), 'RelTol', single(1e-6));
			% Rows are frequency and columns time, which is the way
			% imagesc, pcolor and surf want a spectrogram
			tc.verifyEqual(size(d.data.spec_dens.center.values), ...
				[numel(d.coords.frequency.center.values) numel(d.coords.time.center.values)]);
			tc.verifyEqual(char(das3.datetime(d.coords.time.center.values(1))), '2017-01-01T00:00:00.400000000');
			tc.verifyEqual(d.coords.time.axis, {'x'});
			tc.verifyEqual(d.coords.frequency.axis, {'y'});

			% Ranges come as two numbers; a range of times as two times
			[r, sUnits] = das3.prop(hdr, 'zRange');
			tc.verifyEqual(r, [1e-18 0.01]);
			tc.verifyEqual(sUnits, 'V**2 m**-2 Hz**-1');
			tc.verifyEqual(das3.prop(hdr, 'xCacheRange'), ...
				das3.tt2000({'2017-01-01', '2017-01-01T00:10'}));
		end

		function vectors(tc)
			ds = das3.read(tc.ex('ex11_juno_fgm_scse.d3t'));
			v = ds.data.B_scse.center;
			% One column a record, the components down it
			tc.verifySize(v.values, [3 30]);
			tc.verifyEqual(v.values(:, 1)', single([0.6662 -1.372 -0.3632]));
			tc.verifyEqual(v.comps, {'x'; 'y'; 'z'});
			% which is the layout a matrix acts on: one product turns them all
			K = single([0 -1 0; 1 0 0; 0 0 1]);
			w = K * v.values;
			tc.verifyEqual(w(:, 1)', single([1.372 0.6662 -0.3632]));
			tc.verifyEqual(vecnorm(v.values), ds.data.mag.center.values', 'RelTol', single(2e-3));
			tc.verifyEqual(v.form.kind, 'vector');
			tc.verifyEqual(v.form.frame, 'JUNO_SUN_EQU_RTN');
			tc.verifyEqual(ds.data.B_scse.physdim, 'B');
			tc.verifyEmpty(ds.data.mag.center.comps);
			tc.verifyEmpty(ds.data.mag.center.symbols);
			tc.verifySize(ds.data.mag.center.values, [30 1]);
			tc.verifyEqual(v.symbols, v.comps);
			tc.verifyEqual(v.intern, 3);
			tc.verifyEqual(v.extern, 30);
			tc.verifyEqual(v.units, 'nT');
			tc.verifyTrue(startsWith(v.form.info, 'A standard orthogonal'));

			% Two indices in a value: named as they are laid out
			ds = das3.read(tc.ex('ex40_rotation.d3t'));
			v = ds.data.rot.center;
			tc.verifySize(v.values, [3 3 4]);
			tc.verifySize(v.comps, [3 3]);
			% The stream's R[I][J], row then column, is (J, I) here: a
			% page is the matrix transposed, as every array is its C self
			% transposed.  comps is laid out the same way and says so.
			tc.verifyEqual(v.comps(:, 1)', {'xx', 'xy', 'xz'});
			tc.verifyEqual(v.comps{1, 2}, 'yx');
			% Record 2 is a quarter turn about z, x to +y
			R = v.values(:, :, 2).';
			tc.verifyEqual(R * [1; 0; 0], [0; 1; 0], 'AbsTol', 1e-12);
			tc.verifyEqual(v.values(1:9), [1 0 0 0 1 0 0 0 1], 'AbsTol', 1e-12);    % record 1, as sent
			tc.verifyEqual(v.intern, [3 3]);
			tc.verifyEqual(v.extern, 4);
			tc.verifyTrue(contains(v.form.info, 'rotation matrix'));
		end

		function wholeValues(tc)
			% The order a stream sends components in stays in the stream.
			% These quaternions are sent twice, scalar first and scalar
			% last, and are w, x, y, z here both times
			ds = das3.read(tc.ex('ex41_quaternion.d3t'));
			q = ds.data.q_wxyz.center;
			q2 = ds.data.q_xyzw.center;
			tc.verifySize(q.values, [4 4]);
			tc.verifyEqual(q2.values, q.values);
			tc.verifyEqual(q.comps, {'w'; 'x'; 'y'; 'z'});
			tc.verifyEqual(q2.comps, q.comps);
			tc.verifyEqual(q.values(:, 1)', [1 0 0 0]);
			tc.verifyEqual(q.intern, 4);
			tc.verifyFalse(isfield(q2.form, 'sysorder'));
			tc.verifyEqual(q.form.system, 'quaternion');
			tc.verifyEqual([q.form.from ' ' q.form.to], 'TSCS GEI2000');
			tc.verifyTrue(contains(q.form.info, '(w,x,y,z)'));

			% They are the rotations of ex40, and applied as form.info
			% says, q v q*, turn a vector as those matrices do
			m = das3.read(tc.ex('ex40_rotation.d3t'));
			R = m.data.rot.center.values;
			B = repmat([1; 2; 3], 1, 4);
			w = q.values(1, :);
			u = q.values(2:4, :);
			Bq = B + 2 * w .* cross(u, B, 1) + 2 * cross(u, cross(u, B, 1), 1);
			Bm = squeeze(pagemtimes(R, 'transpose', reshape(B, 3, 1, []), 'none'));
			tc.verifyEqual(Bq, Bm, 'AbsTol', 5e-4);     % the files have four digits

			% A position sent latitude first is longitude first here, the
			% order of its system
			ds = das3.read(tc.ex('ex27_epop_fai_mgf_blob.d3t'));
			p = ds.coords.geo_loc.center;
			tc.verifyEqual(p.form.kind, 'position');
			tc.verifyEqual(p.form.system, 'detic');
			tc.verifyEqual(p.comps, {'lambda'; 'phi'; 'h'});
			tc.verifyEqual(p.symbols, {char(955); char(966); 'h'});
			tc.verifyEqual(double(p.values(:, 1))', [-120.4 64.0 745], 'RelTol', 1e-6);
			tc.verifyEqual(p.units, 'km');
			tc.verifyFalse(isfield(p.form, 'sysorder'));

			% Parts with no names are left as sent, and still counted
			ds = das3.read(tc.ex('ex42_plain_tensor.d3t'));
			tc.verifyEqual(ds.data.cov.center.intern, [3 3]);
			tc.verifyEqual(ds.data.heat_flux.center.intern, [3 3 3]);
			tc.verifyEmpty(ds.data.cov.center.comps);

			% intern and extern end to end are the size of values with
			% nothing dropped, for every variable of every example read so far
			lFiles = {'ex20_tracers_aci.d3t', 'ex41_quaternion.d3t', 'ex42_plain_tensor.d3t', ...
				'ex43_msc_complex_cal.d3t', 'ex45_free_text.d3t', 'ex18_juno_waves_wfrm.d3b'};
			for i = 1:numel(lFiles)
				ds = das3.read(tc.ex(lFiles{i}));
				for k = 1:numel(ds)
					lDims = [struct2cell(ds(k).coords); struct2cell(ds(k).data)];
					for j = 1:numel(lDims)
						for r = 1:numel(lDims{j}.roles)
							v = lDims{j}.(lDims{j}.roles{r});
							nAll = [v.intern v.extern];
							tc.verifyEqual(size(v.values, 1:numel(nAll)), nAll, ...
								sprintf('%s %s.%s', lFiles{i}, lDims{j}.name, lDims{j}.roles{r}));
							tc.verifyEqual(numel(v.values), prod(nAll));
						end
					end
				end
			end
		end

		function variesAndBroadcast(tc)
			% 16 x 47 x 4, the stream's k, j, i.  values holds what
			% differs; varies says over which indices, in that order;
			% broadcast fills in the rest
			ds = das3.read(tc.ex('ex20_tracers_aci.d3t'));
			tc.verifyEqual(ds.data.flux.center.varies, [true true true]);
			tc.verifyEqual(ds.coords.energy.center.varies, [false true false]);
			tc.verifyEqual(ds.coords.anode.center.varies, [true false false]);
			tc.verifyEqual(ds.coords.time.reference.varies, [false false true]);
			tc.verifyEqual(ds.coords.time.offset.varies, [false true false]);
			tc.verifyEqual(ds.coords.time.center.varies, [false true true]);
			% varies and shape line up with size()
			v = ds.coords.time.center;
			tc.verifyEqual(size(v.values, 1:3), ds.shape .^ v.varies);
			tc.verifyClass(ds.coords.time.center.varies, 'logical');
			% "Does flux vary with energy?" is a question about shared indices
			tc.verifyTrue(any(ds.data.flux.center.varies & ds.coords.energy.center.varies));
			tc.verifyFalse(any(ds.coords.anode.center.varies & ds.coords.energy.center.varies));

			e = das3.broadcast(ds, 'energy');
			tc.verifySize(e, [16 47 4]);
			tc.verifyClass(e, 'double');
			tc.verifyEqual(e(9, :, 3), ds.coords.energy.center.values);
			tc.verifyEqual(e(1, 5, 1), e(16, 5, 4));
			t = das3.broadcast(ds, 'time');
			tc.verifySize(t, [16 47 4]);
			tc.verifyEqual(t(7, :, :), ds.coords.time.center.values);
			f = das3.broadcast(ds, 'flux');
			tc.verifyEqual(f, ds.data.flux.center.values);       % nothing to repeat
			% Every variable now answers at the same address
			tc.verifyEqual([numel(e) numel(t)], [numel(f) numel(f)]);

			% A value's components come before the dataset's indices, and
			% are told from them though MATLAB keeps no size of 1 at the
			% end of location's 3 x 1 x 1 x 4
			p = das3.broadcast(ds, 'location');
			tc.verifySize(p, [3 16 47 4]);
			tc.verifyEqual(p(:, 9, 20, 2), ds.coords.location.center.values(:, 1, 1, 2));
			a = das3.broadcast(ds, 'anode');
			tc.verifySize(a, [3 16 47 4]);
			tc.verifyEqual(a(:, :, 30, 2), ds.coords.anode.center.values);
			% In one list, stream order, without a copy
			tc.verifySize(reshape(p, 3, []), [3 16*47*4]);
			% (the first 16 are one energy step's 16 look directions,
			% which share a time; then the next step)
			tc.verifyTrue(all(t(1:16) == t(1)));
			tc.verifyEqual(t(1:16:16*47), ds.coords.time.center.values(1, :, 1));

			% By role, and a variable handed over directly
			tc.verifySize(das3.broadcast(ds, 'time', 'reference'), [16 47 4]);
			o = das3.broadcast(ds, ds.coords.time.offset);
			tc.verifySize(o, [16 47 4]);
			tc.verifyEqual(o(3, :, 2), ds.coords.time.offset.values);
			% One that is not this dataset's
			tc.verifyError(@() das3.broadcast(ds, struct('values', ones(5, 5), 'varies', [true true true])), 'das3:argcheck');

			% Names: the field, or the stream's spelling whatever its
			% capitals.  A physical dimension is not a name, even when
			% only one dimension has it (anode is the one 'direction')
			tc.verifyEqual(das3.broadcast(ds, 'Energy'), e);
			tc.verifyEqual(ds.coords.anode.physdim, 'direction');
			tc.verifyError(@() das3.broadcast(ds, 'direction'), 'das3:nodim');
			tc.verifyError(@() das3.broadcast(ds, 'no_such'), 'das3:nodim');
			tc.verifyError(@() das3.broadcast(ds, 'time', 'std_dev'), 'das3:nodim');
			tc.verifyError(@() das3.broadcast(5, 'time'), 'das3:argcheck');

			% Nor when several share it
			ds = das3.read(tc.ex('ex11_juno_fgm_scse.d3t'));
			tc.verifyError(@() das3.broadcast(ds, 'B'), 'das3:nodim');
			tc.verifySize(das3.broadcast(ds, 'B_scse'), [3 30]);
			tc.verifySize(das3.broadcast(ds, 'time'), [30 1]);
			% One number for the whole of a dataset with one index is a
			% column of them, not a square
			c = struct('values', 5, 'varies', false, 'intern', zeros(1, 0), 'extern', 1);
			tc.verifyEqual(das3.broadcast(ds, c), repmat(5, 30, 1));

			% Several datasets: one at a time.  Text broadcasts too.
			ds = das3.read(tc.ex('ex45_free_text.d3t'));
			tc.verifyError(@() das3.broadcast(ds, 'time'), 'das3:argcheck');
			tc.verifyEqual(ds(2).data.note.center.varies, [false true]);
			c = das3.broadcast(ds(2), 'note');
			tc.verifySize(c, [3 3]);
			tc.verifyEqual(c(1, :), c(3, :));
			tc.verifyTrue(iscellstr(c));

			% A waveform: no center in the stream, the one made here serves
			ds = das3.read(tc.ex('ex18_juno_waves_wfrm.d3b'));
			tc.verifyEqual(das3.broadcast(ds, 'time'), ds.coords.time.center.values);
		end

		function complexNumbers(tc)
			% Sent as real and imaginary, or as magnitude and phase in
			% degrees: MATLAB's complex either way
			ds = das3.read(tc.ex('ex43_msc_complex_cal.d3t'));
			v = ds.data.cal_rect.center;
			tc.verifySize(v.values, [64 1]);
			tc.verifyFalse(isreal(v.values));
			tc.verifyClass(v.values, 'double');
			tc.verifyEqual(v.values(1), complex(-5.22e-02, -8.141e-01), 'AbsTol', 1e-12);
			tc.verifyEqual(v.form.kind, 'complex');
			tc.verifyEmpty(v.comps);

			p = ds.data.cal_polar.center;
			tc.verifySize(p.values, [64 1]);
			tc.verifyClass(p.values, 'single');
			tc.verifyEqual(p.form.system, 'polar');
			tc.verifyEqual(abs(p.values(1:2))', single([0.8158 0.9577]), 'RelTol', single(1e-5));
			tc.verifyEqual(rad2deg(angle(p.values(1:2)))', single([-93.67 -142.4]), 'RelTol', single(1e-5));
			% The file gives the same response both ways, to the four
			% digits it was written with
			tc.verifyEqual(double(p.values), v.values, 'AbsTol', 2e-3);
		end

		function coordinateNames(tc)
			% One server's Time is another's time.  Coordinates are found
			% in lower case; the stream's own spelling is in name.  Data
			% names are left as they are.
			ds = das3.read(tc.ex('ex07_cassini_rpws_wbr.d2s'));
			lCoords = fieldnames(ds.coords);
			tc.verifyEqual(lCoords, lower(lCoords));
			ds = das3.read(tc.ex('ex11_juno_fgm_scse.d3t'));
			tc.verifyTrue(isfield(ds.data, 'B_scse'));
			tc.verifyEqual(ds.data.B_scse.name, 'B_scse');
			ds = das3.read(tc.ex('ex27_epop_fai_mgf_blob.d3t'));
			tc.verifyTrue(isfield(ds.data, 'FAI_image'));
			tc.verifyTrue(isfield(ds.coords, 'geo_loc'));
		end

		function savesForOthers(tc)
			% A dataset is made of structs, cells, text and numbers only,
			% the things a MAT file holds in a form other programs read
			l = {'ex20_tracers_aci.d3t', 'ex45_free_text.d3t', 'ex27_epop_fai_mgf_blob.d3t', ...
			     'ex43_msc_complex_cal.d3t', 'ex09_juno_waves_survey.d2t'};
			for i = 1:numel(l)
				[ds, hdr] = das3.read(tc.ex(l{i}));
				tc.verifyEmpty(das3test.ReadTest.foreign(ds), l{i});
				tc.verifyEmpty(das3test.ReadTest.foreign(hdr), l{i});
			end
		end

		function raggedRecords(tc)
			% Records of differing length are padded to the longest
			ds = das3.read(tc.ex('ex19_cassini_ragged_wfrm.d3t'));
			tc.verifyEqual(ds.shape, [2048 3]);
			v = ds.data.Ex.center.values;
			tc.verifySize(v, [2048 3]);
			tc.verifyEqual(sum(~isnan(v), 1), [2048 1536 2048]);
			tc.verifyTrue(all(isnan(v(1537:end, 2))));
			tc.verifyEqual(v(1, :), single([5.449e-06 4.67e-06 4.67e-06]), 'RelTol', single(1e-6));

			ds = das3.read(tc.ex('ex33_cassini_ragged_utf8.d3t'));
			tc.verifyEqual(sum(~isnan(ds.data.Ex.center.values), 1), [5 3 1 6]);
		end

		function textAndBytes(tc)
			ds = das3.read(tc.ex('ex45_free_text.d3t'));
			tc.verifySize(ds, [2 1]);
			v = ds(1).data.note.center;
			% Text is a cell array of char, which a MAT file keeps for
			% other programs; string() is one call away
			tc.verifyTrue(iscellstr(v.values));
			tc.verifySize(v.values, [4 1]);
			tc.verifyEqual(v.values{1}, 'Heater 2 on; bus at 27.9 V, "nominal" per ops');
			tc.verifyTrue(contains(v.values{3}, [char(176) 'C']));      % degree sign, UTF-8 in
			tc.verifyEqual(v.values{4}, '');
			tc.verifyEqual(v.type, 'text');
			tc.verifyEmpty(v.fill);
			% Three records of up to three tags: a record is a column
			tc.verifyEqual(string(ds(2).data.tags.center.values), ...
				["FSW" "HEATER" "FSW"; "SAFE MODE" "" "RECOVER"; "" "" "OPS;MANUAL"]);

			% Images ride in the stream as their bytes, each its own length
			ds = das3.read(tc.ex('ex27_epop_fai_mgf_blob.d3t'));
			v = ds.data.FAI_image.center;
			tc.verifyClass(v.values, 'cell');
			tc.verifySize(v.values, [7 1]);
			tc.verifyEqual(v.values{1}(1:4), uint8([137 80 78 71]));    % PNG
			tc.verifyEqual(cellfun(@numel, v.values)', [29233 28777 27840 27264 26584 26387 26038]);
			tc.verifyEqual(v.type, 'bytes');
		end

		function integersAndNoRecords(tc)
			ds = das3.read(tc.ex('ex21_tracers_cdpu_status.d3b'));
			tc.verifyClass(ds.data.cmd_cnt.center.values, 'uint8');
			tc.verifyClass(ds.data.ace_hivolt.center.values, 'int8');
			tc.verifyTrue(iscellstr(ds.data.tis_mode.center.values));
			tc.verifySize(ds.data.cmd_cnt.center.values, [15 1]);

			% A packet that was declared and never sent
			ds = das3.read(tc.ex('ex08_cassini_rpws_survey.d2t'));
			tc.verifyEqual(numel(ds), 13);
			tc.verifyEqual(ds(6).shape, [73 0]);
			tc.verifySize(ds(6).data.amplitude.center.values, [73 0]);
			tc.verifyClass(ds(6).data.amplitude.center.values, 'single');
			tc.verifySize(ds(6).coords.time.center.values, [1 0]);
			tc.verifySize(das3.broadcast(ds(6), 'time'), [73 0]);
			tc.verifyClass(ds(6).coords.time.center.values, 'int64');
		end

		function everyExampleReads(tc)
			% Whatever das2C can read, das3mat turns into structs
			d = [dir(tc.ex('*.d3b')); dir(tc.ex('*.d3t')); dir(tc.ex('*.d2s')); dir(tc.ex('*.d2t'))];
			tc.verifyGreaterThan(numel(d), 60);
			for i = 1:numel(d)
				[ds, hdr] = das3.read(tc.ex(d(i).name));
				tc.verifyNotEmpty(hdr.version, d(i).name);
				tc.verifyNotEmpty(ds, d(i).name);
				for k = 1:numel(ds)
					lData = fieldnames(ds(k).data);
					tc.verifyNotEmpty(lData, d(i).name);
					for j = 1:numel(lData)
						dim = ds(k).data.(lData{j});
						tc.verifyNotEmpty(dim.roles, [d(i).name ' ' lData{j}]);
						v = dim.(dim.roles{1});
						% Laid out over the dataset: broadcast finds each
						% index where the layout says it is, and what comes
						% back ends in the dataset's shape
						sWhat = [d(i).name ' ' lData{j}];
						tc.verifyEqual(numel(v.varies), ds(k).rank, sWhat);
						try
							a = das3.broadcast(ds(k), v);
							n = [size(a) ones(1, ds(k).rank)];
							nLead = max(find(n ~= 1, 1, 'last'), ds(k).rank) - ds(k).rank; %#ok<MXFND>
							if isempty(nLead), nLead = 0; end
							tc.verifyEqual(n(nLead+1:nLead+ds(k).rank), ds(k).shape, sWhat);
						catch e
							tc.verifyFail([sWhat ': ' e.message]);
						end
					end
				end
			end
		end

		function whatWillNotRead(tc)
			tc.verifyError(@() das3.read(tc.ex('no_such_file.d3b')), 'das3:io');
			tc.verifyError(@() das3.read(tc.ex('ex22_mag_grid_vec.csv')), 'das3:io');
			% And the next read is none the worse for it
			ds = das3.read(tc.ex('ex11_juno_fgm_scse.d3t'));
			tc.verifyEqual(ds.shape, 30);
		end

		function packetRedefined(tc)
			% A das2 stream may reuse a packet number for a new layout part
			% way through.  Each layout is a dataset of its own.
			ds = das3.read(tc.ex('ex06_cassini_rpws_redef.d2t'));
			tc.verifyEqual(numel(ds), 8);
			tc.verifyEqual(sum(startsWith({ds.name}, 'lfr_01')), 3);
			tc.verifyEqual(numel(unique({ds.name})), 8);
		end

		function printing(tc)
			sOut = evalc('das3.read(tc.ex(''ex20_tracers_aci.d3t''))');
			tc.verifyTrue(contains(sOut, 'ds(1)  IPD  [16x47x4]'));
			tc.verifyTrue(contains(sOut, 'anode (direction)'));
			tc.verifyTrue(contains(sOut, '(made here)'));
			tc.verifyTrue(contains(sOut, 'annotation'));
			ds = das3.read(tc.ex('ex09_juno_waves_survey.d2t'));
			sOut = evalc('das3.show(ds)');
			tc.verifyTrue(contains(sOut, 'ds(4)  spec_dens_40  [38x300]'));
		end

		function times(tc)
			% TT2000 to datetime and back, to the nanosecond
			n = das3.tt2000('2026-06-08T01:02:03.123456789');
			tc.verifyClass(n, 'int64');
			t = das3.datetime(n);
			tc.verifyEqual(t.TimeZone, 'UTC');
			tc.verifyEqual(char(t), '2026-06-08T01:02:03.123456789');
			tc.verifyEqual(das3.tt2000(t), n);
			tc.verifyEqual(das3.tt2000(datetime(2026, 6, 8, 1, 2, 3.123456789)), n);   % no zone: UTC

			% The epoch, and the forms das programs take
			tc.verifyEqual(das3.tt2000('2000-01-01T11:58:55.816'), int64(0));
			tc.verifyEqual(das3.tt2000('2026-159T12:00'), das3.tt2000("2026-06-08T12:00"));
			tc.verifyError(@() das3.tt2000('not a time'), 'das3:argcheck');
			tc.verifyError(@() das3.tt2000(5), 'das3:argcheck');
			tc.verifyError(@() das3.datetime(5), 'das3:argcheck');

			% Leap seconds are counted: the last second of 2016 was two long
			tc.verifyEqual(das3.tt2000('2017-01-01T00:00:00.5') - das3.tt2000('2016-12-31T23:59:59.5'), ...
				int64(2e9));
			% and a datetime shows the leap second as the start of the next day
			tc.verifyEqual(char(das3.datetime(das3.tt2000('2016-12-31T23:59:60.25'))), ...
				'2017-01-01T00:00:00.250000000');

			% Shape is kept and fill is NaT, both ways
			n = das3.tt2000({'2026-06-08', '2026-06-09'; '2026-06-10', ''});
			tc.verifySize(n, [2 2]);
			tc.verifyEqual(n(2, 2), intmin('int64'));
			t = das3.datetime(n);
			tc.verifySize(t, [2 2]);
			tc.verifyTrue(isnat(t(2, 2)));
			tc.verifyEqual(das3.tt2000(t), n);
			tc.verifyEqual(n(1, 2) - n(1, 1), int64(86400e9));
		end
	end
end
