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
 * 2026-10-31  CF 5.1      First version: the gateway, session and settings
 * 2026-11-29  CF 5.2, CP  Rewritten for das2C v3.0.8: seed, mounts, expire,
 *                         streams read into memory
 * 2026-11-30  CF 5.2, CP  login and logout commands follow das2C's new keys
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* das3mex: the gateway.
 *
 *   das3mex('version')                       -> struct
 *   das3mex('config')                        -> settings struct
 *   das3mex('config', settings)              -> apply the fields given
 *   das3mex('reset')                         -> drop the session
 *   das3mex('seed')                          -> struct: url, uri, builtin
 *   das3mex('seed', url, uri)                -> set it, '' for neither
 *   das3mex('mount', url, uri)               -> mounts
 *   das3mex('unmount', urlOrUri)             -> mounts
 *   das3mex('mounts')                        -> struct array: url, uri
 *   das3mex('node', path)                    -> node struct
 *   das3mex('source', path, accept)          -> source struct
 *   das3mex('explain', path, keys, opts)     -> struct, no network
 *   das3mex('get', path, keys, opts, outfile) -> struct
 *   das3mex('login', path, user, pass, ask)  -> count
 *   das3mex('credentials')                   -> struct array
 *   das3mex('logout', path)                  -> count
 *   das3mex('logout', server, realm)         -> count
 *
 * Why one session: a DasCat remembers every node it loaded, where paths
 * start, and the logins every request should carry.  Those have to outlive
 * a single call, so the session is a static here and the +das3 functions
 * stay stateless.  It is made on first use and changed in place: the seed,
 * the mounts, the agent and the cache settings are the DasCat's own, set
 * through it and read back from it, so there is no second copy here to
 * drift.  Only 'reset' and a new user directory replace it.
 *
 * Why no mexLock: 'clear mex' is the developer's reset button.  Losing the
 * loaded nodes costs one cache read per catalog level, and logins the
 * servers have accepted are in the key file and come back on their own.
 */

#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <math.h>
#include <time.h>

#include "das3mex.h"

/* ************************************************************************* */
/* State */

/* The settings DasCat does not hold */
typedef struct {
	float rTimeout;
	bool  bQuiet;
	bool  bPrompt;                  /* may ask MATLAB for a password */
	bool  bFresh;                   /* check disk copies of nodes every time */
	int   nLogLevel;
} das3mex_knobs;

static das3mex_knobs g_knob;
static bool g_bKnobInit = false;

static DasCat* g_pCat = NULL;
static bool g_bInit = false;

/* When das3.expire('catalog') last ran, 0 for never.  It is a fact about
 * the copies on disk, not about the session, so 'reset' leaves it alone.
 * See cacheAge(). */
static time_t g_tExpire = 0;

/* das2C keeps no copy of its messages, so the hook does: errors for the
 * MATLAB error that follows a failed call, warnings for the end of the
 * call.  See onLog(). */
static char g_sLastErr[2048] = {'\0'};

#define WARN_Q 8
static char g_aWarn[WARN_Q][DASLOG_MSG_SZ];
static size_t g_uWarnHead = 0;     /* next one out */
static size_t g_uWarn = 0;         /* how many are waiting */
static size_t g_uWarnLost = 0;     /* arrived with the queue full */

/* ************************************************************************* */
/* Logging and errors */

static void queueWarn(const char* sMsg)
{
	if(g_uWarn >= WARN_Q){ ++g_uWarnLost; return; }
	char* sSlot = g_aWarn[(g_uWarnHead + g_uWarn) % WARN_Q];
	snprintf(sSlot, DASLOG_MSG_SZ, "%s", sMsg);
	++g_uWarn;
}

/* The das2C log hook.
 *
 * A hook may not leave by any road but return, and mexWarnMsgIdAndTxt can:
 * 'dbstop if warning', or a warning the user has turned into an error,
 * would unwind through das2C with its log lock held.  So warnings wait in
 * a queue and are issued once das2C has returned, see flushWarn().  Errors
 * are kept for the MATLAB error the caller is about to raise; several in
 * one call are joined, a requisition with three bad keys reports all
 * three.  Info and below print at once, which is the point of asking for
 * them: someone watching a slow catalog walk at 'debug' wants each request
 * as it goes out, not all of them after it comes back. */
