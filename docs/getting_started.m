%% Getting started with das3mat
% das3mat reads space physics data into MATLAB by name.  Data sources are
% listed in the das catalog, and a name from it is all a script needs: no
% server addresses and no files to download first.
%
% This page is a live script.  Click in the code below and press
% *Run Section* on the Live Editor tab.  It reads eight minutes of
% magnetic field data from the TRACERS-2 spacecraft and plots them.
% Nothing here asks for a login.

%% A plot in a few lines
sMag  = 'site:/uiowa/tracers/tracers-2/l2/mag_16sps_delta';
cPass = {'2026-05-04T01:29:59', '2026-05-04T01:38:07'};

ds = das3.get(sMag, 'time', cPass);

t    = das3.datetime(ds.coords.time.center.values);
sDim = ds.data.ts2_l2_mag_16sps_fac_deltab;

plot(t, sDim.center.values)
grid on
legend(sDim.center.comps)
ylabel(sprintf('%s (%s)', das3.prop(sDim, 'label'), sDim.center.units), 'Interpreter', 'none')
title(das3.prop(sDim, 'summary'), 'Interpreter', 'none')

%%
% That is the magnetic field the spacecraft measured, less the field a
% model of the Earth predicts there.  The label, the units and the names
% of the three components all came with the data.
%
% Change the times, or the name, and run the section again.

%% The tutorial
% Three example scripts come with das3mat.  They show how to find a data
% source in the catalog, how to see what one offers, and how to plot
% lines, a spectrum and a spectrogram.  This gets you copies to work in:

das3.examples

%%
% It makes a folder named |das3_examples| in the current folder and opens
% the first script.  To take a script a step at a time, as on this page,
% right-click it in the Current Folder browser and choose
% *Open as Live Script*.
%
% * |ex01_cat_list| finds data sources in the catalog
% * |ex02_src_info| shows what a source offers and checks a request before it is sent
% * |ex03_first_plot| reads data and plots it

%% More
% Every function has help, |help das3.get| for one.  The project and its
% README are at https://github.com/das-developers/das3mat
