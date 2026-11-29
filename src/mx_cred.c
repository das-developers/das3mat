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
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* Logins: the prompt, das3.login, das3.logins and das3.logout.
 *
 * The session's DasCredMgr holds the logins and hands them to servers that
 * ask.  Two things are added here.
 *
 * Users name a data source by its catalog path, never a server, so
 * das3.login and das3.logout take a path and the servers are looked up in
 * the source node.
 *
 * And the key file is written when a server takes a login, not when the
 * login is typed.  The aim is to ask a person once per server, across
 * sessions, without a mistyped password being the reason the file is
 * written.  So a login typed at a prompt or given to das3.login waits in
 * memory, usable, until a server that asked for one answers with data.
 * "Asked for" matters: a node that says a login is required means the
 * server may ask, and each source decides per request.  Juno asks only
 * for its most recent six months, the data not yet released.  A server
 * that does not ask takes any password, which proves nothing.  A prompt
 * only follows a server asking.
 * For a login from das3.login the request is first sent bare, see
 * mxcred_waiting().
 *
 * The manager saves its whole list, so a waiting login also goes along
 * when another is saved or one is removed.  That is harmless: a login a
 * server later refuses is marked rejected in the file and never sent again
 * on its own.
 */

#include <string.h>
#include <stdio.h>
#include <strings.h>

#include <das3/str.h>

#include "das3mex.h"

/* ************************************************************************* */
/* Which record a URL's login is kept under */

typedef struct {
	char sServer[DASCRED_SRV_SZ];
	char sRealm[DASCRED_REALM_SZ];
	char sDataset[DASCRED_DSET_SZ];
} cred_key;

/* The server and dataset a request to sUrl would look its login up by:
 * scheme://host[:port]path with a default port left off, and the das2
 * "dataset=" value still encoded.  das2C's HTTP code builds the same two
 * strings, _http_server() in http.c, and records are matched as text, so
 * this has to agree with it to the character.  False for anything that is
 * not an http or https URL, or too long to have a record. */
static bool keyOfUrl(const char* sUrl, cred_key* pKey, bool* pbHttps)
{
	memset(pKey, 0, sizeof(cred_key));
	DasUrlParts parts;
	if((sUrl == NULL) || !DasUrlParts_fromStr(&parts, sUrl)) return false;

	size_t uScheme = 0, uHost = 0, uPort = 0, uPath = 0, uSet = 0;
	const char* pScheme = DasUrlParts_get(&parts, sUrl, DASURLPART_SCHEME, &uScheme);
	bool bHttps = (uScheme == 5) && (strncasecmp(pScheme, "https", 5) == 0);
	if(!bHttps && !((uScheme == 4) && (strncasecmp(pScheme, "http", 4) == 0))) return false;
	if(pbHttps != NULL) *pbHttps = bHttps;

	const char* pHost = DasUrlParts_get(&parts, sUrl, DASURLPART_HOST, &uHost);
	const char* pPort = DasUrlParts_get(&parts, sUrl, DASURLPART_PORT, &uPort);
	const char* pPath = DasUrlParts_get(&parts, sUrl, DASURLPART_PATH, &uPath);
	const char* pSet  = DasUrlParts_get(&parts, sUrl, DASURLPART_DATASET, &uSet);
	if((pHost == NULL) || (uHost == 0)) return false;

	const char* sDefPort = bHttps ? "443" : "80";
	bool bDefPort = (pPort == NULL) || ((uPort == strlen(sDefPort)) && (strncmp(pPort, sDefPort, uPort) == 0));

	int nLen = snprintf(pKey->sServer, sizeof(pKey->sServer), "%s://%.*s%s%.*s%.*s",
		bHttps ? "https" : "http", (int)uHost, pHost, bDefPort ? "" : ":",
		bDefPort ? 0 : (int)uPort, bDefPort ? "" : pPort, (int)uPath, pPath ? pPath : ""
	);
	if((nLen < 0) || ((size_t)nLen >= sizeof(pKey->sServer))) return false;

	/* One too long to be a das2 dataset has no login of its own, http.c
	   makes the same call */
	if((pSet != NULL) && (uSet < sizeof(pKey->sDataset))) memcpy(pKey->sDataset, pSet, uSet);
	return true;
}