static void onLog(const DasLogMsg* pMsg, void* pUser)
{
	(void)pUser;
	if(pMsg->level >= DASLOG_ERROR){
		size_t uHave = strlen(g_sLastErr);
		if((uHave > 0) && (uHave + 1 < sizeof(g_sLastErr))) g_sLastErr[uHave++] = '\n';
		snprintf(g_sLastErr + uHave, sizeof(g_sLastErr) - uHave, "%s", pMsg->msg);
		return;
	}
	if(pMsg->level >= DASLOG_WARN){
		queueWarn(pMsg->msg);
		return;
	}
	mexPrintf("das3: %s\n", pMsg->msg);
}

/* Hand the queued warnings to MATLAB.  Each comes off the queue before it
 * is issued since the call may not come back, see onLog(). */
static void flushWarn(void)
{
	char sMsg[DASLOG_MSG_SZ];
	while(g_uWarn > 0){
		snprintf(sMsg, sizeof(sMsg), "%s", g_aWarn[g_uWarnHead]);
		g_uWarnHead = (g_uWarnHead + 1) % WARN_Q;
		--g_uWarn;
		mexWarnMsgIdAndTxt(WARNID_LIB, "%s", sMsg);
	}
	if(g_uWarnLost > 0){
		size_t uLost = g_uWarnLost;
		g_uWarnLost = 0;
		mexWarnMsgIdAndTxt(WARNID_LIB, "%d more warnings from das2C were not kept", (int)uLost);
	}
}

void das3mex_warn(const char* sFmt, ...)
{
	char sMsg[DASLOG_MSG_SZ];
	va_list ap;
	va_start(ap, sFmt);
	vsnprintf(sMsg, sizeof(sMsg), sFmt, ap);
	va_end(ap);
	queueWarn(sMsg);
}

const char* das3mex_lastErr(void){ return g_sLastErr; }
void das3mex_clearErr(void){ g_sLastErr[0] = '\0'; }

/* The way out of every gateway call, by return or by error */
static void endCall(bool bOk)
{
	mxcred_settle(bOk);
	flushWarn();
}

void das3mex_fail(const char* sId, const char* sFmt, ...)
{
	char sMsg[2400];
	va_list ap;
	va_start(ap, sFmt);
	vsnprintf(sMsg, sizeof(sMsg), sFmt, ap);
	va_end(ap);
	g_sLastErr[0] = '\0';
	endCall(false);
	mexErrMsgIdAndTxt(sId, "%s", sMsg);
}

void das3mex_raise(const char* sId, const char* sContext)
{
	bool bContext = (sContext != NULL) && (sContext[0] != '\0');
	/* Copied out first, das3mex_fail() clears the buffer */
	char sErr[sizeof(g_sLastErr)];
	snprintf(sErr, sizeof(sErr), "%s", g_sLastErr);
	if((sErr[0] != '\0') && bContext) das3mex_fail(sId, "%s: %s", sContext, sErr);
	if(sErr[0] != '\0') das3mex_fail(sId, "%s", sErr);
	das3mex_fail(sId, "%s", bContext ? sContext : "das2C call failed");
}

/* ************************************************************************* */
/* mx helpers */

mxArray* mx_str(const char* s)
{
	return mxCreateString(s ? s : "");
}

mxArray* mx_struct(int nFields, const char** aFields)
{
	return mxCreateStructMatrix(1, 1, nFields, aFields);
}

bool mx_toStr(const mxArray* p, char* sBuf, size_t uLen)
{
	sBuf[0] = '\0';
	if(p == NULL) return false;

	/* A MATLAB string scalar arrives as a class object, not a char array.
	   mxArrayToUTF8String copes with char only, so ask MATLAB to convert. */
	mxArray* pChar = NULL;
	const mxArray* pUse = p;
	if(mxIsClass(p, "string")){
		mxArray* pIn[1] = { (mxArray*)p };
		if(mexCallMATLAB(1, &pChar, 1, pIn, "char") != 0) return false;
		pUse = pChar;
	}
	if(!mxIsChar(pUse)){
		if(pChar) mxDestroyArray(pChar);
		return false;
	}
	char* s = mxArrayToUTF8String(pUse);
	if(s != NULL){
		strncpy(sBuf, s, uLen - 1);
		sBuf[uLen - 1] = '\0';
		mxFree(s);
	}
	if(pChar) mxDestroyArray(pChar);
	return (s != NULL);
}

