/* Copyright (C) 2026 Chris Piker <chris-piker@uiowa.edu>
 *
 * This file is part of das3mat, a MATLAB binding for the das2C library.
 *
 * das3mat is released under the MIT license.  The full text is in the file
 * LICENSE at the top of the source tree.
 *
 * SPDX-License-Identifier: MIT
 */

/* History
 *
 * 2026-10-31  CF 5.1      First version: catalog nodes and sources as structs
 * 2026-11-29  CF 5.2, CP  Rewritten for das2C v3.0.8, adds server failover,
 *                         get into memory
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* Catalog nodes, sources and requisitions as MATLAB structs.
 *
 * The library resolves paths and reads nodes (DasCat, DasNode), describes
 * sources (DasSrc) and turns requisitions into URLs (DasReq,
 * DasSrc_reqUrl).  What lives here is the choice of which source to use
 * when a path names a collection, which of a source's servers to ask, and
 * the spelling of all of it as mx structs.  Compare utilities/das_fetch.c,
 * which makes the same choices for a terminal.
 */

#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>
#include <strings.h>
#include <inttypes.h>
#include <time.h>

#include <das3/node.h>
#include <das3/json.h>
#include <das3/xport.h>

#include "das3mex.h"

/* ************************************************************************* */
/* Small helpers */

static bool isDigits(const char* s)
{
	if((s == NULL)||(*s == '\0')) return false;
	for(; *s; ++s) if(!isdigit((unsigned char)*s)) return false;
	return true;
}

static const char* jstr(const DasJdo* p, const char* sPath)
{
	return (p == NULL) ? NULL : DasJdo_str(DasJdo_subtree(p, sPath));
}

/* A lookup failed.  das2C says why, in a sentence that names what the
 * nearest catalog does list; what is added here is the error identifier,
 * and the remedy for the one mistake it cannot know is a mistake.  Paths start at the root of the das
 * catalog unless das3.seed says otherwise, so every path is a full name,
 * and a path written from lower down, the way das_fetch takes them, finds
 * nothing under the root.  Does not return. */
static void raiseMiss(DasCat* pCat, const das_catmiss* pMiss, const char* sPath)
{
	/* A document that would not load is the network's doing or a login's,
	   not a mistake in the path, and a script may want to tell them apart */
	if((pMiss->nCause == DASMISS_LOAD) && (pMiss->nHttp != 0)){
		bool bAuth = (pMiss->nHttp == 401) || (pMiss->nHttp == 403);
		das3mex_fail(bAuth ? ERRID_AUTH : ERRID_SERVER, "%s", pMiss->sMsg);
	}

	bool bAtRoot = (pMiss->nCause == DASMISS_NOCHILD) && (pMiss->pNear != NULL) &&
		(DasNode_pathUri(pMiss->pNear) == NULL) && (DasCat_seedUrl(pCat) == NULL);
	if(bAtRoot && (sPath != NULL) && !dasurl_hasScheme(sPath))
		das3mex_fail(ERRID_NODE, "%s.  Paths are full catalog names, for example "
		             "site:/uiowa/juno/wav/survey; das3.seed can start them lower down",
		             pMiss->sMsg);
	das3mex_fail(ERRID_NODE, "%s", pMiss->sMsg);
}

/* ************************************************************************* */
/* Choosing a source under a collection
 *
 * Catalog paths usually stop at a Collection or SourceSet whose children
 * are the actual sources: a das stream, CSV, CDF, maybe raw packets.  The
 * library will not choose, it is not its business what a client can read
 * (see DasSrc_loadable).  This binding wants das streams, so by default
 * the stream types are asked for one at a time, das3 before das2, binary
 * before text, then anything; the first type any source provides settles
 * it.  A caller's accept list is one ask: everything that provides any of
 * the listed types qualifies, and more than one match is an error naming
 * them, so the user puts one on the end of the path. */

/* Is sNeed, uNeed characters, anywhere in the first uHay of sHay, ignoring
   case? */
static bool strnicontains(const char* sHay, size_t uHay, const char* sNeed, size_t uNeed)
{
	for(size_t u = 0; u + uNeed <= uHay; ++u)
		if(strncasecmp(sHay + u, sNeed, uNeed) == 0) return true;
	return false;
}

/* Does a child's catalog entry provide any media type in the list?  The
   list is a set compared ignoring case: an item with a '/' is a whole
   media type, one without is looked for anywhere in the type, so "csv"
   finds text/csv.  The bare wildcard takes anything, including an entry
   with no provides list at all.  The rule is das_fetch's. */
static bool stubProvides(const DasJdo* pStub, const char* sAccept)
{
	const DasJdo* pProv = (pStub == NULL) ? NULL : DasJdo_subtree(pStub, "provides");
	bool bList = (pProv != NULL) && (pProv->type == DASJSONTYPE_ARY);

	const char* sWant = sAccept;
	while(true){
		sWant += strspn(sWant, ", \t");
		size_t uWant = strcspn(sWant, ", \t");
		if(uWant == 0) return false;
		if((uWant == 3) && (strncmp(sWant, "*/*", 3) == 0)) return true;
		if(bList){
			bool bWhole = (memchr(sWant, '/', uWant) != NULL);
			for(const DasJsonAryEl* pEl = DasJdo_aryFirst(pProv); pEl; pEl = pEl->next){
				const char* sHas = DasJdo_str(pEl->value);
				if(sHas == NULL) continue;
				size_t uHas = strcspn(sHas, "; \t");
				if(bWhole){
					if((uHas == uWant) && (strncasecmp(sWant, sHas, uWant) == 0)) return true;
				}
				else if(strnicontains(sHas, uHas, sWant, uWant)) return true;
			}
		}
		sWant += uWant;
	}
}