/* ************************************************************************* */
/* Logins waiting for a server to take them */

/* Answered at a prompt during this gateway call.  The manager makes the
   record after the prompt returns, so only the key is known here. */
#define ASK_MAX 4
static cred_key g_aAsked[ASK_MAX];
static size_t g_uAsked = 0;

/* In the manager, not yet in the key file, by the manager's ID */
#define PEND_MAX 32
static int16_t g_aPend[PEND_MAX];
static size_t g_uPend = 0;

void mxcred_begin(void){ g_uAsked = 0; }

void mxcred_reset(void){ g_uAsked = 0; g_uPend = 0; }

static void pendAdd(int16_t nCred)
{
	for(size_t u = 0; u < g_uPend; ++u) if(g_aPend[u] == nCred) return;
	/* Full means a script logging in to dozens of sources.  The oldest is
	   forgotten, which costs it only being asked for again next session. */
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

/* The key file's name, without the "file:" that says what kind of store */
static const char* storeFile(const DasCredMgr* pMgr)
{
	const char* sStore = DasCredMgr_store(pMgr);
	return (strncmp(sStore, "file:", 5) == 0) ? sStore + 5 : sStore;
}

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
	if(DasCredMgr_save(pMgr) < 0) return false;
	g_uPend = 0;   /* the whole list was written, nothing is waiting now */
	return true;
}