bool mx_cellStr(const mxArray* pCell, size_t i, char* sBuf, size_t uLen)
{
	sBuf[0] = '\0';
	if((pCell == NULL) || !mxIsCell(pCell) || (i >= mxGetNumberOfElements(pCell)))
		return false;
	return mx_toStr(mxGetCell(pCell, i), sBuf, uLen);
}

/* A field that is there and not empty, else NULL */
static const mxArray* fieldOf(const mxArray* pS, const char* sField)
{
	if((pS == NULL) || !mxIsStruct(pS)) return NULL;
	const mxArray* pF = mxGetField(pS, 0, sField);
	return ((pF == NULL) || mxIsEmpty(pF)) ? NULL : pF;
}

bool mx_fieldStr(const mxArray* pS, const char* sField, char* sBuf, size_t uLen)
{
	sBuf[0] = '\0';
	const mxArray* pF = fieldOf(pS, sField);
	return (pF == NULL) ? false : mx_toStr(pF, sBuf, uLen);
}

double mx_fieldNum(const mxArray* pS, const char* sField, double rDef)
{
	const mxArray* pF = fieldOf(pS, sField);
	if((pF == NULL) || !mxIsNumeric(pF)) return rDef;
	return mxGetScalar(pF);
}

bool mx_fieldBool(const mxArray* pS, const char* sField, bool bDef)
{
	const mxArray* pF = fieldOf(pS, sField);
	if(pF == NULL) return bDef;
	if(mxIsLogical(pF)) return mxIsLogicalScalarTrue(pF);
	if(mxIsNumeric(pF)) return mxGetScalar(pF) != 0.0;
	return bDef;
}

/* ************************************************************************* */
/* Names */

bool das3mex_fullName(const char* sIn, char* sOut, size_t uLen)
{
	bool bShort = (strncmp(sIn, "site:", 5) == 0) || (strncmp(sIn, "test:", 5) == 0);
	if(!bShort || DasCat_isNodeUrl(sIn))
		return (size_t)snprintf(sOut, uLen, "%s", sIn) < uLen;

	/* "site:/" alone, with nothing after the separator, is how one asks
	   what the sites are.  das2C is strict here, and rightly: a name does
	   not end with the separator its children are joined by, so the node
	   itself is tag:das2.org,2012:site.  Anything longer is passed on as
	   written and das2C's own message explains a stray separator. */
	const char* sRest = sIn + 5;
	if((sRest[0] == '\0') || (strcmp(sRest, "/") == 0))
		return (size_t)snprintf(sOut, uLen, DASNODE_URI_ROOT "%.4s", sIn) < uLen;

	return (size_t)snprintf(sOut, uLen, DASNODE_URI_ROOT "%s", sIn) < uLen;
}

/* A path argument as das2C wants it: locations as given, names in full,
   and NULL for "", which is where paths start */
static const char* pathArg(const mxArray* p, const char* sCmd, char* sBuf, size_t uLen)
{
	char sIn[DAS3MEX_PATH_SZ];
	if(!mx_toStr(p, sIn, sizeof(sIn)))
		das3mex_fail(ERRID_ARG, "%s needs a catalog path", sCmd);
	if(!das3mex_fullName(sIn, sBuf, uLen))
		das3mex_fail(ERRID_ARG, "Catalog path is too long");
	return (sBuf[0] != '\0') ? sBuf : NULL;
}

/* ************************************************************************* */
/* Session */

static void defaults(void)
{
	memset(&g_knob, 0, sizeof(g_knob));
	g_knob.rTimeout = 10.0f;
	g_knob.bPrompt = true;
	g_knob.nLogLevel = DASLOG_WARN;
	g_bKnobInit = true;
}

static void dropSession(void)
{
	if(g_pCat != NULL){ del_DasCat(g_pCat); g_pCat = NULL; }
	mxcred_reset();
	mxsrc_reset();
}

static void atExit(void)
{
	mxds_begin();
	dropSession();
	daslib_finish();
}

/* The one time library setup.  DASERRDISP_RET is not optional: the default
   disposition calls exit(), which would take MATLAB down with it. */
