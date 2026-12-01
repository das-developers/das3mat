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
 * 2026-11-29  CF 5.2, CP  First version: logins saved once a server takes them
 * 2026-11-30  CF 5.2, CP  Per server and realm; das3.login proves the login
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* Credentials: the prompt, das3.login, das3.credentials and das3.logout.
 *
 * The session's DasCredMgr holds the logins and hands them to servers that
 * ask.  It files each one under a server (scheme, host and port) and the
 * realm that server names in its 401, so one login serves every data
 * source a server keeps behind one realm.  Three things are added here.
 *
 * Users name a data source by its catalog path, never a server, so
 * das3.login and das3.logout take a path, the servers are looked up in the
 * source node, and what a person is shown is the path and the realm.
 *
 * The key file is written when a server takes a login, not when the login
 * is typed.  das2C knows which those are: a login is sent only in answer to
 * a 401, and one a server then answers with data loses its
 * DASCRED_UNTRIED flag.  Every gateway call ends by saving the logins that
 * lost it during the call and dropping the ones a server refused, see
 * mxcred_settle().
 *
 * And das3.login does not wait for a data request to find out.  It sends
 * the source's first example, which draws the 401 that names the realm,
 * and sends it again with the login.  Only the headers of the answer are
 * read.  A source may not ask: Juno asks only for its most recent six
 * months, the data not yet released, and an example of older data gets
 * through with no login at all.  That proves nothing about a password, so
 * a login given for such a source is held here, outside the manager, and
 * handed over the first time a request to that source is answered with a
 * 401.
 */

#include <string.h>
#include <stdio.h>

#include <das3/str.h>

#include "das3mex.h"

/* ************************************************************************* */
/* Small helpers */

/* Not memset: a compiler may drop a store to memory that is never read */
static void wipe(void* p, size_t uLen)
{
	volatile unsigned char* pB = (volatile unsigned char*)p;
	while(uLen--) *pB++ = 0;
}

/* dascred_origin() writes the scheme in lower case, which saves a case
   blind compare that Windows spells differently */
static bool isHttps(const char* sUrl)
{
	char sServer[DASCRED_SRV_SZ];
	return dascred_origin(sUrl, sServer, sizeof(sServer)) && (strncmp(sServer, "https://", 8) == 0);
}

/* Do two URLs name the same data source on the same server?  The same
 * path, and for a das2 server, which names the source in the query, the
 * same dataset.  A request URL is its source's base URL with parameters
 * added, so this tells whether a request is to a given source. */
static bool sameSource(const char* sA, const char* sB)
{
	char sOrigA[DASCRED_SRV_SZ], sOrigB[DASCRED_SRV_SZ];
	if(!dascred_origin(sA, sOrigA, sizeof(sOrigA)) ||
	   !dascred_origin(sB, sOrigB, sizeof(sOrigB)) || (strcmp(sOrigA, sOrigB) != 0))
		return false;

	DasUrlParts partsA, partsB;
	DasUrlParts_fromStr(&partsA, sA);
	DasUrlParts_fromStr(&partsB, sB);
	size_t uA = 0, uB = 0;
	const char* pA = DasUrlParts_get(&partsA, sA, DASURLPART_PATH, &uA);
	const char* pB = DasUrlParts_get(&partsB, sB, DASURLPART_PATH, &uB);
	if((uA != uB) || ((uA > 0) && (strncmp(pA, pB, uA) != 0))) return false;

	pA = DasUrlParts_get(&partsA, sA, DASURLPART_DATASET, &uA);
	pB = DasUrlParts_get(&partsB, sB, DASURLPART_DATASET, &uB);
	return (uA == uB) && ((uA == 0) || (strncmp(pA, pB, uA) == 0));
}

/* The key file's name, without the "file:" that says what kind of store */
static const char* storeFile(const DasCredMgr* pMgr)
{
	const char* sStore = DasCredMgr_store(pMgr);
	return (strncmp(sStore, "file:", 5) == 0) ? sStore + 5 : sStore;
}

/* A record by ID, since positions shift.  The buffers in pOut are the
   caller's, see init_DasCred(). */
static bool credById(const DasCredMgr* pMgr, int16_t nCred, DasCred* pOut)
{
	int n = DasCredMgr_numCreds(pMgr);
	for(int i = 0; i < n; ++i){
		if(DasCredMgr_credAt(pMgr, i, pOut) == DASCRED_NONE) break;
		if(pOut->id == nCred) return true;
	}
	return false;
}

static bool credUsable(const DasCred* pCred)
{
	return (pCred->scheme != DASAUTH_NONE) && !(pCred->flags & (DASCRED_REJECTED | DASCRED_EXPIRED));
}

/* ************************************************************************* */
/* What the session keeps between calls */

/* Which record a prompt answer went into */
typedef struct {
	char sServer[DASCRED_SRV_SZ];
	char sRealm[DASCRED_REALM_SZ];
} cred_key;

