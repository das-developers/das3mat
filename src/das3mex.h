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
 * 2026-10-31  CF 5.1  First version
 * 2026-11-29  CF 5.2  Reworked for das2C v3.0.8, adds logins, expire, streams
 * 2026-11-30  CF 5.2, CP  Credentials per server and realm, version 0.2.0
 * 2026-12-02  CF 5.2, CP  Version 0.2.1
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* Shared declarations for the das3mex MEX gateway.
 *
 * das3mex is the ONE mex file behind the +das3 package.  The pure MATLAB
 * functions in +das3 call das3mex('command', ...) and never touch das2C
 * objects.  Everything that persists between calls (the catalog session,
 * its logins, the settings) is static in the C files and reached through
 * the accessors below.
 */

#ifndef _das3mex_h_
#define _das3mex_h_

#include <stdbool.h>
#include <stddef.h>
#include <mex.h>

#include <das3/core.h>
#include <das3/catalog.h>
#include <das3/source.h>
#include <das3/req.h>
#include <das3/http.h>
#include <das3/creds.h>
#include <das3/xport.h>

#define DAS3MAT_VERSION "0.2.1"

/* MATLAB error identifiers.  One per failure class so scripts can catch
 * them by prefix (das3:*) or by kind. */
#define ERRID_ARG    "das3:argcheck"
#define ERRID_NODE   "das3:node"       /* path did not resolve */
#define ERRID_QUERY  "das3:query"      /* bad requisition */
#define ERRID_SERVER "das3:server"     /* network or server failure */
#define ERRID_AUTH   "das3:auth"
#define ERRID_IO     "das3:io"
#define ERRID_INTERN "das3:internal"

/* The identifier das2C's own warnings are issued under, so that
 * warning('off', 'das3:lib') silences the library and nothing else */
#define WARNID_LIB   "das3:lib"

/* What this binding can read: das3 streams, binary or text, and das2
 * streams, which the builder up-converts.  Asked for one at a time in
 * this order, the first type any source provides settles it, then
 * anything, which is still downloadable to disk.  Same policy as
 * das_fetch. */
#define DEF_ACCEPT_DAS3_BIN  "application/vnd.das.stream"
#define DEF_ACCEPT_DAS3_TEXT "text/vnd.das.stream"
#define DEF_ACCEPT_DAS2_BIN  "application/vnd.das2.das2stream"
#define DEF_ACCEPT_DAS2_TEXT "text/vnd.das2.das2stream"

#define DAS3MEX_MAX_KIDS   32
#define DAS3MEX_URL_SZ   4096
#define DAS3MEX_PATH_SZ  1024

/* ************************************************************************* */
/* das3mex.c: session, settings, errors, small mx helpers */

/* The catalog session, made on first use and kept until 'reset' or until
 * MATLAB unloads the mex.  Never NULL, a failure to make one is raised. */
DasCat* das3mex_cat(void);

/* Settings that are not held by the catalog session */
float das3mex_timeout(void);
bool  das3mex_quiet(void);
bool  das3mex_mayPrompt(void);

/* Raise a MATLAB error.  Neither returns.
 *
 * Free anything you own first: mexErrMsgIdAndTxt leaves the mex function
 * without unwinding C frames.  Use these and not mexErrMsgIdAndTxt, they
 * hand over the das2C warnings queued during the call before the error
 * ends it.
 *
 * das3mex_raise() carries the text of the errors das2C logged during this
 * call, after sContext if that is given.  das3mex_fail() says only what it
 * is told. */
void das3mex_raise(const char* sId, const char* sContext);
void das3mex_fail(const char* sId, const char* sFmt, ...);

/* The error text das2C logged since the call began or the last clear, ""
 * if none.  Several errors are joined by newlines. */
const char* das3mex_lastErr(void);
void das3mex_clearErr(void);

/* Queue a warning for the end of the call, as das2C's own are */
void das3mex_warn(const char* sFmt, ...);

/* Spell out das3mat's one shorthand: a leading "site:" or "test:" is short
 * for "tag:das2.org,2012:site:" and so on, as in das3py.  das2C takes
 * names as written, so every catalog name on its way in passes through
 * here.  Locations (URLs, files) and all other names come back unchanged.
 * Returns false if the result does not fit. */
bool das3mex_fullName(const char* sIn, char* sOut, size_t uLen);

/* mxCreateString that tolerates NULL (-> "") */
mxArray* mx_str(const char* s);

/* A 1x1 struct with the given field names, all fields initially empty */
mxArray* mx_struct(int nFields, const char** aFields);

/* Copy a MATLAB char or string scalar into a NUL terminated buffer.
 * Returns false (and sets sBuf to "") if the array is not text. */
bool mx_toStr(const mxArray* p, char* sBuf, size_t uLen);