static const DasJdo* childStub(const DasNode* pNode, const char* sName)
{
	size_t uKids = DasNode_numSubs(pNode);
	for(size_t u = 0; u < uKids; ++u)
		if(strcmp(DasNode_subNameAt(pNode, u), sName) == 0) return DasNode_subStubAt(pNode, u);
	return NULL;
}

/* What to call a node in a message: its URI, or for a root where it came from */
static const char* nodeCalled(const DasNode* pNode)
{
	const char* sUri = DasNode_pathUri(pNode);
	return ((sUri != NULL) && (sUri[0] != '\0')) ? sUri : DasNode_srcUrl(pNode);
}

DasSrc* mxsrc_pick(const char* sPath, const char* sAccept)
{
	DasCat* pCat = das3mex_cat();
	das_catmiss miss;
	DasNode* pNode = DasCat_resolve(pCat, sPath, &miss);
	if(pNode == NULL) raiseMiss(pCat, &miss, sPath);

	DasSrc* pSrc = NULL;
	if(DasNode_isStreamSrc(pNode)){
		if((pSrc = new_DasSrc_node(pNode)) == NULL) das3mex_raise(ERRID_NODE, NULL);
		return pSrc;
	}

	const char* aNames[DAS3MEX_MAX_KIDS];
	size_t uKids = DasSrc_loadable(pNode, aNames, DAS3MEX_MAX_KIDS);
	if(uKids == 0)
		das3mex_fail(ERRID_NODE, "Nothing under %s is a data source das3 can fetch from",
		             nodeCalled(pNode));
	if(uKids > DAS3MEX_MAX_KIDS) uKids = DAS3MEX_MAX_KIDS;

	/* One ask per type by default so das3 beats das2 instead of tying with
	   it, and a CSV only collection still works for 'file' queries; one ask
	   when the caller said what they can read */
	const char* aAsk[5] = {
		DEF_ACCEPT_DAS3_BIN, DEF_ACCEPT_DAS3_TEXT, DEF_ACCEPT_DAS2_BIN, DEF_ACCEPT_DAS2_TEXT, "*/*"
	};
	size_t uAsks = 5;
	if(sAccept != NULL){ aAsk[0] = sAccept; uAsks = 1; }

	const char* aPick[DAS3MEX_MAX_KIDS];
	size_t uPick = 0;
	const char* sAsk = NULL;
	for(size_t a = 0; (a < uAsks) && (uPick == 0); ++a){
		sAsk = aAsk[a];
		for(size_t k = 0; k < uKids; ++k)
			if(stubProvides(childStub(pNode, aNames[k]), sAsk)) aPick[uPick++] = aNames[k];
	}
	if(uPick != 1){
		char sMsg[1024];
		size_t n;
		if(uPick == 0)
			n = snprintf(sMsg, sizeof(sMsg), "Nothing under %s provides %s, the sources it has are:",
			             nodeCalled(pNode), sAsk);
		else
			n = snprintf(sMsg, sizeof(sMsg), "%s offers %d sources for %s, put one on the end of the path:",
			             nodeCalled(pNode), (int)uPick, sAsk);
		const char** aShow = (uPick == 0) ? aNames : aPick;
		size_t uShow = (uPick == 0) ? uKids : uPick;
		for(size_t u = 0; (u < uShow) && (n < sizeof(sMsg)); ++u)
			n += snprintf(sMsg + n, sizeof(sMsg) - n, " %s", aShow[u]);
		das3mex_fail(ERRID_NODE, "%s", sMsg);
	}

	/* Loaded by the session, so its logins and cache follow */
	DasNode* pSub = DasCat_subNode(pCat, pNode, aPick[0], &miss);
	if(pSub == NULL)
		das3mex_fail(ERRID_NODE, "Couldn't load source '%s' under %s: %s", aPick[0],
		             nodeCalled(pNode), miss.sMsg);
	if((pSrc = new_DasSrc_node(pSub)) == NULL) das3mex_raise(ERRID_NODE, NULL);
	return pSrc;
}

/* ************************************************************************* */
/* das3mex('node', path) */

static const char* nodeTypeName(const DasNode* pNode)
{
	const char* s = jstr(DasNode_jdo(pNode, NULL), DASNODE_FRAG_TYPE);
	return s ? s : "Node";
}