/* Answered at a prompt during this gateway call.  The manager makes the
   record after the prompt returns, so only the key is known here. */
#define ASK_MAX 4
static cred_key g_aAsked[ASK_MAX];
static size_t g_uAsked = 0;

/* In the manager, not yet in the key file, by the manager's ID */
#define PEND_MAX 32
static int16_t g_aPend[PEND_MAX];
static size_t g_uPend = 0;

/* Given to das3.login for a source that did not ask for one, or could not
   be reached.  sBase is one of the source's base URLs. */
typedef struct {
	char sBase[DAS3MEX_URL_SZ];
	char sUser[DASCRED_USER_SZ];
	char sPass[DASCRED_PASS_SZ];
} held_login;

#define HELD_MAX 16
static held_login g_aHeld[HELD_MAX];
static size_t g_uHeld = 0;

/* The catalog name of the source the current call is asking, for the
   prompt, "" when the call is not a request to a source */
static char g_sAsking[DAS3MEX_PATH_SZ] = {'\0'};

/* A server answered 401 during this call and the call failed on it */
static bool g_bRefusal = false;

void mxcred_begin(void){ g_uAsked = 0; g_sAsking[0] = '\0'; g_bRefusal = false; }

void mxcred_refusal(void){ g_bRefusal = true; }

void mxcred_asking(const char* sWhat)
{
	snprintf(g_sAsking, sizeof(g_sAsking), "%s", sWhat ? sWhat : "");
}

static void heldDrop(size_t u)
{
	wipe(g_aHeld + u, sizeof(held_login));
	memmove(g_aHeld + u, g_aHeld + u + 1, (g_uHeld - u - 1)*sizeof(held_login));
	--g_uHeld;
	wipe(g_aHeld + g_uHeld, sizeof(held_login));
}

void mxcred_reset(void)
{
	g_uAsked = 0;
	g_uPend = 0;
	wipe(g_aHeld, sizeof(g_aHeld));
	g_uHeld = 0;
	g_sAsking[0] = '\0';
}

/* Hold a login for a source's server, replacing one held for it already.
   False if it does not fit. */
static bool heldPut(const char* sBase, const char* sUser, const char* sPass)
{
	if(strlen(sBase) >= sizeof(g_aHeld[0].sBase)) return false;
	for(size_t u = 0; u < g_uHeld; ++u)
		if(sameSource(g_aHeld[u].sBase, sBase)){ heldDrop(u); break; }

	/* Full means a script logging in to dozens of quiet sources.  The oldest
	   gives way, which costs it only being asked for later. */
	if(g_uHeld == HELD_MAX) heldDrop(0);
	held_login* p = g_aHeld + g_uHeld++;
	snprintf(p->sBase, sizeof(p->sBase), "%s", sBase);
	snprintf(p->sUser, sizeof(p->sUser), "%s", sUser);
	snprintf(p->sPass, sizeof(p->sPass), "%s", sPass);
	return true;
}

static void pendAdd(int16_t nCred)
{
	for(size_t u = 0; u < g_uPend; ++u) if(g_aPend[u] == nCred) return;
	/* Full means dozens of prompts answered and none settled.  The oldest
	   is forgotten, which costs it only being asked for again next session. */
	if(g_uPend == PEND_MAX){
		memmove(g_aPend, g_aPend + 1, (PEND_MAX - 1)*sizeof(int16_t));
		--g_uPend;
	}
	g_aPend[g_uPend++] = nCred;
}

static bool pendRemove(int16_t nCred)
{
	for(size_t u = 0; u < g_uPend; ++u){
		if(g_aPend[u] != nCred) continue;
		memmove(g_aPend + u, g_aPend + u + 1, (g_uPend - u - 1)*sizeof(int16_t));
		--g_uPend;
		return true;
	}
	return false;
}

/* ************************************************************************* */
/* Saving */

/* Write the manager's list to the key file.  False after das2C logged why
 * not.
 *
 * DasCredMgr_save() does not make the directory the key file is in, and on
 * a machine where no das program has saved anything there is no ~/.das
 * yet, so it is made here.  Only at this point: a session that never
 * saves a login should leave no trace in the home directory. */
static bool writeStore(DasCredMgr* pMgr)
{
	if(dasfs_mkdirsTo(storeFile(pMgr)) != DAS_OKAY) return false;
	return (DasCredMgr_save(pMgr) >= 0);
}

/* Save, and say so.  What is named is the realm: that is what the login
   is for, and it is the name a person was asked under. */
static bool saveLogins(DasCredMgr* pMgr, const char* sRealm, const char* sServer)
{
	const char* sFor = ((sRealm != NULL) && (sRealm[0] != '\0')) ? sRealm : sServer;
	if(!writeStore(pMgr)){
		das3mex_warn("The credentials for \"%s\" work but were not saved.  %s", sFor, das3mex_lastErr());
		das3mex_clearErr();
		return false;
	}
	/* Said even when quiet is set: a password went to disk */
	mexPrintf("das3: credentials for \"%s\" saved in %s\n", sFor, storeFile(pMgr));
	return true;
}