static void saveLogins(DasCredMgr* pMgr, const char* sServer)
{
	if(!writeStore(pMgr)){
		das3mex_warn("The login for %s works but was not saved.  %s", sServer, das3mex_lastErr());
		das3mex_clearErr();
		return;
	}
	/* Said even when quiet is set: a password went to disk */
	mexPrintf("das3: login for %s saved in %s\n", sServer, storeFile(pMgr));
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

/* Move the waiting logins into another manager, which becomes the one the
 * IDs in the waiting list refer to.  For das3.expire('catalog'): a new
 * catalog session means a new manager, and that one has only what is in
 * the key file.
 *
 * One a server has refused is not carried, it would never be sent again
 * anyway.  One that will not copy is dropped with a warning, and costs
 * being asked again. */
void mxcred_carry(const DasCredMgr* pFrom, DasCredMgr* pTo)
{
	static char sSecret[DASCRED_SECRET_SZ];   /* too big for MATLAB's stack */
	size_t uKept = 0;
	size_t uLost = 0;
	for(size_t u = 0; u < g_uPend; ++u){
		char sServer[DASCRED_SRV_SZ], sRealm[DASCRED_REALM_SZ], sDataset[DASCRED_DSET_SZ];
		DasCred cred;
		init_DasCred(&cred, sServer, sizeof(sServer), sRealm, sizeof(sRealm), sDataset, sizeof(sDataset));
		if(!credById(pFrom, g_aPend[u], &cred) || !credUsable(&cred)) continue;

		int nLen = DasCredMgr_secret(pFrom, cred.id, sSecret, sizeof(sSecret));
		int16_t nNew = -1;
		if((nLen > 0) && ((size_t)nLen < sizeof(sSecret)))
			nNew = DasCredMgr_addCred(
				pTo, sServer, sRealm[0] ? sRealm : NULL, sDataset[0] ? sDataset : NULL
			);
		if((nNew > 0) &&
		   (DasCredMgr_setSecret(pTo, nNew, cred.scheme, sSecret, &cred.expires) == DAS_OKAY))
			g_aPend[uKept++] = nNew;
		else
			++uLost;
		memset(sSecret, 0, sizeof(sSecret));
	}
	g_uPend = uKept;
	if(uLost > 0){
		das3mex_warn("%d login%s not yet saved did not carry over and will be asked "
		             "for again.  %s", (int)uLost, (uLost == 1) ? "" : "s", das3mex_lastErr());
		das3mex_clearErr();
	}
}

/* Prompt answers become waiting logins, those the server did not refuse.
   A 401 marks a login rejected, and the user who then gives up leaves
   nothing worth keeping.  Returns how many were not refused. */
static size_t askedToPending(const DasCredMgr* pMgr)
{
	size_t uAsked = g_uAsked;
	size_t uGood = 0;
	g_uAsked = 0;
	for(size_t u = 0; u < uAsked; ++u){
		const cred_key* pKey = g_aAsked + u;
		DasCred cred;
		init_DasCred(&cred, NULL, 0, NULL, 0, NULL, 0);
		int nRet = DasCredMgr_findCred(
			pMgr, pKey->sServer, pKey->sRealm[0] ? pKey->sRealm : NULL,
			pKey->sDataset[0] ? pKey->sDataset : NULL, true, &cred
		);
		if(((nRet == DAS_OKAY) || (nRet == DASCRED_SHORT)) && (cred.id > 0)){
			pendAdd(cred.id);
			++uGood;
		}
	}
	return uGood;
}

/* Is a waiting login one a request to this URL would carry?  Any that
   applies counts, not just the best match: one from das3.login is kept for
   any realm, and which record the HTTP code sent is not reported. */
static bool waitingFor(const DasCredMgr* pMgr, const cred_key* pKey)
{
	for(size_t u = 0; u < g_uPend; ++u){
		char sServer[DASCRED_SRV_SZ], sDataset[DASCRED_DSET_SZ];
		DasCred cred;
		init_DasCred(&cred, sServer, sizeof(sServer), NULL, 0, sDataset, sizeof(sDataset));
		if(credById(pMgr, g_aPend[u], &cred) && credUsable(&cred) &&
		   (strcmp(sServer, pKey->sServer) == 0) &&
		   ((sDataset[0] == '\0') || (strcmp(sDataset, pKey->sDataset) == 0)))
			return true;
	}
	return false;
}

bool mxcred_waiting(const char* sUrl)
{
	cred_key key;
	if((g_uPend == 0) || !keyOfUrl(sUrl, &key, NULL)) return false;
	return waitingFor(DasCat_credMgr(das3mex_cat()), &key);
}

void mxcred_accepted(const char* sUrl)
{
	cred_key key;
	if((g_uPend == 0) || !keyOfUrl(sUrl, &key, NULL)) return;
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	if(waitingFor(pMgr, &key)) saveLogins(pMgr, key.sServer);
}

void mxcred_settle(bool bOk)
{
	if(g_uAsked == 0) return;
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());

	/* A prompt comes only after a server has asked for a login, so one
	   answered during a call that then worked was taken.  If the call did
	   not work the login waits, usable, for a later request to prove it. */
	char sServer[DASCRED_SRV_SZ];
	snprintf(sServer, sizeof(sServer), "%s", g_aAsked[0].sServer);
	if((askedToPending(pMgr) > 0) && bOk) saveLogins(pMgr, sServer);
}

/* ************************************************************************* */
/* The prompt
 *
 * das2C's built in prompt reads the terminal, which MATLAB does not have in
 * desktop mode and shares awkwardly in -nodisplay mode.  So the prompt is
 * handed to the MATLAB function credprompt (in +das3/private) which can
 * use inputdlg or input as appropriate.  It returns the user name and
 * password, or '' and '' to cancel. */
bool mxcred_prompt(
	void* pUser, const char* sServer, const char* sRealm, const char* sDataset,
	const char* sMessage, char* sUser, size_t uUserSz, char* sPass, size_t uPassSz
){
	(void)pUser;
	if(!das3mex_mayPrompt()) return false;

	mxArray* pIn[4];
	pIn[0] = mx_str(sServer);
	pIn[1] = mx_str(sRealm);
	pIn[2] = mx_str(sDataset);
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
	if(!bOk || (sUser[0] == '\0')) return false;

	if(g_uAsked < ASK_MAX){
		cred_key* pKey = g_aAsked + g_uAsked++;
		memset(pKey, 0, sizeof(cred_key));
		snprintf(pKey->sServer, sizeof(pKey->sServer), "%s", sServer ? sServer : "");
		snprintf(pKey->sRealm, sizeof(pKey->sRealm), "%s", sRealm ? sRealm : "");
		snprintf(pKey->sDataset, sizeof(pKey->sDataset), "%s", sDataset ? sDataset : "");
	}
	return true;
}