mxArray* mxsrc_node(const char* sPath)
{
	DasCat* pCat = das3mex_cat();
	das_catmiss miss;
	DasNode* pNode = DasCat_resolve(pCat, sPath, &miss);
	if(pNode == NULL) raiseMiss(pCat, &miss, sPath);

	const char* aF[] = {
		"type", "name", "label", "title", "summary", "version", "uri", "url",
		"separator", "iscatalog", "issource", "children"
	};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "type", mx_str(nodeTypeName(pNode)));
	/* The name is the key the parent lists the node under, so a seed, the
	   root and a node loaded by location have none.  The label is the text
	   for people. */
	mxSetField(pS, 0, "name", mx_str(DasNode_name(pNode)));
	mxSetField(pS, 0, "label", mx_str(DasNode_label(pNode)));
	mxSetField(pS, 0, "title", mx_str(DasNode_title(pNode)));
	mxSetField(pS, 0, "summary", mx_str(DasNode_summary(pNode)));
	mxSetField(pS, 0, "version", mx_str(DasNode_version(pNode)));
	/* "" for a root, which has no URI; url says where it was read from */
	const char* sUri = DasNode_pathUri(pNode);
	const char* sSep = DasNode_isCatalog(pNode) ? DasNode_pathSep(pNode) : NULL;
	mxSetField(pS, 0, "uri", mx_str(sUri));
	mxSetField(pS, 0, "url", mx_str(DasNode_srcUrl(pNode)));
	mxSetField(pS, 0, "separator", mx_str(sSep));
	mxSetField(pS, 0, "iscatalog", mxCreateLogicalScalar(DasNode_isCatalog(pNode)));
	mxSetField(pS, 0, "issource", mxCreateLogicalScalar(DasNode_isStreamSrc(pNode)));

	size_t uKids = DasNode_numSubs(pNode);
	const char* aK[] = {"name", "uri", "type", "title", "loadable", "provides"};
	mxArray* pKids = mxCreateStructMatrix(uKids, 1, sizeof(aK)/sizeof(aK[0]), aK);
	char sKidUri[DAS3MEX_PATH_SZ];
	for(size_t u = 0; u < uKids; ++u){
		const DasJdo* pStub = DasNode_subStubAt(pNode, u);
		const char* sName = DasNode_subNameAt(pNode, u);
		const char* sT = jstr(pStub, DASNODE_FRAG_TYPE);
		const char* sDesc = jstr(pStub, DASNODE_FRAG_TITLE);
		if(sDesc == NULL) sDesc = jstr(pStub, DASNODE_FRAG_LABEL);
		if(sDesc == NULL) sDesc = jstr(pStub, DASNODE_FRAG_DESC);

		/* The child's own path, ready to hand back to das3.node.  Composed
		   the way a walk composes it; the separator is the parent's and may
		   be empty, as it is for the das2 node and for a root. */
		snprintf(sKidUri, sizeof(sKidUri), "%s%s%s", sUri ? sUri : "",
		         (sUri && sSep) ? sSep : "", sName ? sName : "");

		mxSetField(pKids, u, "name", mx_str(sName));
		mxSetField(pKids, u, "uri", mx_str(sKidUri));
		mxSetField(pKids, u, "type", mx_str(sT));
		mxSetField(pKids, u, "title", mx_str(sDesc));
		mxSetField(pKids, u, "loadable", mxCreateLogicalScalar(DasNode_subTypeAt(pNode, u) != DASNODETYPE_INV));

		/* The media types a source child provides, what mxsrc_pick chooses on */
		const DasJdo* pProv = (pStub == NULL) ? NULL : DasJdo_subtree(pStub, "provides");
		size_t uProv = 0;
		if((pProv != NULL) && (pProv->type == DASJSONTYPE_ARY))
			for(const DasJsonAryEl* pEl = DasJdo_aryFirst(pProv); pEl; pEl = pEl->next) ++uProv;
		mxArray* pC = mxCreateCellMatrix(1, uProv);
		size_t i = 0;
		if(uProv > 0)
			for(const DasJsonAryEl* pEl = DasJdo_aryFirst(pProv); pEl; pEl = pEl->next)
				mxSetCell(pC, i++, mx_str(DasJdo_str(pEl->value)));
		mxSetField(pKids, u, "provides", pC);
	}
	mxSetField(pS, 0, "children", pKids);
	return pS;
}

/* ************************************************************************* */
/* das3mex('source', path, accept) */

/* The type of one value: the node's spelling when it gave one, else a name
   for what the library inferred.  A list property is typed by its items. */
static const char* propTypeName(const DasSrcProp* p)
{
	const char* s = DasSrcProp_typeName(p);
	if((s != NULL) && (s[0] != '\0')) return s;
	switch(DasSrcProp_type(p)){
	case DASSRCPROPTYPE_BOOL: return "boolean";
	case DASSRCPROPTYPE_INT:  return "integer";
	case DASSRCPROPTYPE_REAL: return "real";
	case DASSRCPROPTYPE_TIME: return "isotime";
	case DASSRCPROPTYPE_ENUM: return "enum";
	default:                  return "string";
	}
}

/* One section as a struct array of properties.  Fixed properties are
 * included with fixed=true; they say what the stream will look like, and
 * the MATLAB printer decides whether to show them. */
static mxArray* sectionToMx(const DasSrc* pSrc, das_srcsec sec)
{
	size_t uGroups = DasSrc_numGroups(pSrc, sec);
	size_t uRows = 0;
	for(size_t g = 0; g < uGroups; ++g)
		uRows += DasSrcGroup_numProps(DasSrc_groupAt(pSrc, sec, g));

	const char* aF[] = {
		"key", "group", "name", "type", "units", "default", "required", "fixed",
		"values", "min", "max", "multi", "count", "title"
	};
	mxArray* pA = mxCreateStructMatrix(uRows, 1, sizeof(aF)/sizeof(aF[0]), aF);
	char sTitle[64];
	size_t r = 0;
	for(size_t g = 0; g < uGroups; ++g){
		const DasSrcGroup* pG = DasSrc_groupAt(pSrc, sec, g);
		for(size_t i = 0; i < DasSrcGroup_numProps(pG); ++i, ++r){
			const DasSrcProp* p = DasSrcGroup_propAt(pG, i);
			const DasSrcCtrl* pC = DasSrcProp_ctrl(p);
			mxSetField(pA, r, "key", mx_str(DasSrcProp_key(p)));
			mxSetField(pA, r, "group", mx_str(DasSrcGroup_name(pG)));
			mxSetField(pA, r, "name", mx_str(DasSrcProp_name(p)));
			mxSetField(pA, r, "type", mx_str(propTypeName(p)));
			mxSetField(pA, r, "units", mx_str(DasSrcProp_units(p)));
			mxSetField(pA, r, "default", mx_str(DasSrcProp_value(p)));
			mxSetField(pA, r, "required", mxCreateLogicalScalar(pC ? DasSrcCtrl_isRequired(pC) : false));
			mxSetField(pA, r, "fixed", mxCreateLogicalScalar(pC == NULL));
			mxSetField(pA, r, "title", mx_str(DasSrcProp_title(p, sTitle, sizeof(sTitle))));

			size_t uEnum = pC ? DasSrcCtrl_numEnums(pC) : 0;
			mxArray* pVals = mxCreateCellMatrix(1, uEnum);
			for(size_t e = 0; e < uEnum; ++e) mxSetCell(pVals, e, mx_str(DasSrcCtrl_enumAt(pC, e)));
			mxSetField(pA, r, "values", pVals);
			const char* sLo = "";
			const char* sHi = "";
			if(pC) DasSrcCtrl_range(pC, &sLo, &sHi);
			mxSetField(pA, r, "min", mx_str(sLo));
			mxSetField(pA, r, "max", mx_str(sHi));

			/* A list property takes several values, 'lfdr', {'Ex', 'Ew'}.
			   count is how many: [fewest most], most Inf when the node sets
			   no limit, and [1 1] for an ordinary property. */
			size_t uLo = 1, uHi = 1;
			bool bMulti = DasSrcProp_multi(p, &uLo, &uHi);
			mxSetField(pA, r, "multi", mxCreateLogicalScalar(bMulti));
			mxArray* pCount = mxCreateDoubleMatrix(1, 2, mxREAL);
			double* pD = mxGetPr(pCount);
			pD[0] = (double)uLo;
			pD[1] = (uHi == SIZE_MAX) ? mxGetInf() : (double)uHi;
			mxSetField(pA, r, "count", pCount);
		}
	}
	return pA;
}