static void libInit(void)
{
	if(g_bInit) return;
	if(!g_bKnobInit) defaults();
	DasLogHook hook = {onLog, NULL};
	if(daslib_init("das3mat", DASERRDISP_RET, g_knob.nLogLevel, &hook) != DAS_OKAY)
		das3mex_raise(ERRID_INTERN, "das2C would not start");
	mexAtExit(atExit);
	g_bInit = true;
}

/* How long a copy of a node on disk is used without asking its server.
 *
 * The session's DasCat holds the number but does not decide it, since two
 * things here do: the 'fresh' setting, and das3.expire('catalog').  das2C
 * has no "distrust what is on disk now", only an age.  So for the cache
 * age after an expire every copy is checked, and once that long has gone
 * by the ones written before the expire are past the age on their own.
 * Copies written since get checked too in that hour, which costs a round
 * trip with no body for a node on its first use in the session. */
static int cacheAge(void)
{
	if(g_knob.bFresh) return 0;
	if(g_tExpire != 0){
		if(difftime(time(NULL), g_tExpire) <= (double)DASCAT_NODE_TTL_SEC) return 0;
		g_tExpire = 0;
	}
	return DASCAT_NODE_TTL_SEC;
}

/* A catalog session with the key file loaded, the prompt set and the node
 * cache on in its default spot.  Never NULL, a failure is raised. */
static DasCat* newSession(void)
{
	/* Saved logins, from the key file das_fetch uses, so that one login
	   serves the command line and MATLAB.  Where paths start is NOT read
	   from the environment, unlike das_fetch's DASFETCH_SEED: a script
	   that sets a seed says so in a line anyone can read, and hidden per
	   user state would make one path resolve differently on two machines. */
	DasCredMgr* pMgr = new_DasCredMgr();
	if(pMgr == NULL) das3mex_raise(ERRID_INTERN, "credentials manager");
	char sStore[DASCRED_STORE_SZ];
	snprintf(sStore, sizeof(sStore), "%s" DASFS_SEPS "creds", dasfs_userDir());
	if((DasCredMgr_setStore(pMgr, sStore) != DAS_OKAY) || (DasCredMgr_load(pMgr) < 0)){
		/* Usually a key file other users can read, which is refused as ssh
		   refuses such keys.  Not fatal, public data needs no login, but it
		   must be said or saved logins seem to vanish. */
		das3mex_warn("Saved credentials were not loaded.  %s", g_sLastErr);
		g_sLastErr[0] = '\0';
	}
	DasCredMgr_setPrompt(pMgr, mxcred_prompt, NULL);

	char sAgent[128];
	snprintf(sAgent, sizeof(sAgent), "das3mat/" DAS3MAT_VERSION " (das2C %s)", daslib_version());
	DasCat* pCat = new_DasCat(pMgr, sAgent);
	if(pCat == NULL){
		del_DasCredMgr(pMgr);
		das3mex_raise(ERRID_INTERN, "catalog session");
	}

	/* das2C writes no files unless asked.  This binding asks, for the spot
	   the das tools share: the second MATLAB session of the day should not
	   walk the catalog over the network again, nor repeat what das_fetch
	   fetched a minute ago.  A user directory too long for the cache only
	   costs speed. */
	if(DasCat_setCaching(pCat, true) != DAS_OKAY){
		das3mex_warn("Catalog nodes will not be cached on disk.  %s", g_sLastErr);
		g_sLastErr[0] = '\0';
	}
	return pCat;
}

DasCat* das3mex_cat(void)
{
	libInit();
	if(g_pCat == NULL) g_pCat = newSession();

	/* Every command comes through here, which makes it the place the age
	   is kept current.  It moves with the clock, see cacheAge(). */
	DasCat_setCacheAge(g_pCat, cacheAge());
	return g_pCat;
}

/* das3.expire('catalog'): let go of every node loaded and stop trusting
 * the copies on disk, keeping all else.
 *
 * das2C frees nodes only with the session, and the session owns the
 * credentials manager, so a new session is made and what the old one held
 * is carried over by hand.  Asked of das2C as one call, see
 * request_das3mat_cat_expire.md in its co_notes.
 *
 * Not carried: a "rejected" mark on a login that is in the key file.  It
 * is sent once more, refused once more and marked again.
 *
 * Nothing here may raise between making the new session and the swap
 * without freeing it, MATLAB errors do not unwind C. */