/* Move the waiting logins into another manager, which becomes the one the
 * IDs in the waiting list refer to.  For das3.expire('catalog'): a new
 * catalog session means a new manager, and that one has only what is in
 * the key file.
 *
 * One a server has refused is not carried, it would never be sent again
 * anyway.  One that will not copy is dropped with a warning, and costs
 * being asked again.  Logins held for das3.login are not in a manager and
 * stay where they are. */
void mxcred_carry(const DasCredMgr* pFrom, DasCredMgr* pTo)
{
	static char sSecret[DASCRED_SECRET_SZ];   /* too big for MATLAB's stack */
	size_t uKept = 0;
	size_t uLost = 0;
	for(size_t u = 0; u < g_uPend; ++u){
		char sServer[DASCRED_SRV_SZ], sRealm[DASCRED_REALM_SZ];
		DasCred cred;
		init_DasCred(&cred, sServer, sizeof(sServer), sRealm, sizeof(sRealm));
		if(!credById(pFrom, g_aPend[u], &cred) || !credUsable(&cred)) continue;

		int nLen = DasCredMgr_secret(pFrom, cred.id, sSecret, sizeof(sSecret));
		int16_t nNew = -1;
		if((nLen > 0) && ((size_t)nLen < sizeof(sSecret)))
			nNew = DasCredMgr_addCred(pTo, sServer, sRealm);
		if((nNew > 0) &&
		   (DasCredMgr_setSecret(pTo, nNew, cred.scheme, sSecret, &cred.expires) == DAS_OKAY))
			g_aPend[uKept++] = nNew;
		else
			++uLost;
		wipe(sSecret, sizeof(sSecret));
	}
	g_uPend = uKept;
	if(uLost > 0){
		das3mex_warn("Credentials not yet saved, for %d server%s, did not carry over "
		             "and will be asked for again.  %s", (int)uLost, (uLost == 1) ? "" : "s",
		             das3mex_lastErr());
		das3mex_clearErr();
	}
}

/* The end of every gateway call.  Logins a server took during it are saved
 * and those one refused are let go.
 *
 * bOk is not consulted.  Whether the call worked says little about a login:
 * a body that failed half way came from a server that had taken it, and
 * das2C's flags say exactly which were taken. */
void mxcred_settle(bool bOk)
{
	(void)bOk;
	if((g_uAsked == 0) && (g_uPend == 0) && !g_bRefusal) return;
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	bool bRefusal = g_bRefusal;
	g_bRefusal = false;

	/* Prompt answers of this call become records to watch */
	for(size_t u = 0; u < g_uAsked; ++u){
		DasCred cred;
		init_DasCred(&cred, NULL, 0, NULL, 0);
		int nRet = DasCredMgr_findCred(pMgr, g_aAsked[u].sServer, g_aAsked[u].sRealm, false, &cred);
		if(((nRet == DAS_OKAY) || (nRet == DASCRED_SHORT)) && (cred.id > 0)) pendAdd(cred.id);
	}
	g_uAsked = 0;

	int16_t aBad[PEND_MAX];
	size_t uBad = 0, uKept = 0;
	bool bSave = false;
	char sServer[DASCRED_SRV_SZ] = {'\0'}, sRealm[DASCRED_REALM_SZ] = {'\0'};
	for(size_t u = 0; u < g_uPend; ++u){
		char sSrv[DASCRED_SRV_SZ], sRlm[DASCRED_REALM_SZ];
		DasCred cred;
		init_DasCred(&cred, sSrv, sizeof(sSrv), sRlm, sizeof(sRlm));
		if(!credById(pMgr, g_aPend[u], &cred)) continue;           /* logged out since */

		if(credUsable(&cred) && !(cred.flags & DASCRED_UNTRIED)){   /* taken */
			if(!bSave){
				snprintf(sServer, sizeof(sServer), "%s", sSrv);
				snprintf(sRealm, sizeof(sRealm), "%s", sRlm);
			}
			bSave = true;
		}
		else if(cred.flags & DASCRED_REJECTED) aBad[uBad++] = cred.id;
		else g_aPend[uKept++] = cred.id;       /* not sent yet, or the call died first */
	}
	g_uPend = uKept;

	/* A failed save leaves them in the manager, good for the session, and
	   said so.  They are not watched further, nothing more will be learned. */
	if(bSave) saveLogins(pMgr, sRealm, sServer);

	/* A saved login was refused: the password changed.  The mark goes to
	   the key file now, so that the next session, or tonight's cron job,
	   does not send the dead password again; servers count those.  das2C
	   leaves a typed and refused one out of what it writes.  Only where
	   there is a key file: without one no saved login can have been sent. */
	else if(bRefusal && dasfs_isFile(storeFile(pMgr)) && (DasCredMgr_save(pMgr) < 0))
		das3mex_clearErr();

	/* A login that was typed and refused.  The key file may hold an older
	   one for the same server and realm that the typing replaced in memory;
	   reading the file again puts it back, as it was, rejected or not.
	   Where the file holds nothing the refused one is dropped, so that
	   das3.credentials does not list a password that never worked. */
	if(uBad > 0){
		if(DasCredMgr_load(pMgr) < 0) das3mex_clearErr();
		for(size_t u = 0; u < uBad; ++u){
			DasCred cred;
			init_DasCred(&cred, NULL, 0, NULL, 0);
			if(credById(pMgr, aBad[u], &cred) && (cred.flags & DASCRED_UNTRIED) &&
			   (cred.flags & DASCRED_REJECTED))
				DasCredMgr_rmCred(pMgr, aBad[u]);
		}
	}
}