/* Examples as label plus the KEY=VALUE list that reproduces each, so a
 * MATLAB caller can start from one and change a key */
static mxArray* examplesToMx(const DasSrc* pSrc)
{
	size_t uEx = DasSrc_numExamples(pSrc);
	const char* aF[] = {"label", "keys"};
	mxArray* pA = mxCreateStructMatrix(uEx, 1, 2, aF);
	char sArg[1024];
	for(size_t u = 0; u < uEx; ++u){
		mxSetField(pA, u, "label", mx_str(DasSrc_exampleLblAt(pSrc, u)));
		DasReq* pReq = new_DasReq_src(pSrc, (int)u);
		size_t n = pReq ? DasReq_numKeys(pReq) : 0;
		size_t nRaw = pReq ? DasReq_numRaw(pReq) : 0;
		mxArray* pK = mxCreateCellMatrix(1, n + nRaw);
		for(size_t i = 0; i < n; ++i){
			snprintf(sArg, sizeof(sArg), "%s=%s", DasReq_keyAt(pReq, i), DasReq_valAt(pReq, i));
			mxSetCell(pK, i, mx_str(sArg));
		}
		/* Raw parameters keep the das_fetch "-p" spelling so they round trip
		   through das3.get(PATH, keys{:}) unchanged */
		for(size_t i = 0; i < nRaw; ++i){
			const char* sVal = NULL;
			const char* sName = DasReq_rawAt(pReq, i, &sVal);
			snprintf(sArg, sizeof(sArg), "-p %s=%s", sName, sVal ? sVal : "");
			mxSetCell(pK, n + i, mx_str(sArg));
		}
		if(pReq) del_DasReq(pReq);
		mxSetField(pA, u, "keys", pK);
	}
	das3mex_clearErr();   /* an example that would not build is just absent */
	return pA;
}

static mxArray* srcToMx(const DasSrc* pSrc)
{
	const char* aF[] = {
		"name", "title", "summary", "version", "uri", "url", "servers",
		"authrequired", "authrealm", "formats", "mime", "examples",
		"coords", "data", "options"
	};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "name", mx_str(DasSrc_name(pSrc)));
	mxSetField(pS, 0, "title", mx_str(DasSrc_title(pSrc)));
	mxSetField(pS, 0, "summary", mx_str(DasJdo_str(DasSrc_jdo(pSrc, DASNODE_FRAG_DESC))));
	mxSetField(pS, 0, "version", mx_str(DasSrc_version(pSrc)));
	mxSetField(pS, 0, "uri", mx_str(DasSrc_path(pSrc)));
	mxSetField(pS, 0, "url", mx_str(DasSrc_url(pSrc)));

	size_t uBases = DasSrc_numBaseUrls(pSrc);
	mxArray* pB = mxCreateCellMatrix(1, uBases);
	for(size_t u = 0; u < uBases; ++u) mxSetCell(pB, u, mx_str(DasSrc_baseUrlAt(pSrc, u)));
	mxSetField(pS, 0, "servers", pB);

	mxSetField(pS, 0, "authrequired", mxCreateLogicalScalar(DasSrc_needsAuth(pSrc)));
	mxSetField(pS, 0, "authrealm", mx_str(DasSrc_authRealm(pSrc)));
	mxSetField(pS, 0, "mime", mx_str(DasSrc_mime(pSrc, NULL)));
	mxSetField(pS, 0, "examples", examplesToMx(pSrc));
	mxSetField(pS, 0, "coords", sectionToMx(pSrc, DASSRCSEC_COORD));
	mxSetField(pS, 0, "data", sectionToMx(pSrc, DASSRCSEC_DATA));
	mxSetField(pS, 0, "formats", sectionToMx(pSrc, DASSRCSEC_FORMAT));
	mxSetField(pS, 0, "options", sectionToMx(pSrc, DASSRCSEC_OPTION));
	return pS;
}

mxArray* mxsrc_source(const char* sPath, const char* sAccept)
{
	DasSrc* pSrc = mxsrc_pick(sPath, sAccept);
	mxArray* pS = srcToMx(pSrc);
	del_DasSrc(pSrc);
	return pS;
}