/* ************************************************************************* */
/* das3mex('login', path, user, pass) */

mxArray* mxcred_login(const char* sPath, const char* sUser, const char* sPass)
{
	/* Checked here so that a refusal leaves no record behind.  RFC 7617:
	   the colon is what divides the user name from the password. */
	if(sUser[0] == '\0') das3mex_fail(ERRID_ARG, "login needs a user name");
	if(strchr(sUser, ':') != NULL) das3mex_fail(ERRID_ARG, "A user name cannot contain a colon");

	DasSrc* pSrc = mxsrc_pick(sPath, NULL);
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());

	/* Every server the source lists gets the login, so that a mirror taking
	   over does not mean a prompt.  Kept for any realm: the realm in a node
	   is the maintainer's note, the one that counts is what the server
	   announces, and a login filed under a stale note would never be sent. */
	size_t uBases = DasSrc_numBaseUrls(pSrc);
	size_t uSet = 0, uPlain = 0;
	bool bFail = false;
	for(size_t u = 0; (u < uBases) && !bFail; ++u){
		cred_key key;
		bool bHttps = false;
		if(!keyOfUrl(DasSrc_baseUrlAt(pSrc, u), &key, &bHttps)) continue;
		if(!bHttps){ ++uPlain; continue; }
		int16_t nCred = DasCredMgr_addCred(pMgr, key.sServer, NULL, key.sDataset[0] ? key.sDataset : NULL);
		if((nCred < 1) || (DasCredMgr_setUserPass(pMgr, nCred, sUser, sPass) != DAS_OKAY)){
			bFail = true;
			break;
		}
		pendAdd(nCred);
		++uSet;
	}
	del_DasSrc(pSrc);

	if(bFail) das3mex_raise(ERRID_ARG, "The login could not be kept");
	if((uSet == 0) && (uPlain > 0))
		das3mex_fail(ERRID_AUTH, "This source is served over plain http, and logins are "
		             "sent only over https");
	if(uSet == 0) das3mex_fail(ERRID_NODE, "This source lists no servers to log in to");
	return mxCreateDoubleScalar((double)uSet);
}

/* ************************************************************************* */
/* das3mex('logins') */

/* Not memset: a compiler may drop a store to memory that is never read */
static void wipe(void* p, size_t uLen)
{
	volatile unsigned char* pB = (volatile unsigned char*)p;
	while(uLen--) *pB++ = 0;
}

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

mxArray* mxcred_logins(void)
{
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	int nCreds = DasCredMgr_numCreds(pMgr);
	if(nCreds < 0) nCreds = 0;

	const char* aF[] = {"server", "realm", "dataset", "scheme", "user", "rejected", "expired", "saved"};
	mxArray* pA = mxCreateStructMatrix((size_t)nCreds, 1, sizeof(aF)/sizeof(aF[0]), aF);
	for(int i = 0; i < nCreds; ++i){
		char sServer[DASCRED_SRV_SZ], sRealm[DASCRED_REALM_SZ], sDataset[DASCRED_DSET_SZ];
		char sUser[DASCRED_USER_SZ];
		DasCred cred;
		init_DasCred(&cred, sServer, sizeof(sServer), sRealm, sizeof(sRealm), sDataset, sizeof(sDataset));
		if(DasCredMgr_credAt(pMgr, i, &cred) == DASCRED_NONE) continue;
		userOf(pMgr, &cred, sUser, sizeof(sUser));

		const char* sScheme = "none";
		if(cred.scheme == DASAUTH_BASIC) sScheme = "basic";
		else if(cred.scheme == DASAUTH_BEARER) sScheme = "bearer";

		/* Not saved means waiting for a server to take it, see the top of
		   this file */
		bool bWaiting = false;
		for(size_t u = 0; u < g_uPend; ++u) if(g_aPend[u] == cred.id) bWaiting = true;

		mxSetField(pA, i, "server", mx_str(sServer));
		mxSetField(pA, i, "realm", mx_str(sRealm));
		mxSetField(pA, i, "dataset", mx_str(sDataset));
		mxSetField(pA, i, "scheme", mx_str(sScheme));
		mxSetField(pA, i, "user", mx_str(sUser));
		mxSetField(pA, i, "rejected", mxCreateLogicalScalar((cred.flags & DASCRED_REJECTED) != 0));
		mxSetField(pA, i, "expired", mxCreateLogicalScalar((cred.flags & DASCRED_EXPIRED) != 0));
		mxSetField(pA, i, "saved", mxCreateLogicalScalar(!bWaiting));
	}
	return pA;
}