/* ************************************************************************* */
/* Asking a person
 *
 * das2C's built in prompt reads the terminal, which MATLAB does not have in
 * desktop mode and shares awkwardly in -nodisplay mode.  So the prompt is
 * handed to the MATLAB function credprompt (in +das3/private) which can
 * use inputdlg or input as appropriate.
 *
 * sWhat is what is asking, a catalog name where one is known.  sUser, if
 * not empty, is the user name already settled, and only the password is
 * asked for.  False when the person gave nothing. */
static bool askPerson(
	const char* sWhat, const char* sRealm, const char* sMessage,
	char* sUser, size_t uUserSz, char* sPass, size_t uPassSz
){
	mxArray* pIn[4];
	pIn[0] = mx_str(sWhat);
	pIn[1] = mx_str(sRealm);
	pIn[2] = mx_str(sUser);
	pIn[3] = mx_str(sMessage);
	mxArray* pOut[2] = {NULL, NULL};

	/* mexCallMATLABWithTrap so a Ctrl-C or an error in the prompt becomes
	   "no login" instead of unwinding through das2C's HTTP code with a half
	   open socket */
	mxArray* pErr = mexCallMATLABWithTrap(2, pOut, 4, pIn, "credprompt");
	for(int i = 0; i < 4; ++i) mxDestroyArray(pIn[i]);
	if(pErr != NULL){
		mxDestroyArray(pErr);
		return false;
	}
	bool bOk = mx_toStr(pOut[0], sUser, uUserSz) && mx_toStr(pOut[1], sPass, uPassSz);
	if(pOut[0]) mxDestroyArray(pOut[0]);
	if(pOut[1]) mxDestroyArray(pOut[1]);
	return bOk && (sUser[0] != '\0');
}

/* The session's prompt, called by das2C when a server answers 401 and the
 * manager has no login it can send for that server and realm.
 *
 * A login held from das3.login for the source being asked is the answer,
 * with no one troubled, whether or not prompting is allowed: it was given
 * for exactly this. */
bool mxcred_prompt(
	void* pUser, const char* sServer, const char* sRealm, const char* sUrl,
	const char* sMessage, char* sUser, size_t uUserSz, char* sPass, size_t uPassSz
){
	(void)pUser;
	bool bHave = false;

	for(size_t u = 0; (sUrl != NULL) && (u < g_uHeld); ++u){
		if(!sameSource(g_aHeld[u].sBase, sUrl)) continue;
		snprintf(sUser, uUserSz, "%s", g_aHeld[u].sUser);
		snprintf(sPass, uPassSz, "%s", g_aHeld[u].sPass);
		heldDrop(u);     /* one try: if it is refused the person is asked */
		bHave = true;
		break;
	}

	if(!bHave){
		if(!das3mex_mayPrompt()) return false;
		sUser[0] = '\0';
		const char* sWhat = (g_sAsking[0] != '\0') ? g_sAsking : sServer;
		if(!askPerson(sWhat, sRealm, sMessage, sUser, uUserSz, sPass, uPassSz)) return false;
	}

	if(g_uAsked < ASK_MAX){
		cred_key* pKey = g_aAsked + g_uAsked++;
		memset(pKey, 0, sizeof(cred_key));
		snprintf(pKey->sServer, sizeof(pKey->sServer), "%s", sServer ? sServer : "");
		snprintf(pKey->sRealm, sizeof(pKey->sRealm), "%s", sRealm ? sRealm : "");
	}
	return true;
}

/* ************************************************************************* */
/* das3mex('login', path, user, pass, ask)
 *
 * The login is proven before it touches the session: each try is made with
 * a manager of its own that lives for one request, so a refusal leaves
 * nothing behind, not in the session and not in the key file. */

#define LOGIN_TRIES 3   /* servers and their fail2ban count wrong passwords */

