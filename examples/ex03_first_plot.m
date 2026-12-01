%% das3 example 3: A first plot
% Examples 1 and 2 found a data source and read what it offers.  This one
% reads data and plots it, starting with the shortest path from a catalog
% name to a figure and then adding one idea at a time:
%
% * a plot in three lines
% * the same plot, labelled by the data itself
% * the strength of a vector field
% * one slice of a waveform
% * the spectrum of that slice
% * every spectrum of a pass, drawn as an image
% * a line computed from one instrument drawn over another's data
%
% The data are from TRACERS-2 as it passed over the south polar region on
% 2026-05-04, eight minutes of one orbit.  The three sources used are open to
% all, so nothing asks for a login.  Run the file whole, or a section at a
% time with Run Section in the editor.

%% Get data, plot data
% das3.get reads from a source into memory.  The first output is the data.
% Times come as integers, see below, and das3.datetime makes MATLAB
% datetimes of them for plotting.

sMag  = 'site:/uiowa/tracers/tracers-2/l2/mag_16sps_delta';
cPass = {'2026-05-04T01:29:59', '2026-05-04T01:38:07'};

[ds, hdr] = das3.get(sMag, 'time', cPass);

t  = das3.datetime(ds.coords.time.center.values);
dB = ds.data.ts2_l2_mag_16sps_fac_deltab.center.values;

figure
plot(t, dB)

%%
% That is the magnetic field the spacecraft measured, less the field a
% model of the Earth predicts there.  Electric currents flowing along the
% field lines are one of the things that show up in what is left over,
% and the swing just after 01:32 is likely the spacecraft crossing a
% sheet of them.

%% What came back
% das3.show prints the layout of what das3.get returned.  ds is a struct
% with two parts.  "coords" says where and when the measurements were
% made, here a time for each.  "data" is what was measured.  Each entry in
% them is a physical dimension, and each of those holds one or more
% variables.  "center" is the usual one: the value at the middle of a
% measurement.

das3.show(ds, hdr)

%% Let the data label the plot
% Everything a plot needs to say is in the dataset.  The dimension has
% properties, looked up by name with das3.prop.  The variable has its
% units, the names of its components and the frame they are measured in.

sDim = ds.data.ts2_l2_mag_16sps_fac_deltab;
sVar = sDim.center;

figure
plot(t, sVar.values)
grid on
legend(sVar.comps)
ylabel(sprintf('%s (%s)', das3.prop(sDim, 'label'), sVar.units), 'Interpreter', 'none')
title(sprintf('%s, frame %s', das3.prop(sDim, 'summary'), sVar.form.frame), ...
	'Interpreter', 'none')

%%
% What x, y and z mean in that frame is in the data as well.

sNotes = das3.prop(sDim, 'notes');
fprintf('\n%s\n', regexprep(sNotes, '(.{1,72})(\s+|$)', '$1\n'));

%% Whose data it is
% The stream that carried the dataset describes itself too.  hdr holds
% those properties.  It is worth a moment to see who to credit and what
% the rules are before using data in a talk or a paper.

fprintf('\nPI:           %s, %s\n', das3.prop(hdr, 'PI_name'), ...
	das3.prop(hdr, 'PI_affiliation'));
fprintf('Acknowledge:  %s\n', das3.prop(hdr, 'Acknowledgement'));
fprintf('Rules of use: %s\n', das3.prop(hdr, 'Rules_of_use'));
fprintf('Version:      %s\n', das3.prop(hdr, 'Data_version'));

%% About the times
% Times arrive as 64 bit integers counting nanoseconds, a scale called
% TT2000 that also counts leap seconds.  Integers subtract exactly, so
% the spacing of the samples can be had to the nanosecond.

nTime = ds.coords.time.center.values;

fprintf('\nTimes are %s, in units of %s\n', class(nTime), ds.coords.time.center.units);
fprintf('%d samples from %s to %s\n', numel(nTime), char(t(1)), char(t(end)));
fprintf('%.4f seconds apart, or %.1f a second\n', ...
	double(median(diff(nTime)))*1e-9, 1e9/double(median(diff(nTime))));

%% The strength of a field
% A vector variable has its components as the first dimension of the
% array and the measurements as the last: here 3 by 7808.  B(1,:) is the x
% component at every time and B(:,1) is the first vector.  The strength
% of the field is the length of each column.
%
% This is a second source, the whole field and not the difference from a
% model.

sFull = 'site:/uiowa/tracers/tracers-2/l2/mag_16sps_full';

dsB  = das3.get(sFull, 'time', cPass);
tB   = das3.datetime(dsB.coords.time.center.values);
B    = dsB.data.ts2_l2_mag_16sps_gei2000_b.center.values;
Bmag = vecnorm(B);

fprintf('\nB is %d by %d, %s\n', size(B, 1), size(B, 2), ...
	dsB.data.ts2_l2_mag_16sps_gei2000_b.center.units);

figure
plot(tB, Bmag)
grid on
ylabel('|B| (nT)')
title('Strength of the magnetic field along the pass')

%% One slice of a waveform
% The third source is the search coil magnetometer, which samples the
% field's fast changes 2048 times a second.  It sends them in records of
% 1024 samples, so the array has three dimensions: 3 components by 1024
% samples by 975 records.

sCoil = 'site:/uiowa/tracers/tracers-2/l2/msc_bac';

dsW = das3.get(sCoil, 'time', cPass);

das3.show(dsW)