/* ************************************************************************* */
/* Requisitions from MATLAB arguments
 *
 * keys: a cellstr of das_fetch style arguments, already normalized by
 *       +das3/private/reqargs.m: "KEY=VALUE", bare "KEY" (true), bare "N"
 *       or "examples.N" (start from example N), "-p NAME=VALUE" (raw).
 * opts: a struct with optional fields accept (char), timeout (double),
 *       quiet (logical).
 *
 * Returns NULL after das2C, or this function, logged why. */

static DasReq* mkReq(const DasSrc* pSrc, const mxArray* pKeys, bool bQuiet)
{
	size_t uKeys = (pKeys && mxIsCell(pKeys)) ? mxGetNumberOfElements(pKeys) : 0;
	if((pKeys != NULL) && !mxIsCell(pKeys) && !mxIsEmpty(pKeys)){
		daslog_error("keys must be a cell array of KEY=VALUE strings");
		return NULL;
	}

	/* Example selectors come out first, the example is the base the other
	   keys modify.  Same rule as das_fetch. */
	int nExample = DASSRC_BLANK_REQ;
	size_t uSettings = 0, uRaw = 0;
	char sArg[1024];
	for(size_t u = 0; u < uKeys; ++u){
		mx_cellStr(pKeys, u, sArg, sizeof(sArg));
		if(strncmp(sArg, "-p ", 3) == 0){ ++uRaw; continue; }
		const char* sNum = sArg;
		if(strchr(sArg, '=') == NULL){
			const char* pDot = strchr(sArg, '.');
			if(pDot != NULL){
				size_t uLen = (size_t)(pDot - sArg);
				bool bSec = ((uLen == 7) && (strncmp(sArg, "example", 7) == 0)) ||
				            ((uLen == 8) && (strncmp(sArg, "examples", 8) == 0));
				if(bSec){
					if(!isDigits(pDot + 1)){
						daslog_errorf("Examples are numbered, there is no '%s'", sArg);
						return NULL;
					}
					sNum = pDot + 1;
				}
			}
			if(isDigits(sNum)){ nExample = atoi(sNum); continue; }
		}
		++uSettings;
	}

	/* Nothing asked for at all runs the first example, so a bare
	   das3.get(PATH) always shows something */
	if((nExample < 0) && (uSettings == 0) && (uRaw == 0) && (DasSrc_numExamples(pSrc) > 0)){
		nExample = 0;
		if(!bQuiet)
			mexPrintf("das3: no query given, using example 0, \"%s\"\n", DasSrc_exampleLblAt(pSrc, 0));
	}

	DasReq* pReq = new_DasReq_src(pSrc, nExample);
	if(pReq == NULL) return NULL;

	for(size_t u = 0; u < uKeys; ++u){
		mx_cellStr(pKeys, u, sArg, sizeof(sArg));
		if(strncmp(sArg, "-p ", 3) == 0){
			char* pEq = strchr(sArg + 3, '=');
			if(pEq == NULL){
				daslog_errorf("Raw parameter '%s' needs NAME=VALUE", sArg + 3);
				del_DasReq(pReq);
				return NULL;
			}
			*pEq = '\0';
			DasReq_setRaw(pReq, sArg + 3, pEq + 1);
			continue;
		}
		char* pEq = strchr(sArg, '=');
		if(pEq == NULL){
			if(isDigits(sArg)) continue;
			const char* pDot = strchr(sArg, '.');
			if(pDot && isDigits(pDot + 1) && (strncmp(sArg, "example", 7) == 0)) continue;
			DasReq_set(pReq, sArg, "true");   /* bare KEY toggles a boolean on */
			continue;
		}
		*pEq = '\0';
		DasReq_set(pReq, sArg, pEq + 1);
	}
	return pReq;
}

/* The source's name for results: its catalog URI, or where it was read
   from for one loaded as a root file, which has none */
static void srcCalled(const DasSrc* pSrc, char* sBuf, size_t uLen)
{
	const char* s = DasSrc_path(pSrc);
	if((s == NULL) || (s[0] == '\0')) s = DasSrc_url(pSrc);
	snprintf(sBuf, uLen, "%s", s ? s : "");
}

/* das3mex('explain', path, keys, opts)
 *
 * What a query resolves to, in interface terms: the source, the keys as
 * the library read them with a verdict on each, and the media type the
 * answer would have.  Protocol parameters and the URL are not reported.
 * Anything easy to see ends up in end user code, and the catalog exists
 * so that data can move between servers without that code noticing.
 * The URL goes to the debug log for whoever goes looking. */

static const char* verdictName(das_reqverdict v)
{
	switch(v){
	case DASREQVERDICT_OK:  return "ok";
	case DASREQVERDICT_BAD: return "bad";
	default:                return "unchecked";
	}
}

static mxArray* reqToMx(const DasReq* pReq)
{
	const char* aK[] = {"key", "value", "verdict", "why", "derived"};
	size_t uAll = DasReq_numKeys(pReq);
	/* A blank requisition lists every required key with an empty value as
	   a form aid.  After a check those that stayed empty carry a bad verdict
	   and a reason, which is worth showing; the rest are placeholders. */
	size_t uKeys = 0;
	for(size_t u = 0; u < uAll; ++u){
		const char* sVal = DasReq_valAt(pReq, u);
		if((sVal && sVal[0]) || (DasReq_verdictAt(pReq, u) == DASREQVERDICT_BAD)) ++uKeys;
	}
	mxArray* pK = mxCreateStructMatrix(uKeys, 1, 5, aK);
	for(size_t u = 0, k = 0; u < uAll; ++u){
		const char* sVal = DasReq_valAt(pReq, u);
		das_reqverdict v = DasReq_verdictAt(pReq, u);
		if(!((sVal && sVal[0]) || (v == DASREQVERDICT_BAD))) continue;
		mxSetField(pK, k, "key", mx_str(DasReq_keyAt(pReq, u)));
		mxSetField(pK, k, "value", mx_str(sVal));
		mxSetField(pK, k, "verdict", mx_str(verdictName(v)));
		mxSetField(pK, k, "why", mx_str(DasReq_whyAt(pReq, u)));
		mxSetField(pK, k, "derived", mxCreateLogicalScalar(DasReq_isDerivedAt(pReq, u)));
		++k;
	}
	return pK;
}