typedef struct {
	const char* sWhat;                /* the source's catalog name */
	char sUser[DASCRED_USER_SZ];
	char sPass[DASCRED_PASS_SZ];
	bool bUserGiven;                  /* the caller named the user, ask only the password */
	bool bHave;                       /* sUser and sPass are worth sending */
	bool bMayAsk;
	int  nAsked;                      /* 401s to this request */
	int  nTyped;                      /* prompts answered, all requests */
	bool bGaveUp;                     /* asked and no answer */
	char sRealm[DASCRED_REALM_SZ];
} login_ctx;

static bool loginPrompt(
	void* pUser, const char* sServer, const char* sRealm, const char* sUrl,
	const char* sMessage, char* sUser, size_t uUserSz, char* sPass, size_t uPassSz
){
	(void)sServer; (void)sUrl;
	login_ctx* pCtx = (login_ctx*)pUser;
	pCtx->nAsked += 1;
	snprintf(pCtx->sRealm, sizeof(pCtx->sRealm), "%s", sRealm ? sRealm : "");

	/* A second 401 to one request is the server refusing what was sent */
	if(pCtx->nAsked > 1){
		wipe(pCtx->sPass, sizeof(pCtx->sPass));
		pCtx->bHave = false;
	}
	if(!pCtx->bHave){
		if(!pCtx->bMayAsk || (pCtx->nTyped >= LOGIN_TRIES)) return false;
		if(!pCtx->bUserGiven) pCtx->sUser[0] = '\0';   /* it may be the name that was wrong */
		if(!askPerson(pCtx->sWhat, pCtx->sRealm, (pCtx->nAsked > 1) ? sMessage : NULL,
		              pCtx->sUser, sizeof(pCtx->sUser), pCtx->sPass, sizeof(pCtx->sPass))){
			pCtx->bGaveUp = true;
			return false;
		}
		pCtx->nTyped += 1;
		pCtx->bHave = true;
	}
	snprintf(sUser, uUserSz, "%s", pCtx->sUser);
	snprintf(sPass, uPassSz, "%s", pCtx->sPass);
	return true;
}