/* A cellstr element as text, "" if missing or not text */
bool mx_cellStr(const mxArray* pCell, size_t i, char* sBuf, size_t uLen);

/* A struct field as text/number/logical, with a default when absent */
bool   mx_fieldStr(const mxArray* pS, const char* sField, char* sBuf, size_t uLen);
double mx_fieldNum(const mxArray* pS, const char* sField, double rDef);
bool   mx_fieldBool(const mxArray* pS, const char* sField, bool bDef);

/* ************************************************************************* */
/* mx_src.c: catalog nodes, sources, requisitions, downloads */

/* Resolve a path to a source, stepping into a collection if needed.  The
 * caller frees the result with del_DasSrc().  Never NULL, a path that
 * leads to no source is raised as das3:node. */
DasSrc* mxsrc_pick(const char* sPath, const char* sAccept);

/* das3mex('node', path) */
mxArray* mxsrc_node(const char* sPath);

/* das3mex('source', path, accept) */
mxArray* mxsrc_source(const char* sPath, const char* sAccept);

/* das3mex('explain', path, keys, opts): what a query resolves to, without
 * contacting the server */
mxArray* mxsrc_explain(const char* sPath, const mxArray* pKeys, const mxArray* pOpts);

/* das3mex('get', path, keys, opts, outfile): run it, body to a file, or
 * with an empty file name the stream read into memory, see mxds_toMx() */
mxArray* mxsrc_get(
	const char* sPath, const mxArray* pKeys, const mxArray* pOpts, const char* sOut
);

/* Forget which servers failed, part of 'reset' */
void mxsrc_reset(void);

/* A source's name for a person: its catalog URI, or where it was read from
 * for one loaded as a root file, which has none */
void mxsrc_called(const DasSrc* pSrc, char* sBuf, size_t uLen);

/* ************************************************************************* */
/* mx_cred.c: logins */

/* The session's prompt, a dasfn_prompt.  Answers with a login held from
 * das3.login for the source being asked, else asks through MATLAB. */
bool mxcred_prompt(
	void* pUser, const char* sServer, const char* sRealm, const char* sUrl,
	const char* sMessage, char* sUser, size_t uUserSz, char* sPass,
	size_t uPassSz
);

/* A new gateway call is starting */
void mxcred_begin(void);

/* The call is about to ask a source for data and this is its catalog name,
 * for the prompt to show.  Forgotten when the call ends. */
void mxcred_asking(const char* sWhat);

/* The call failed on a 401.  If that was a saved login being refused, the
 * end of the call writes the mark to the key file. */
void mxcred_refusal(void);

/* The gateway call is over.  Logins a server took during it are saved, and
 * ones typed at a prompt that a server refused are dropped. */
void mxcred_settle(bool bOk);

/* Forget the logins waiting to be proven or asked for, part of 'reset' */
void mxcred_reset(void);

/* The catalog session is being replaced and pTo is its manager.  Logins
 * waiting to be proven are copied into it from pFrom, which the caller
 * frees afterwards. */
void mxcred_carry(const DasCredMgr* pFrom, DasCredMgr* pTo);

/* das3mex('login', path, user, pass, ask) -> number of servers that took
 * it.  With bAsk the person is asked for what is not given, the password
 * at least, and pPass is not used.  pPass is text, taken as an mxArray so
 * the password is copied out only once nothing can raise. */
mxArray* mxcred_login(const char* sPath, const char* sUser, const mxArray* pPass, bool bAsk);

/* das3mex('credentials') -> struct array */
mxArray* mxcred_credentials(void);

/* das3mex('logout', path) or das3mex('logout', server, realm)
 * -> number of logins forgotten.  sRealm NULL selects the first form. */
mxArray* mxcred_logout(const char* sPathOrServer, const char* sRealm);

/* ************************************************************************* */
/* mx_ds.c: streams as MATLAB structs */

/* A new gateway call is starting: free what a call that ended in a MATLAB
 * error left behind */
void mxds_begin(void);

/* Read a whole stream.  Takes pX, whatever happens.  NULL after das2C
 * logged why not. */
DasStream* mxds_readStream(DasXport* pX);

/* A stream as a struct with fields stream (the header) and datasets (a
 * struct array).  Takes pSd. */
mxArray* mxds_toMx(DasStream* pSd);

/* das3mex('read', file) */
mxArray* mxds_read(const char* sFile);

/* das3mex('tt2k2posix', int64) -> {whole seconds, fraction}, UTC */
mxArray* mxds_tt2kToPosix(const mxArray* pIn);

/* das3mex('posix2tt2k', whole seconds, fraction) -> int64 */
mxArray* mxds_posixToTt2k(const mxArray* pSec, const mxArray* pFrac);

/* das3mex('str2tt2k', cellstr) -> int64 */
mxArray* mxds_strToTt2k(const mxArray* pCell);

#endif /* _das3mex_h_ */