/* ************************************************************************* */
/* das3mex('logout', path) and das3mex('logout', server, realm, dataset) */

#define OUT_MAX 64

/* Collect the IDs of the logins a key covers.  With pRealm NULL any realm
   matches, which is the path form: whatever realm the server announced
   when the login was made, it is this source's login. */
static size_t idsFor(
	const DasCredMgr* pMgr, const char* sServer, const char* pRealm,
	const char* sDataset, int16_t* aIds, size_t uIds
){
	int nCreds = DasCredMgr_numCreds(pMgr);
	for(int i = 0; (i < nCreds) && (uIds < OUT_MAX); ++i){
		char sHasSrv[DASCRED_SRV_SZ], sHasRealm[DASCRED_REALM_SZ], sHasSet[DASCRED_DSET_SZ];
		DasCred cred;
		init_DasCred(&cred, sHasSrv, sizeof(sHasSrv), sHasRealm, sizeof(sHasRealm), sHasSet, sizeof(sHasSet));
		if(DasCredMgr_credAt(pMgr, i, &cred) == DASCRED_NONE) break;
		if((strcmp(sHasSrv, sServer) != 0) || (strcmp(sHasSet, sDataset) != 0)) continue;
		if((pRealm != NULL) && (strcmp(sHasRealm, pRealm) != 0)) continue;
		bool bHave = false;
		for(size_t u = 0; u < uIds; ++u) if(aIds[u] == cred.id) bHave = true;
		if(!bHave) aIds[uIds++] = cred.id;
	}
	return uIds;
}

mxArray* mxcred_logout(const char* sPathOrServer, const char* sRealm, const char* sDataset)
{
	DasCredMgr* pMgr = DasCat_credMgr(das3mex_cat());
	int16_t aIds[OUT_MAX];
	size_t uIds = 0;

	if(sRealm != NULL){
		/* One record, as das3.logins listed it */
		uIds = idsFor(pMgr, sPathOrServer, sRealm, sDataset ? sDataset : "", aIds, uIds);
	}
	else{
		DasSrc* pSrc = mxsrc_pick(sPathOrServer, NULL);
		size_t uBases = DasSrc_numBaseUrls(pSrc);
		for(size_t u = 0; u < uBases; ++u){
			cred_key key;
			if(keyOfUrl(DasSrc_baseUrlAt(pSrc, u), &key, NULL))
				uIds = idsFor(pMgr, key.sServer, NULL, key.sDataset, aIds, uIds);
		}
		del_DasSrc(pSrc);
	}

	/* IDs were gathered first since removing one shifts the positions */
	size_t uGone = 0;
	for(size_t u = 0; u < uIds; ++u){
		pendRemove(aIds[u]);
		if(DasCredMgr_rmCred(pMgr, aIds[u]) == DAS_OKAY) ++uGone;
	}

	/* The key file forgets at the next save, so save now.  Other programs
	   sharing the file see the login go as well. */
	if((uGone > 0) && !writeStore(pMgr)){
		das3mex_warn("The login is forgotten for this session but is still in "
		             "the key file.  %s", das3mex_lastErr());
		das3mex_clearErr();
	}
	return mxCreateDoubleScalar((double)uGone);
}