mxArray* mxcred_login(const char* sPath, const char* sUser, const mxArray* pPass, bool bAsk)
{
	/* RFC 7617: the colon is what divides the user name from the password */
	if(!bAsk && (sUser[0] == '\0')) das3mex_fail(ERRID_ARG, "A user name is needed with a password");
	if(strchr(sUser, ':') != NULL) das3mex_fail(ERRID_ARG, "A user name cannot contain a colon");

	DasCat* pCat = das3mex_cat();
	DasCredMgr* pMgr = DasCat_credMgr(pCat);
	DasSrc* pSrc = mxsrc_pick(sPath, NULL);

	/* From here to the wipe of ctx nothing may leave by an error: it holds
	   the password, and pSrc and pReq are owed a free */
	static login_ctx ctx;             /* off MATLAB's stack, which is small */
	static char sUrl[DAS3MEX_URL_SZ];
	char sWhat[DAS3MEX_PATH_SZ];
	char sRealm[DASCRED_REALM_SZ] = {'\0'};
	char sWhy[1024] = {'\0'};         /* the first server that could not be asked */
	char sNo[1024] = {'\0'};          /* a server's refusal */
	size_t uBases = DasSrc_numBaseUrls(pSrc);
	size_t uHttps = 0, uProven = 0, uQuiet = 0, uHeld = 0;
	bool bRefused = false, bForbidden = false, bFail = false, bNoExample = false;

	mxsrc_called(pSrc, sWhat, sizeof(sWhat));
	memset(&ctx, 0, sizeof(ctx));
	ctx.sWhat = sWhat;
	ctx.bMayAsk = bAsk;
	ctx.bUserGiven = (sUser[0] != '\0');
	snprintf(ctx.sUser, sizeof(ctx.sUser), "%s", sUser);
	bool bBadPass = false;
	if(!bAsk){
		bBadPass = !mx_toStr(pPass, ctx.sPass, sizeof(ctx.sPass));
		ctx.bHave = true;
	}
	if(bBadPass) uBases = 0;          /* nothing is sent, reported below */

	/* The first example is the request every source is sure to answer */
	DasReq* pReq = new_DasReq_src(pSrc, (DasSrc_numExamples(pSrc) > 0) ? 0 : DASSRC_BLANK_REQ);
	if(pReq == NULL) bNoExample = true;
	for(size_t u = 0; u < uBases; ++u) if(isHttps(DasSrc_baseUrlAt(pSrc, u))) ++uHttps;

	for(size_t u = 0; !bNoExample && (u < uBases); ++u){
		const char* sBase = DasSrc_baseUrlAt(pSrc, u);
		if(!isHttps(sBase)) continue;

		size_t uNeed = DasSrc_reqUrl(pSrc, pReq, u, sUrl, sizeof(sUrl));
		if((uNeed == 0) || (uNeed >= sizeof(sUrl))){ bNoExample = true; break; }

		DasCredMgr* pTry = new_DasCredMgr();
		if(pTry == NULL){ bFail = true; break; }
		DasCredMgr_setPrompt(pTry, loginPrompt, &ctx);
		ctx.nAsked = 0;

		/* Returns with the headers read.  The body is not wanted, freeing
		   the response closes the connection on it. */
		DasHttpResp* pRes = new_DasHttpResp_get(sUrl, DasCat_agent(pCat), pTry, das3mex_timeout());
		bool bOk = (pRes != NULL) && DasHttpResp_isOk(pRes);
		int nCode = (pRes != NULL) ? DasHttpResp_code(pRes) : 0;
		const char* sErr = (pRes != NULL) ? DasHttpResp_error(pRes) : NULL;

		if(bOk && (ctx.nAsked == 0)){
			/* Not asked.  A login given outright waits for the day it is. */
			++uQuiet;
			if(!bAsk && heldPut(sBase, ctx.sUser, ctx.sPass)) ++uHeld;
		}
		else if(bOk){
			int16_t nCred = DasCredMgr_addCred(pMgr, sUrl, ctx.sRealm);
			if((nCred < 1) || (DasCredMgr_setUserPass(pMgr, nCred, ctx.sUser, ctx.sPass) != DAS_OKAY))
				bFail = true;
			else{
				if(uProven == 0) snprintf(sRealm, sizeof(sRealm), "%s", ctx.sRealm);
				++uProven;
			}
			/* A mirror gets the login that worked, and no questions */
			ctx.bMayAsk = false;
		}
		else if(nCode == 401){
			bRefused = (ctx.nAsked > 1) || !ctx.bGaveUp;
			snprintf(sRealm, sizeof(sRealm), "%s", ctx.sRealm);
		}
		else if(nCode == 403){
			bForbidden = true;
			snprintf(sNo, sizeof(sNo), "%s", sErr ? sErr : "The server answered 403");
		}
		else{
			/* Down, or a query it will not take.  For a login given outright
			   that is no reason to lose it. */
			if(sWhy[0] == '\0')
				snprintf(sWhy, sizeof(sWhy), "%s", sErr ? sErr : "The request failed");
			if(!bAsk && heldPut(sBase, ctx.sUser, ctx.sPass)) ++uHeld;
		}

		del_DasHttpResp(pRes);
		del_DasCredMgr(pTry);

		/* A wrong password is not walked around the mirrors, and a person
		   who gave up is not asked again by the next one */
		if(bFail || ctx.bGaveUp || (nCode == 401) || (nCode == 403)) break;
	}
	/* With no example there is nothing to send, a login given outright is
	   held for every server it could be sent to */
	for(size_t u = 0; bNoExample && !bAsk && (u < uBases); ++u){
		const char* sBase = DasSrc_baseUrlAt(pSrc, u);
		if(isHttps(sBase) && heldPut(sBase, ctx.sUser, ctx.sPass)) ++uHeld;
	}
	del_DasReq(pReq);
	del_DasSrc(pSrc);
	bool bGaveUp = ctx.bGaveUp;
	wipe(&ctx, sizeof(ctx));
	das3mex_clearErr();

	if(bBadPass) das3mex_fail(ERRID_ARG, "The password must be text of at most %d bytes",
	                          DASCRED_PASS_SZ - 1);
	if(bFail) das3mex_fail(ERRID_INTERN, "The credentials could not be kept");

	if(uProven > 0){
		saveLogins(pMgr, sRealm, sWhat);
		return mxCreateDoubleScalar((double)uProven);
	}
	const char* sFor = (sRealm[0] != '\0') ? sRealm : sWhat;
	if(bRefused)
		das3mex_fail(ERRID_AUTH, "The server did not take those credentials for "
		             "\"%s\".  Nothing was saved.", sFor);
	if(bForbidden)
		das3mex_fail(ERRID_AUTH, "%s.  Nothing was saved.", sNo);
	if(bGaveUp){
		mexPrintf("das3: no credentials given for \"%s\"\n", sFor);
		return mxCreateDoubleScalar(0.0);
	}
	if(uBases == 0) das3mex_fail(ERRID_NODE, "This source lists no servers to log in to");
	if(uHttps == 0)
		das3mex_fail(ERRID_AUTH, "This source is served over plain http, and credentials "
		             "are sent only over https");

	/* Nothing was proven and nothing was refused */
	if(uHeld > 0){
		if(uQuiet > 0){
			if(!das3mex_quiet())
				mexPrintf("das3: %s did not ask for credentials just now.  Those given "
				          "are held for this session, and are used and saved when it "
				          "does.\n", sWhat);
		}
		else
			das3mex_warn("The credentials for %s could not be tried.  %s.  They are held "
			             "for this session, and are used and saved when the server asks.",
			             sWhat, bNoExample ? "The source gives no example request to try it with" : sWhy);
		return mxCreateDoubleScalar(0.0);
	}
	if(uQuiet > 0){
		mexPrintf("das3: %s did not ask you to log in for its example request, so "
		          "there is nothing to ask you for yet.  You will be asked when a "
		          "request needs credentials.\n", sWhat);
		return mxCreateDoubleScalar(0.0);
	}
	if(bNoExample)
		das3mex_fail(ERRID_QUERY, "This source gives no example request to try "
		             "credentials with.  You will be asked for them when a request "
		             "needs them.");
	das3mex_fail(ERRID_SERVER, "%s", sWhy);
	return NULL;
}