mxArray* mxsrc_explain(const char* sPath, const mxArray* pKeys, const mxArray* pOpts)
{
	char sAccept[256];
	mx_fieldStr(pOpts, "accept", sAccept, sizeof(sAccept));
	bool bQuiet = mx_fieldBool(pOpts, "quiet", das3mex_quiet());

	DasSrc* pSrc = mxsrc_pick(sPath, sAccept[0] ? sAccept : NULL);
	DasReq* pReq = mkReq(pSrc, pKeys, bQuiet);
	if(pReq == NULL){ del_DasSrc(pSrc); das3mex_raise(ERRID_QUERY, NULL); }

	/* A dry run reports problems instead of raising them, that is what it
	   is for.  "ok" means a request can be made, which is more than every
	   key passing: DasSrc_reqUrl() also refuses a value the server is not
	   listed as taking and a required parameter that no key supplies, and
	   says so in the log, which becomes "why".  It marks every entry as
	   DasSrc_check() does on its way. */
	char sUrl[DAS3MEX_URL_SZ];
	das3mex_clearErr();
	size_t uNeed = DasSrc_reqUrl(pSrc, pReq, 0, sUrl, sizeof(sUrl));
	bool bOk = (uNeed > 0) && (uNeed < sizeof(sUrl));
	char sWhy[2048] = {'\0'};
	if(uNeed >= sizeof(sUrl)) snprintf(sWhy, sizeof(sWhy), "The request is too long to send");
	else if(!bOk) snprintf(sWhy, sizeof(sWhy), "%s", das3mex_lastErr());
	else daslog_debugf("Request URL: %s", sUrl);
	das3mex_clearErr();

	/* Raw parameters are the user's own protocol-level words, echoed as
	   given since they typed them */
	const char* aR[] = {"name", "value"};
	size_t uRaw = DasReq_numRaw(pReq);
	mxArray* pRaw = mxCreateStructMatrix(uRaw, 1, 2, aR);
	for(size_t u = 0; u < uRaw; ++u){
		const char* sVal = NULL;
		const char* sName = DasReq_rawAt(pReq, u, &sVal);
		mxSetField(pRaw, u, "name", mx_str(sName));
		mxSetField(pRaw, u, "value", mx_str(sVal));
	}

	char sSrcUri[DAS3MEX_PATH_SZ];
	srcCalled(pSrc, sSrcUri, sizeof(sSrcUri));

	const char* aF[] = {"source", "label", "mime", "ok", "why", "keys", "raw"};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "source", mx_str(sSrcUri));
	mxSetField(pS, 0, "label", mx_str(DasReq_label(pReq)));
	mxSetField(pS, 0, "mime", mx_str(DasSrc_mime(pSrc, pReq)));
	mxSetField(pS, 0, "ok", mxCreateLogicalScalar(bOk));
	mxSetField(pS, 0, "why", mx_str(sWhy));
	mxSetField(pS, 0, "keys", reqToMx(pReq));
	mxSetField(pS, 0, "raw", pRaw);
	del_DasReq(pReq);
	del_DasSrc(pSrc);
	return pS;
}

/* ************************************************************************* */
/* Asking a source for data, from whichever of its servers answers
 *
 * A source may list several base URLs, mirrors, and to a caller the
 * object is the requisition: it should not learn or care which server
 * answered.  das2C stops at the URL, DasSrc_reqUrl() takes a base index, so
 * the loop over servers and the memory of which ones failed are here.
 *
 * catNewResp() has the shape of the das2C call asked for in
 * ../das2C/co_notes/request_das3mat_cat_fetch.md.  When DasCat grows that
 * call, this section goes and its one caller does not change.
 *
 * The policy is das_fetch's.  A server that answers 400 says the query is
 * wrong, and 401 or 403 that the login is; a mirror would say the same,
 * and asking one means a second password prompt for a second host.  So
 * those end the search and everything else moves on.  The memory is what
 * das_fetch lacks, since it makes one request per run: a base that failed
 * is tried last for a while, so the second request to a source whose first
 * server is down goes straight to the one that worked. */

#define BAD_BASE_MAX   16
#define BAD_BASE_SEC  600   /* a server that was down comes back into use */

typedef struct {
	char   sBase[512];
	time_t tWhen;           /* 0 for a free slot */
} bad_base;

static bad_base g_aBad[BAD_BASE_MAX];

void mxsrc_reset(void){ memset(g_aBad, 0, sizeof(g_aBad)); }

static bad_base* badFind(const char* sBase)
{
	time_t tNow = time(NULL);
	for(size_t u = 0; u < BAD_BASE_MAX; ++u){
		if(g_aBad[u].tWhen == 0) continue;
		if(tNow - g_aBad[u].tWhen > BAD_BASE_SEC){ g_aBad[u].tWhen = 0; continue; }
		if(strcmp(g_aBad[u].sBase, sBase) == 0) return g_aBad + u;
	}
	return NULL;
}