static void expireCatalog(void)
{
	DasCat* pOld = das3mex_cat();
	DasCat* pNew = newSession();
	bool bOk = true;

	const char* sUrl = DasCat_seedUrl(pOld);
	const char* sUri = DasCat_seedUri(pOld);
	if((sUrl != NULL) && (sUrl[0] == '\0')) sUrl = NULL;
	if((sUri != NULL) && (sUri[0] == '\0')) sUri = NULL;
	if(DasCat_setSeed(pNew, sUrl, sUri) != DAS_OKAY) bOk = false;

	size_t uMounts = DasCat_numMounts(pOld);
	for(size_t u = 0; (u < uMounts) && bOk; ++u){
		if(!DasCat_mountAt(pOld, u, &sUrl, &sUri) ||
		   (DasCat_mount(pNew, sUrl, sUri) != DAS_OKAY)) bOk = false;
	}

	DasCat_setAgent(pNew, DasCat_agent(pOld));
	if(bOk && (DasCat_cacheDir(pOld) != NULL) &&
	   (DasCat_setCacheDir(pNew, DasCat_cacheDir(pOld)) != DAS_OKAY)) bOk = false;
	if(bOk && (DasCat_caching(pNew) != DasCat_caching(pOld)) &&
	   (DasCat_setCaching(pNew, DasCat_caching(pOld)) != DAS_OKAY)) bOk = false;

	if(!bOk){
		del_DasCat(pNew);
		das3mex_raise(ERRID_INTERN, "The session could not be carried over, it is as it was");
	}

	mxcred_carry(DasCat_credMgr(pOld), DasCat_credMgr(pNew));
	del_DasCat(pOld);
	g_pCat = pNew;
	g_tExpire = time(NULL);
	DasCat_setCacheAge(g_pCat, cacheAge());
}

float das3mex_timeout(void){ return g_knob.rTimeout; }
bool  das3mex_quiet(void){ return g_knob.bQuiet; }
bool  das3mex_mayPrompt(void){ return g_knob.bPrompt; }

/* ************************************************************************* */
/* Settings as a MATLAB struct, in both directions */

/* The names das3.config takes and shows.  daslog_levelToStr() has its own,
   in capitals, for log lines. */
static const char* logLevelName(int nLevel)
{
	if(nLevel >= DASLOG_ERROR) return "error";
	if(nLevel >= DASLOG_WARN) return "warn";
	if(nLevel >= DASLOG_INFO) return "info";
	if(nLevel >= DASLOG_DEBUG) return "debug";
	return "trace";
}

static mxArray* settingsToMx(void)
{
	DasCat* pCat = das3mex_cat();
	const char* aF[] = {
		"cache", "fresh", "agent", "timeout", "quiet", "prompt", "loglevel", "userdir"
	};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "cache", mx_str(DasCat_caching(pCat) ? DasCat_cacheDir(pCat) : "none"));
	mxSetField(pS, 0, "fresh", mxCreateLogicalScalar(g_knob.bFresh));
	mxSetField(pS, 0, "agent", mx_str(DasCat_agent(pCat)));
	mxSetField(pS, 0, "timeout", mxCreateDoubleScalar(g_knob.rTimeout));
	mxSetField(pS, 0, "quiet", mxCreateLogicalScalar(g_knob.bQuiet));
	mxSetField(pS, 0, "prompt", mxCreateLogicalScalar(g_knob.bPrompt));
	mxSetField(pS, 0, "loglevel", mx_str(logLevelName(g_knob.nLogLevel)));
	mxSetField(pS, 0, "userdir", mx_str(dasfs_userDir()));
	return pS;
}

/* Apply the fields a settings struct has; those it lacks, or holds empty,
 * stay as they are.  das3.config sends only what the user named, so a
 * setting is never rewritten with a value read a moment earlier. */