/* ************************************************************************* */
/* das3mex('credentials') */

/* The user name of an HTTP Basic login, "" for anything else.  The secret
   is base64 of "user:password"; only the part before the colon leaves. */
static void userOf(const DasCredMgr* pMgr, const DasCred* pCred, char* sUser, size_t uLen)
{
	sUser[0] = '\0';
	if(pCred->scheme != DASAUTH_BASIC) return;

	char sSecret[DASCRED_SECRET_SZ];
	unsigned char aPlain[DASCRED_SECRET_SZ];
	size_t uPlain = 0;
	int nLen = DasCredMgr_secret(pMgr, pCred->id, sSecret, sizeof(sSecret));
	if((nLen > 0) && ((size_t)nLen < sizeof(sSecret)) &&
	   (dasb64_decodeBuf(sSecret, (size_t)nLen, aPlain, sizeof(aPlain), &uPlain) == DAS_OKAY)){
		const unsigned char* pColon = memchr(aPlain, ':', uPlain);
		if(pColon != NULL){
			size_t uUser = (size_t)(pColon - aPlain);
			if(uUser >= uLen) uUser = uLen - 1;
			memcpy(sUser, aPlain, uUser);
			sUser[uUser] = '\0';
		}
	}
	das3mex_clearErr();   /* a secret that will not decode is just no name */
	wipe(sSecret, sizeof(sSecret));
	wipe(aPlain, sizeof(aPlain));
}

/* The manager's logins, then the ones held for sources that have not asked
   yet.  A held one has no realm, the server has not named it. */
mxArray* mxcred_credentials(void)
{
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	int nCreds = DasCredMgr_numCreds(pMgr);
	if(nCreds < 0) nCreds = 0;

	const char* aF[] = {"server", "realm", "scheme", "user", "rejected", "expired", "saved"};
	mxArray* pA = mxCreateStructMatrix((size_t)nCreds + g_uHeld, 1, sizeof(aF)/sizeof(aF[0]), aF);
	for(int i = 0; i < nCreds; ++i){
		char sServer[DASCRED_SRV_SZ], sRealm[DASCRED_REALM_SZ];
		char sUser[DASCRED_USER_SZ];
		DasCred cred;
		init_DasCred(&cred, sServer, sizeof(sServer), sRealm, sizeof(sRealm));
		if(DasCredMgr_credAt(pMgr, i, &cred) == DASCRED_NONE) continue;
		userOf(pMgr, &cred, sUser, sizeof(sUser));

		const char* sScheme = "none";
		if(cred.scheme == DASAUTH_BASIC) sScheme = "basic";
		else if(cred.scheme == DASAUTH_BEARER) sScheme = "bearer";

		mxSetField(pA, i, "server", mx_str(sServer));
		mxSetField(pA, i, "realm", mx_str(sRealm));
		mxSetField(pA, i, "scheme", mx_str(sScheme));
		mxSetField(pA, i, "user", mx_str(sUser));
		mxSetField(pA, i, "rejected", mxCreateLogicalScalar((cred.flags & DASCRED_REJECTED) != 0));
		mxSetField(pA, i, "expired", mxCreateLogicalScalar((cred.flags & DASCRED_EXPIRED) != 0));
		mxSetField(pA, i, "saved", mxCreateLogicalScalar((cred.flags & DASCRED_UNTRIED) == 0));
	}
	for(size_t u = 0; u < g_uHeld; ++u){
		char sServer[DASCRED_SRV_SZ];
		dascred_origin(g_aHeld[u].sBase, sServer, sizeof(sServer));
		size_t i = (size_t)nCreds + u;
		mxSetField(pA, i, "server", mx_str(sServer));
		mxSetField(pA, i, "realm", mx_str(""));
		mxSetField(pA, i, "scheme", mx_str("basic"));
		mxSetField(pA, i, "user", mx_str(g_aHeld[u].sUser));
		mxSetField(pA, i, "rejected", mxCreateLogicalScalar(false));
		mxSetField(pA, i, "expired", mxCreateLogicalScalar(false));
		mxSetField(pA, i, "saved", mxCreateLogicalScalar(false));
	}
	return pA;
}

