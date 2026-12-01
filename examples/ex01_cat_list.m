%% das3 example 1: Finding data sources in the catalog
% das data sources are found through a catalog: a tree of small files,
% kept by the groups that publish data, in which every data source has a
% name such as site:/uiowa/tracers/tracers-2/l2/mag_16sps_full.  This
% example shows what kind of name that is, looks at the tree one level at
% a time, lists everything the TRACERS mission has in it, and then picks
% through that list.
%
% Nothing here reads data and nothing asks for a login.  Run the file
% whole, or a section at a time with Run Section in the editor.
% publish('ex01_cat_list') makes a web page of it, output included.
%
% The next example, ex02_src_info, looks closely at one of the sources
% found here.

%% Where names start
% das3.node prints what is at a place in the catalog.  With no argument
% that place is the root, and the root's children are whole catalogs, each
% kept by a different group.

das3.node

%% Names are URIs
% The three names above are URIs, Uniform Resource Identifiers (RFC 3986),
% of the kind that name a thing without saying where it is kept.  A URL
% is the other kind: it says which server has the thing.  Servers get
% renamed and data gets moved, and a name should outlast both.  So the
% catalog is what turns names into servers, and your scripts hold only
% names.
%
% These names are in the "tag" URI scheme (RFC 4151):
%
%   tag:das2.org,2012:site:/uiowa/tracers
%
% A tag begins with an internet domain and a date on which its owner held
% it, here das2.org in 2012.  Anyone who has held a domain can coin tags
% under it, and no central authority has to be asked, which suits a
% catalog that many groups add to.  The catalog is built to take names in
% other URI schemes as well, though tags are all it holds today.  A DOI,
% the identifier publishers give to papers and datasets, is one such
% name: doi:10.5555/example
%
% The tag part is a lot to type, so das3 takes 'site:' as short for
% 'tag:das2.org,2012:site:'.  Both spellings below are the same node.

sShort = das3.node('site:/uiowa/tracers');
sFull  = das3.node('tag:das2.org,2012:site:/uiowa/tracers');

fprintf('\nThe same node by either name: %d\n', isequal(sShort, sFull));
fprintf('Its full name: %s\n\n', sFull.uri);

%% One level at a time
% Given a name, a path from here on, das3.node prints what is there.  For
% a catalog that is its children and the separator that goes between its
% path and a child's name.

das3.node('site:/uiowa')

%%
% So the TRACERS line above is looked at with:

fprintf('\nOne level down:\n\n');
das3.node('site:/uiowa/tracers')

%%
% And the leading spacecraft of the pair with:

fprintf('\nAnd one more:\n\n');
das3.node('site:/uiowa/tracers/tracers-2')

%% Everything under a point
% Walking down by hand is fine for finding one thing.  das3.list does the
% walk for you and prints every item below a path, however deep, with the
% path to give das3.get for it.  Only the catalogs are read, each one
% once, so this takes seconds the first time and no time after that.
%
% Change sTop to list a different part of the tree: one level of data,
% 'site:/uiowa/tracers/tracers-2/l2', or every mission, 'site:/uiowa'.

sTop = 'site:/uiowa/tracers';

fprintf('\nEverything under %s:\n\n', sTop);
das3.list(sTop)

%% The list as data
% With an output das3.list prints nothing and returns a struct array, one
% element per item.

L = das3.list(sTop);

fprintf('\n%d items, of type: %s.  The first one:\n\n', numel(L), ...
	strjoin(unique({L.type}), ', '));
disp(L(1))

%% Picking through it
% The fields are plain text, so the usual text functions find things.
% Here, every item whose title mentions the magnetic field:

bMag = contains({L.title}, 'magnetic', 'IgnoreCase', true);

fprintf('\n%d of %d titles mention "magnetic":\n\n', sum(bMag), numel(L));
for s = L(bMag)'
	fprintf('  %s\n', s.path);
end

%%
% Paths can be searched the same way.  Level 2 is where the science
% datasets open to everyone are kept:

bL2 = contains({L.path}, '/l2/');

fprintf('\n%d items are under a catalog named "l2":\n\n', sum(bL2));
for s = L(bL2)'
	fprintf('  %-52s %s\n', s.path, s.title);
end

%% How much is under each branch
% das3.node with an output returns a struct too.  Its children field has
% the name, type and title of each child, and a uri that das3.node and
% das3.list take as a path.  Listing each child in turn gives a count per
% branch: first for the point listed above, then for one spacecraft.  The
% catalogs were all read above, so this asks no server for anything.

for sAt = {sTop, 'site:/uiowa/tracers/tracers-2'}
	sNode = das3.node(sAt{1});

	fprintf('\nItems under each child of %s:\n\n', sAt{1});
	for sKid = sNode.children'
		nItems = numel(das3.list(sKid.uri));
		fprintf('  %-10s %4d  %s\n', sKid.name, nItems, sKid.title);
	end
end

%% Using a path from the list
% An item's path is all the other functions need.  Here one is picked out
% of the list and given to das3.source, which prints what that source
% offers.

iPick = find(endsWith({L.path}, 'tracers-2/l2/mag_16sps_full'), 1);
if isempty(iPick), iPick = 1; end       % sTop was changed, take any

fprintf('\nPicked item %d, %s:\n\n', iPick, L(iPick).path);
das3.source(L(iPick).path)

%% Next: Example 2, What a Source Offers
% The printout above is everything the catalog says about one source, all
% at once.  The next example, ex02_src_info, takes the same source and
% goes through it a piece at a time:
%
% * its examples, the ready made requests its author chose
% * the keys a request can set, and the values each one allows
% * whether it will ask for a login
% * the ways it is served, and in which formats
% * how to check a request of your own before sending it
%
% It stops one step short of reading data.  Example 3, ex03_first_plot,
% takes that step and plots what comes back.