static void settingsFromMx(const mxArray* pS)
{
	if(!mxIsStruct(pS)) das3mex_fail(ERRID_ARG, "config takes a settings struct");

	/* Read and check everything first, so that a bad value leaves the
	   settings as they were instead of half applied */
	char sCache[DAS3MEX_PATH_SZ], sUserDir[DAS3MEX_PATH_SZ], sAgent[128], sLvl[32];
	bool bCache = mx_fieldStr(pS, "cache", sCache, sizeof(sCache));
	bool bUserDir = mx_fieldStr(pS, "userdir", sUserDir, sizeof(sUserDir));
	bool bAgent = mx_fieldStr(pS, "agent", sAgent, sizeof(sAgent));

	double rTimeout = mx_fieldNum(pS, "timeout", g_knob.rTimeout);
	if(!(rTimeout > 0.0) || isinf(rTimeout))
		das3mex_fail(ERRID_ARG, "timeout takes a number of seconds above zero");

	int nLvl = g_knob.nLogLevel;
	if(mx_fieldStr(pS, "loglevel", sLvl, sizeof(sLvl))){
		nLvl = daslog_levelFromStr(sLvl);
		/* Nothing above 'error': the text of a MATLAB error raised here is
		   what das2C logged, so hiding its errors would leave every failure
		   saying nothing */
		if((nLvl < 0) || (nLvl > DASLOG_ERROR))
			das3mex_fail(ERRID_ARG, "loglevel takes one of error, warn, info, debug, "
			             "trace, not '%s'", sLvl);
	}

	/* A new user directory is a new session: the key file and the default
	   cache are under it, and a DasCat reads both names once.  First, so
	   that the other fields land on the session that will be used. */
	if(bUserDir && (strcmp(sUserDir, dasfs_userDir()) != 0)){
		libInit();
		dropSession();
		dasfs_setUserDir(sUserDir);
		g_knob.bFresh = false;   /* goes with the session, as when DasCat held it */
	}
	DasCat* pCat = das3mex_cat();

	if(bCache){
		if(strcmp(sCache, "none") == 0){
			DasCat_setCaching(pCat, false);
		}
		else{
			bool bDef = (strcmp(sCache, "default") == 0);
			if((DasCat_setCacheDir(pCat, bDef ? NULL : sCache) != DAS_OKAY) ||
			   (DasCat_setCaching(pCat, true) != DAS_OKAY))
				das3mex_raise(ERRID_ARG, "cache");
		}
	}
	if(bAgent) DasCat_setAgent(pCat, sAgent);

	g_knob.bFresh = mx_fieldBool(pS, "fresh", g_knob.bFresh);
	DasCat_setCacheAge(pCat, cacheAge());

	g_knob.rTimeout = (float)rTimeout;
	g_knob.bQuiet = mx_fieldBool(pS, "quiet", g_knob.bQuiet);
	g_knob.bPrompt = mx_fieldBool(pS, "prompt", g_knob.bPrompt);
	if(nLvl != g_knob.nLogLevel){
		g_knob.nLogLevel = nLvl;
		daslog_setLevel(nLvl);
	}
}

/* ************************************************************************* */
/* The seed and the mounts.  DasCat holds them, this is only the spelling. */

static mxArray* seedToMx(DasCat* pCat)
{
	const char* aF[] = {"url", "uri", "builtin"};
	mxArray* pS = mx_struct(3, aF);
	mxSetField(pS, 0, "url", mx_str(DasCat_seedUrl(pCat)));
	mxSetField(pS, 0, "uri", mx_str(DasCat_seedUri(pCat)));

	/* Where the root of the das catalog is looked for, mirrors after the
	   first.  It is what a seed with no url is found through. */
	size_t uSeeds = 0;
	const char** psSeeds = DasNode_seedUrls(&uSeeds);
	mxArray* pC = mxCreateCellMatrix(uSeeds, 1);
	for(size_t u = 0; u < uSeeds; ++u) mxSetCell(pC, u, mx_str(psSeeds[u]));
	mxSetField(pS, 0, "builtin", pC);
	return pS;
}

static mxArray* mountsToMx(DasCat* pCat)
{
	size_t uMounts = DasCat_numMounts(pCat);
	const char* aF[] = {"url", "uri"};
	mxArray* pA = mxCreateStructMatrix(uMounts, 1, 2, aF);
	for(size_t u = 0; u < uMounts; ++u){
		const char* sUrl = NULL;
		const char* sUri = NULL;
		DasCat_mountAt(pCat, u, &sUrl, &sUri);
		mxSetField(pA, u, "url", mx_str(sUrl));
		mxSetField(pA, u, "uri", mx_str(sUri));
	}
	return pA;
}