/* ************************************************************************* */
/* das3mex('logout', path) and das3mex('logout', server, realm) */

#define OUT_MAX 64

/* Collect the IDs of the logins on a server, for one realm or, with pRealm
   NULL, for all of them */
static size_t idsFor(
	const DasCredMgr* pMgr, const char* sServer, const char* pRealm,
	int16_t* aIds, size_t uIds
){
	int nCreds = DasCredMgr_numCreds(pMgr);
	for(int i = 0; (i < nCreds) && (uIds < OUT_MAX); ++i){
		char sHasSrv[DASCRED_SRV_SZ], sHasRealm[DASCRED_REALM_SZ];
		DasCred cred;
		init_DasCred(&cred, sHasSrv, sizeof(sHasSrv), sHasRealm, sizeof(sHasRealm));
		if(DasCredMgr_credAt(pMgr, i, &cred) == DASCRED_NONE) break;
		if(strcmp(sHasSrv, sServer) != 0) continue;
		if((pRealm != NULL) && (strcmp(sHasRealm, pRealm) != 0)) continue;
		bool bHave = false;
		for(size_t u = 0; u < uIds; ++u) if(aIds[u] == cred.id) bHave = true;
		if(!bHave) aIds[uIds++] = cred.id;
	}
	return uIds;
}

/* The path form has to say which realm on the source's servers is meant,
 * since a server may keep several and forgetting them all would log a
 * person out of things they did not name.  The node's note of the realm is
 * used when a login is filed under it.  The note can be stale, the server
 * is the one who says, so failing that a server with one login only gives
 * that up.  With several and no match nothing goes and the person is told
 * how to pick. */
mxArray* mxcred_logout(const char* sPathOrServer, const char* sRealm)
{
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	int16_t aIds[OUT_MAX];
	size_t uIds = 0;
	size_t uGone = 0;
	bool bPick = false;

	if(sRealm != NULL){
		/* One record, as das3.credentials listed it.  A held login is listed with
		   no realm. */
		char sServer[DASCRED_SRV_SZ];
		if(!dascred_origin(sPathOrServer, sServer, sizeof(sServer)))
			das3mex_fail(ERRID_ARG, "'%s' is not a server as das3.credentials lists them", sPathOrServer);
		uIds = idsFor(pMgr, sServer, sRealm, aIds, uIds);
		if(sRealm[0] == '\0'){
			for(size_t u = g_uHeld; u > 0; --u){
				char sHeld[DASCRED_SRV_SZ];
				dascred_origin(g_aHeld[u - 1].sBase, sHeld, sizeof(sHeld));
				if(strcmp(sHeld, sServer) == 0){ heldDrop(u - 1); ++uGone; }
			}
		}
	}
	else{
		DasSrc* pSrc = mxsrc_pick(sPathOrServer, NULL);
		const char* sNote = DasSrc_authRealm(pSrc);
		size_t uBases = DasSrc_numBaseUrls(pSrc);
		for(size_t u = 0; u < uBases; ++u){
			const char* sBase = DasSrc_baseUrlAt(pSrc, u);
			char sServer[DASCRED_SRV_SZ];
			if(!dascred_origin(sBase, sServer, sizeof(sServer))) continue;

			size_t uWas = uIds;
			if((sNote != NULL) && (sNote[0] != '\0'))
				uIds = idsFor(pMgr, sServer, sNote, aIds, uIds);
			if(uIds == uWas){
				int16_t aAll[OUT_MAX];
				size_t uAll = idsFor(pMgr, sServer, NULL, aAll, 0);
				if(uAll == 1) uIds = idsFor(pMgr, sServer, NULL, aIds, uIds);
				else if(uAll > 1) bPick = true;
			}
			for(size_t v = g_uHeld; v > 0; --v)
				if(sameSource(g_aHeld[v - 1].sBase, sBase)){ heldDrop(v - 1); ++uGone; }
		}
		del_DasSrc(pSrc);
	}

	/* IDs were gathered first since removing one shifts the positions */
	size_t uFiled = 0;
	for(size_t u = 0; u < uIds; ++u){
		pendRemove(aIds[u]);
		if(DasCredMgr_rmCred(pMgr, aIds[u]) == DAS_OKAY) ++uFiled;
	}

	/* The key file forgets at the next save, so save now.  Other programs
	   sharing the file see the login go as well. */
	if((uFiled > 0) && !writeStore(pMgr)){
		das3mex_warn("The credentials are forgotten for this session but are still "
		             "in the key file.  %s", das3mex_lastErr());
		das3mex_clearErr();
	}
	if(bPick && (uFiled + uGone == 0))
		das3mex_warn("This source's server holds credentials for several realms and "
		             "none are filed under the realm the catalog gives for it.  "
		             "das3.credentials lists them, das3.logout(L) forgets the ones picked.");
	return mxCreateDoubleScalar((double)(uFiled + uGone));
}