/* Keyed on the base URL as the node spells it.  Two sources on one dead
   das2 server do not share a mark that way, their base URLs differ in the
   dataset; each learns for itself, at the cost of one timeout. */
static void badMark(const char* sBase)
{
	bad_base* p = badFind(sBase);
	if(p == NULL){
		/* A free slot, else the oldest mark gives way */
		p = g_aBad;
		for(size_t u = 0; u < BAD_BASE_MAX; ++u){
			if(g_aBad[u].tWhen == 0){ p = g_aBad + u; break; }
			if(g_aBad[u].tWhen < p->tWhen) p = g_aBad + u;
		}
		snprintf(p->sBase, sizeof(p->sBase), "%s", sBase);
	}
	p->tWhen = time(NULL);
}

static void badClear(const char* sBase)
{
	bad_base* p = badFind(sBase);
	if(p != NULL) p->tWhen = 0;
}

/* Ask a source for what a requisition describes.
 *
 * Returns the response of the server that answered, body ready; or of the
 * last one tried, failed, for the caller to report; or NULL when nothing
 * was sent because no URL could be made, which das2C has logged.
 * *puBase says which base URL the response is from, so a caller that finds
 * the body bad can say so with badMark() and ask again. */
static DasHttpResp* catNewResp(
	DasCat* pCat, const DasSrc* pSrc, DasReq* pReq, float rConSec, size_t* puBase
){
	char sUrl[DAS3MEX_URL_SZ];
	size_t uBases = DasSrc_numBaseUrls(pSrc);

	/* Bases with no mark first, then the marked ones, each in node order.
	   With every base marked that is node order again.  Base 0 is asked
	   for even when there are none, so that a source with nothing to query
	   is reported by the library like any other unusable one. */
	size_t aOrder[DAS3MEX_MAX_KIDS];
	size_t uOrder = 0;
	if(uBases > DAS3MEX_MAX_KIDS) uBases = DAS3MEX_MAX_KIDS;
	for(int nPass = 0; nPass < 2; ++nPass){
		for(size_t u = 0; u < uBases; ++u){
			bool bBad = (badFind(DasSrc_baseUrlAt(pSrc, u)) != NULL);
			if(bBad == (nPass == 1)) aOrder[uOrder++] = u;
		}
	}
	if(uOrder == 0) aOrder[uOrder++] = 0;

	DasHttpResp* pRes = NULL;
	for(size_t i = 0; i < uOrder; ++i){
		size_t uBase = aOrder[i];
		size_t uNeed = DasSrc_reqUrl(pSrc, pReq, uBase, sUrl, sizeof(sUrl));
		if(uNeed >= sizeof(sUrl)){
			daslog_error("The request is too long to send");
			uNeed = 0;
		}
		if(uNeed == 0){
			/* The requisition is at fault, every base would say the same */
			del_DasHttpResp(pRes);
			return NULL;
		}
		daslog_debugf("Request URL: %s", sUrl);

		/* A login from das3.login that no server has taken yet: ask without
		   it first.  Only a server that then says 401 is one whose answer to
		   the second ask says anything about the login, see mx_cred.c.  One
		   extra round trip, once per login. */
		del_DasHttpResp(pRes);
		bool bBare = mxcred_waiting(sUrl);
		pRes = new_DasHttpResp_get(sUrl, DasCat_agent(pCat), bBare ? NULL : DasCat_credMgr(pCat), rConSec);
		if(bBare && (pRes != NULL) && (DasHttpResp_code(pRes) == 401)){
			del_DasHttpResp(pRes);
			pRes = new_DasHttpResp_get(sUrl, DasCat_agent(pCat), DasCat_credMgr(pCat), rConSec);
			if((pRes != NULL) && DasHttpResp_isOk(pRes)) mxcred_accepted(sUrl);
		}
		if(pRes == NULL) return NULL;   /* out of memory, logged */
		*puBase = uBase;

		const char* sBase = DasSrc_baseUrlAt(pSrc, uBase);
		if(DasHttpResp_isOk(pRes)){
			badClear(sBase);
			return pRes;
		}
		int nCode = DasHttpResp_code(pRes);
		if((nCode == 400) || (nCode == 401) || (nCode == 403)) return pRes;

		badMark(sBase);
		if(i + 1 < uOrder){
			const char* sErr = DasHttpResp_error(pRes);
			das3mex_warn("%s.  Trying another server for this source.",
			             sErr ? sErr : "Request failed");
		}
	}
	return pRes;
}

/* ************************************************************************* */
/* das3mex('get', path, keys, opts, outfile)
 *
 * The body goes to disk untouched, whatever it is.  This is das_fetch's
 * 'data' command, for the formats the in-memory path does not read (CDF,
 * CSV, raw packets) and for keeping a stream to read again later.  The URL
 * is not reported back, see mxsrc_explain(). */