/* Two text arguments, a location and a name, the name spelled in full */
static void urlUriArgs(
	int nIn, const mxArray* pIn[], const char* sCmd, char* sUrl, size_t uUrl,
	char* sUri, size_t uUri
){
	char sName[DAS3MEX_PATH_SZ];
	if((nIn != 3) || !mx_toStr(pIn[1], sUrl, uUrl) || !mx_toStr(pIn[2], sName, sizeof(sName)))
		das3mex_fail(ERRID_ARG, "%s takes a location and a catalog name", sCmd);
	if(!das3mex_fullName(sName, sUri, uUri))
		das3mex_fail(ERRID_ARG, "Catalog name is too long");
}

/* ************************************************************************* */
/* The gateway */

static mxArray* dispatch(const char* sCmd, int nIn, const mxArray* pIn[])
{
	char sPath[DAS3MEX_PATH_SZ];
	char sUrl[DAS3MEX_URL_SZ];

	if(strcmp(sCmd, "version") == 0){
		libInit();
		const char* aF[] = {"das3mat", "das2C"};
		mxArray* pS = mx_struct(2, aF);
		mxSetField(pS, 0, "das3mat", mx_str(DAS3MAT_VERSION));
		mxSetField(pS, 0, "das2C", mx_str(daslib_version()));
		return pS;
	}

	if(strcmp(sCmd, "config") == 0){
		if(nIn > 1) settingsFromMx(pIn[1]);
		return settingsToMx();
	}

	if(strcmp(sCmd, "reset") == 0){
		if(g_bInit){
			dropSession();
			dasfs_setUserDir(NULL);
		}
		defaults();
		if(g_bInit) daslog_setLevel(g_knob.nLogLevel);
		return mxCreateLogicalScalar(true);
	}

	if(strcmp(sCmd, "expire") == 0){
		/* One word saying what, since there will be more to expire than
		   catalog nodes.  None given is refused, not taken as "all": a
		   script written today must not start throwing away whatever is
		   added later. */
		char sWhat[32] = {'\0'};
		if((nIn != 2) || !mx_toStr(pIn[1], sWhat, sizeof(sWhat)) || (strcmp(sWhat, "catalog") != 0))
			das3mex_fail(ERRID_ARG, "expire takes what to expire.  The choices are: 'catalog'");
		expireCatalog();
		return mxCreateLogicalScalar(true);
	}

	if(strcmp(sCmd, "read") == 0){
		libInit();
		if((nIn != 2) || !mx_toStr(pIn[1], sPath, sizeof(sPath)) || (sPath[0] == '\0'))
			das3mex_fail(ERRID_ARG, "read takes a file name");
		return mxds_read(sPath);
	}

	if(strcmp(sCmd, "tt2k2posix") == 0){
		libInit();
		if(nIn != 2) das3mex_fail(ERRID_ARG, "tt2k2posix takes TT2000 times");
		return mxds_tt2kToPosix(pIn[1]);
	}

	if(strcmp(sCmd, "str2tt2k") == 0){
		libInit();
		if(nIn != 2) das3mex_fail(ERRID_ARG, "str2tt2k takes a cell array of time text");
		return mxds_strToTt2k(pIn[1]);
	}

	if(strcmp(sCmd, "posix2tt2k") == 0){
		libInit();
		if(nIn != 3) das3mex_fail(ERRID_ARG, "posix2tt2k takes whole seconds and fractions");
		return mxds_posixToTt2k(pIn[1], pIn[2]);
	}

	if(strcmp(sCmd, "seed") == 0){
		DasCat* pCat = das3mex_cat();
		if(nIn > 1){
			urlUriArgs(nIn, pIn, "seed", sUrl, sizeof(sUrl), sPath, sizeof(sPath));
			/* Nothing is fetched here, so only a malformed argument fails */
			if(DasCat_setSeed(pCat, sUrl[0] ? sUrl : NULL, sPath[0] ? sPath : NULL) != DAS_OKAY)
				das3mex_raise(ERRID_ARG, NULL);
		}
		return seedToMx(pCat);
	}

	if(strcmp(sCmd, "mount") == 0){
		DasCat* pCat = das3mex_cat();
		urlUriArgs(nIn, pIn, "mount", sUrl, sizeof(sUrl), sPath, sizeof(sPath));
		if(DasCat_mount(pCat, sUrl, sPath) != DAS_OKAY) das3mex_raise(ERRID_ARG, NULL);
		return mountsToMx(pCat);
	}

	if(strcmp(sCmd, "unmount") == 0){
		DasCat* pCat = das3mex_cat();
		if((nIn != 2) || !mx_toStr(pIn[1], sUrl, sizeof(sUrl)) || (sUrl[0] == '\0'))
			das3mex_fail(ERRID_ARG, "unmount takes the name or the location of a mount");
		if(!das3mex_fullName(sUrl, sPath, sizeof(sPath)))
			das3mex_fail(ERRID_ARG, "Catalog name is too long");
		if(DasCat_unmount(pCat, sPath) != DAS_OKAY) das3mex_raise(ERRID_ARG, NULL);
		return mountsToMx(pCat);
	}

	if(strcmp(sCmd, "mounts") == 0) return mountsToMx(das3mex_cat());

	if(strcmp(sCmd, "credentials") == 0) return mxcred_credentials();

	if(strcmp(sCmd, "logout") == 0){
		if(nIn == 2)
			return mxcred_logout(pathArg(pIn[1], sCmd, sPath, sizeof(sPath)), NULL);
		char sRealm[DASCRED_REALM_SZ];
		if((nIn != 3) || !mx_toStr(pIn[1], sUrl, sizeof(sUrl)) ||
		   !mx_toStr(pIn[2], sRealm, sizeof(sRealm)))
			das3mex_fail(ERRID_ARG, "logout takes a catalog path, or a server and realm");
		return mxcred_logout(sUrl, sRealm);
	}

	/* Everything below takes a catalog path second */
	if(nIn < 2) das3mex_fail(ERRID_ARG, "%s needs a catalog path", sCmd);
	const char* sWhere = pathArg(pIn[1], sCmd, sPath, sizeof(sPath));

	if(strcmp(sCmd, "node") == 0) return mxsrc_node(sWhere);

	if(strcmp(sCmd, "source") == 0){
		char sAccept[256] = {'\0'};
		if(nIn > 2) mx_toStr(pIn[2], sAccept, sizeof(sAccept));
		return mxsrc_source(sWhere, sAccept[0] ? sAccept : NULL);
	}

	if(strcmp(sCmd, "explain") == 0)
		return mxsrc_explain(sWhere, (nIn > 2) ? pIn[2] : NULL, (nIn > 3) ? pIn[3] : NULL);

	if(strcmp(sCmd, "get") == 0){
		char sOut[DAS3MEX_PATH_SZ];
		/* An empty file name asks for the stream in memory */
		if((nIn < 5) || !mx_toStr(pIn[4], sOut, sizeof(sOut)))
			das3mex_fail(ERRID_ARG, "get takes path, keys, opts, outfile");
		return mxsrc_get(sWhere, pIn[2], pIn[3], sOut);
	}

	if(strcmp(sCmd, "login") == 0){
		/* The password stays in its mxArray until mxcred_login() has got
		   past everything that can raise, so that no error leaves a copy
		   of it behind in C memory */
		char sUser[DASCRED_USER_SZ];
		if((nIn != 5) || !mx_toStr(pIn[2], sUser, sizeof(sUser)) || !mxIsLogicalScalar(pIn[4]))
			das3mex_fail(ERRID_ARG, "login takes path, user, password, ask");
		return mxcred_login(sWhere, sUser, pIn[3], mxIsLogicalScalarTrue(pIn[4]));
	}

	das3mex_fail(ERRID_ARG, "unknown das3mex command '%s'", sCmd);
	return NULL;
}

void mexFunction(int nOut, mxArray* pOut[], int nIn, const mxArray* pIn[])
{
	if(!g_bKnobInit) defaults();
	g_sLastErr[0] = '\0';
	mxcred_begin();
	mxds_begin();

	char sCmd[32];
	if((nIn < 1) || !mx_toStr(pIn[0], sCmd, sizeof(sCmd)))
		das3mex_fail(ERRID_ARG, "das3mex needs a command string, see the +das3 functions");
	if(nOut > 1)
		das3mex_fail(ERRID_ARG, "das3mex returns at most one value");

	pOut[0] = dispatch(sCmd, nIn, pIn);

	/* Errors das2C logged on the way to a result that was reached anyway
	   (a mirror that failed before one answered) were reported where they
	   happened, or did not matter */
	g_sLastErr[0] = '\0';
	endCall(true);
}