%%
% Time has three variables here.  "reference" is when each record starts
% and "offset" is how long after that each of its samples was taken.
% das3 adds the two up into "center", one time per sample, which is the
% same size as one component of the data and so plots against it.
%
% Here is the y component of one record, half a second of data, drawn
% against its offsets.

w    = dsW.data.ts2_l2_bac_tscs.center.values;
nOff = dsW.coords.time.offset.values;
tRec = das3.datetime(dsW.coords.time.reference.values);

[~, iRec] = min(abs(tRec - datetime(2026, 5, 4, 1, 30, 43, 'TimeZone', 'UTC')));

figure
plot(double(nOff)*1e-6, w(2, :, iRec))
grid on
xlabel(sprintf('Milliseconds after %s', char(tRec(iRec))))
ylabel(sprintf('B y (%s)', dsW.data.ts2_l2_bac_tscs.center.units))
title(sprintf('Record %d of %d, %s', iRec, numel(tRec), ...
	das3.prop(dsW.data.ts2_l2_bac_tscs, 'title')), 'Interpreter', 'none')

%% The spectrum of that slice
% A Fourier transform says how much of that wiggle is at each frequency.
% The sample rate comes from the data: it is one over the spacing of the
% offsets.  Those are whole nanoseconds, so the answer is rounded.  A
% window that fades the ends of the slice to zero keeps its cut edges
% from showing up as false signal.

fs  = round(1e9 / double(nOff(2) - nOff(1)));

N   = 512;
win = 0.5 - 0.5*cos(2*pi*(0:N-1)'/N);
f   = (0:N/2)' * fs/N;

x   = double(w(2, 1:N, iRec))';
X   = fft(x .* win);
psd = 2*abs(X(1:N/2+1)).^2 / (fs*sum(win.^2));

fprintf('\n%g samples a second, so %d samples resolve %g Hz\n', fs, N, fs/N);

figure
loglog(f(2:end), psd(2:end))
grid on
xlabel('Frequency (Hz)')
ylabel('Power (nT^2 / Hz)')
title(sprintf('Spectrum of %d samples of record %d', N, iRec))

%% Every spectrum, as an image
% One spectrum is a moment.  Doing the same for the whole pass, and
% drawing each spectrum as one column of an image, shows how the waves
% come and go.  That works because the records follow one another with no
% gaps, which is worth checking and not assuming:

nGap = unique(diff(dsW.coords.time.reference.values));

fprintf('\nRecords start %s ns apart, and %d samples take %d ns\n', ...
	mat2str(nGap), size(w, 2), round(size(w, 2)*1e9/fs));

%%
% So the records can be laid end to end as one long series.  Each
% spectrum is of 512 samples and starts 256 after the one before, so
% every sample is used twice.  iAt has one column of sample numbers for
% each spectrum, and fft works down the columns.

x     = reshape(double(w(2, :, :)), [], 1);
tAll  = das3.datetime(dsW.coords.time.center.values(:));

nStep = N/2;
nSpec = floor((numel(x) - N)/nStep) + 1;
iAt   = (0:N-1)' + (0:nSpec-1)*nStep + 1;

X     = fft(x(iAt) .* win);
psd   = 2*abs(X(1:N/2+1, :)).^2 / (fs*sum(win.^2));
tSpec = tAll(iAt(N/2, :));

% Colors from the 5th to the 99.5th percentile, so a few loud spots do
% not wash out the rest
rSort = sort(log10(psd(:)));
rLim  = rSort(round([0.05 0.995]*numel(rSort)))';

fprintf('%d spectra of %d frequencies\n', size(psd, 2), size(psd, 1));

figure
pcolor(tSpec, f, log10(psd))
shading flat
caxis(rLim)
ylabel('Frequency (Hz)')
title('Search coil, y component')
hBar = colorbar;
ylabel(hBar, 'log_{10} nT^2 / Hz')

%%
% The band of power between 200 and 600 Hz in the first minutes has
% faded by the time of the swing in the first plot, the likely current
% sheet, where the power below 100 Hz comes up.  The thin level lines
% that last the whole pass and change with nothing are probably the
% spacecraft's own noise.

%% One instrument explains another
% A proton in a magnetic field circles the field line at a rate set by
% the strength of the field alone, the proton cyclotron frequency.  It is
% often used as a yardstick for waves at these frequencies.  The field
% strength came from the magnetometer three plots ago, so the line can be
% drawn over the search coil's picture, and the bright band of the first
% minutes appears to lie under it.

rCharge = 1.602176634e-19;         % coulombs
rMass   = 1.67262192369e-27;       % kilograms, a proton
fcp     = rCharge * (Bmag*1e-9) / (2*pi*rMass);

fprintf('\nProton cyclotron frequency: %.0f to %.0f Hz\n', min(fcp), max(fcp));

figure
pcolor(tSpec, f, log10(psd))
shading flat
caxis(rLim)
hold on
plot(tB, fcp, 'w', 'LineWidth', 1.5)
hold off
ylabel('Frequency (Hz)')
title('Search coil, y component, with the proton cyclotron frequency')
hBar = colorbar;
ylabel(hBar, 'log_{10} nT^2 / Hz')

%% Where to go from here
% That is the whole route: find a source (example 1), read what it offers
% (example 2), then get data and plot it.  Things to try next:
%
% * change cPass to another pass; example 2 shows the range each source
%   covers
% * plot another component of the search coil by changing the 2 in
%   w(2, :, :)
% * read a different source found with das3.list
%
% help das3.get describes everything a dataset can hold, and das3.show
% prints any of them.