mxArray* mxsrc_get(
	const char* sPath, const mxArray* pKeys, const mxArray* pOpts, const char* sOut
){
	DasCat* pCat = das3mex_cat();
	char sAccept[256];
	mx_fieldStr(pOpts, "accept", sAccept, sizeof(sAccept));
	bool bQuiet = mx_fieldBool(pOpts, "quiet", das3mex_quiet());
	float rTimeout = (float)mx_fieldNum(pOpts, "timeout", das3mex_timeout());

	DasSrc* pSrc = mxsrc_pick(sPath, sAccept[0] ? sAccept : NULL);
	DasReq* pReq = mkReq(pSrc, pKeys, bQuiet);
	if(pReq == NULL){ del_DasSrc(pSrc); das3mex_raise(ERRID_QUERY, NULL); }

	char sSrcUri[DAS3MEX_PATH_SZ];
	srcCalled(pSrc, sSrcUri, sizeof(sSrcUri));
	if(!bQuiet) mexPrintf("das3: getting %s\n", sSrcUri);

	/* No file named means the stream is wanted in memory */
	bool bMemory = (sOut == NULL) || (sOut[0] == '\0');
	DasStream* pSd = NULL;

	char sMime[256] = {'\0'};
	char sMsg[2048] = {'\0'};
	int64_t nTotal = 0;
	int nCode = 0;
	const char* sErrId = NULL;

	/* More than one pass only when a server answers 200 and then fails part
	   way through the body.  Only the reader of a body can know that, so it
	   is noticed here, the base is marked, and the next ask goes elsewhere.
	   Each base can fail that way once. */
	size_t uTries = DasSrc_numBaseUrls(pSrc);
	if(uTries == 0) uTries = 1;
	for(size_t uTry = 0; uTry < uTries; ++uTry){
		sErrId = NULL;
		size_t uBase = 0;
		DasHttpResp* pRes = catNewResp(pCat, pSrc, pReq, rTimeout, &uBase);
		if(pRes == NULL){ sErrId = ERRID_QUERY; break; }

		nCode = DasHttpResp_code(pRes);
		if(!DasHttpResp_isOk(pRes)){
			sErrId = ERRID_SERVER;
			if((nCode == 401)||(nCode == 403)) sErrId = ERRID_AUTH;
			else if(nCode == 400) sErrId = ERRID_QUERY;
			const char* sErr = DasHttpResp_error(pRes);
			snprintf(sMsg, sizeof(sMsg), "%s%s", sErr ? sErr : "Request failed", (nCode != 400) ? "" :
			         ".  The server rejected the query; das3.source lists the keys this source takes");
			del_DasHttpResp(pRes);
			break;
		}
		if(DasHttpResp_mime(pRes)) snprintf(sMime, sizeof(sMime), "%s", DasHttpResp_mime(pRes));

		DasXport* pBody = DasHttpResp_takeBody(pRes);
		del_DasHttpResp(pRes);

		if(bMemory){
			/* No second server is tried when the body will not parse: the
			   reader cannot say whether the connection dropped or the stream
			   is bad, and a bad stream is bad on every mirror */
			pSd = mxds_readStream(pBody);
			if(pSd == NULL){
				sErrId = ERRID_IO;
				snprintf(sMsg, sizeof(sMsg), "The answer could not be read as a das stream; "
					"the server calls it '%s'.  %s\n'file', NAME saves an answer as it comes.",
					sMime[0] ? sMime : "nothing at all", das3mex_lastErr());
				das3mex_clearErr();
			}
			break;
		}

		/* Opened after the server answers so that a failed request leaves an
		   existing file alone, and opened again for each try, which
		   truncates what a server that died part way left behind */
		DasXport* pFile = new_DasXport_file(sOut, "w");
		if(pFile == NULL){
			del_DasXport(pBody);
			sErrId = ERRID_IO;
			snprintf(sMsg, sizeof(sMsg), "Couldn't open %s for writing", sOut);
			break;
		}

		/* Each transport keeps its own error, so a failed copy says which
		   end broke.  A full disk often only shows up at the final flush. */
		bool bRetry = false;
		if(DasXport_copyTo(pBody, pFile, NULL, NULL, &nTotal) != DAS_OKAY){
			if(DasXport_error(pFile) != NULL){
				sErrId = ERRID_IO;
				snprintf(sMsg, sizeof(sMsg), "Writing %s, %s", sOut, DasXport_error(pFile));
			}
			else{
				const char* sErr = DasXport_error(pBody);
				sErrId = ERRID_SERVER;
				snprintf(sMsg, sizeof(sMsg), "The server stopped after %" PRId64 " bytes, %s",
				         nTotal, sErr ? sErr : "the connection was lost");
				badMark(DasSrc_baseUrlAt(pSrc, uBase));
				bRetry = (uTry + 1 < uTries);
			}
		}
		if((DasXport_close(pFile) != DAS_OKAY) && (sErrId == NULL)){
			sErrId = ERRID_IO;
			snprintf(sMsg, sizeof(sMsg), "Writing %s, %s", sOut, DasXport_error(pFile));
		}
		del_DasXport(pFile);
		del_DasXport(pBody);
		if(!bRetry) break;
		das3mex_warn("%s.  Trying another server for this source.", sMsg);
	}

	del_DasReq(pReq);
	del_DasSrc(pSrc);
	/* sMsg is ours to give; with none, das2C logged the reason (a bad
	   requisition) and das3mex_raise() carries that */
	if(sErrId != NULL){
		if(sMsg[0] != '\0') das3mex_fail(sErrId, "%s", sMsg);
		das3mex_raise(sErrId, NULL);
	}

	if(bMemory){
		/* The stream as mxds_toMx() lays it out, and where it came from */
		mxArray* pTop = mxds_toMx(pSd);
		mxAddField(pTop, "source");
		mxSetField(pTop, 0, "source", mx_str(sSrcUri));
		mxAddField(pTop, "mime");
		mxSetField(pTop, 0, "mime", mx_str(sMime));
		return pTop;
	}

	const char* aF[] = {"source", "file", "mime", "bytes", "status"};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "source", mx_str(sSrcUri));
	mxSetField(pS, 0, "file", mx_str(sOut));
	mxSetField(pS, 0, "mime", mx_str(sMime));
	mxSetField(pS, 0, "bytes", mxCreateDoubleScalar((double)nTotal));
	mxSetField(pS, 0, "status", mxCreateDoubleScalar((double)nCode));
	return pS;
}
