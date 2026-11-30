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
 * 2026-11-29  CF 5.2, CP  First version: a stream as MATLAB structs
 * 2026-11-30  CF 5.2, CP  Vectors and rotations come out whole, in canonical
 *                         order; intern, extern, symbols, form.info
 *
 * CF - Claude Fable, CO - Claude Opus, CP - C. Piker
 */

/* A das stream as MATLAB values.
 *
 * The layout follows das2C's own, DasDs owns DasDim owns DasVar, with the
 * concessions MATLAB asks for:
 *
 *   ds(k).coords.NAME.ROLE.values      ds(k).data.NAME.ROLE.values
 *
 * with one rule about what goes where: anything built only of the types
 * MATLAB has always had (struct, cell, char, numbers), so that a dataset
 * saved to a MAT file opens in SciPy or Octave with everything in it.  No
 * string arrays, tables, datetimes or dictionaries: those are objects only
 * MATLAB can read back.
 *
 * Everything is materialized.  A das2C variable is a rule for producing
 * values (an array, a sequence, reference + offset) and stays in C; what
 * goes to MATLAB is the values it produces, as an ordinary array, and
 * nothing is left behind here for MATLAB to release.
 *
 * Index order: one rule.  das2C stores the last index fastest and MATLAB
 * the first.  The values go out in the order they are stored, a straight
 * copy, and so MATLAB sees the indices backwards: das (i, j, k) is MATLAB
 * (k, j, i), and the record index i is the last dimension.  It is what
 * h5read does with an HDF5 file and what das2dlm does in IDL.  The parts
 * of one value (a vector's components, a matrix's rows and columns) are
 * das2C's innermost indices and so come first: a vector over N records is
 * 3 x N, and R[i][I][J] is 3 x 3 x N indexed (J, I, i).  That last makes a
 * page the transpose of the matrix as das2C indexes it.  It is not an
 * exception, every array here is the transpose of its C self.
 *
 * Nothing is re-lettered: i is the record index in C, in the stream and
 * here.  shape and varies are given in MATLAB's order, to match size().
 *
 * Array shape.  A dataset has a shape, i:4 j:47 k:16 say, 16 x 47 x 4
 * here, and every one of its variables answers at every position, but
 * most do not depend on every index: energy[j] is the same for all i and
 * k.  Such an index has length 1 here, so a scalar that follows k alone
 * is 16 x 1, energy is 1 x 47, a time that follows the records alone is
 * 1 x 1 x 4 and flux[i][j][k] is 16 x 47 x 4.  MATLAB's implicit expansion then makes
 * them work together without anyone repeating the values.  Do not read
 * "the second array dimension is energy" into this: time in that dataset
 * is reference[i] + offset[j], 1 x 47 x 4, since each energy step has its
 * own time.  What a variable varies over is in its varies field, one flag
 * per dataset index; das3.broadcast() repeats the values over the rest,
 * which in MATLAB is a copy the size of the data and so is left to be
 * asked for.
 *
 * MATLAB does not keep a last dimension of length 1.  A dataset of one
 * record, or a variable the records do not move, has fewer dimensions
 * than the rule gives it, which is why the size of an array cannot say
 * where a value's parts end and the dataset's indices begin.  A variable's
 * intern and extern fields say: the two sizes end to end are the size of
 * values with nothing dropped.
 *
 * Whole values.  A stream may send a vector's components in any order and
 * leave some out, and a rotation's elements in any order.  That is economy
 * on the wire and no business of whoever holds the array, so here a vector
 * always has every component of its system and a rotation its elements, in
 * the canonical order das2C documents.  See partsOf().
 *
 * Memory.  das2C has the whole stream in memory before any of this runs,
 * and what MATLAB gets is a copy, MATLAB having no way to adopt memory it
 * did not allocate.  So each of das2C's arrays is let go as soon as the
 * last variable reading it has been copied, see letGo().  The most held
 * at once is then the data plus its largest array, not the data twice.
 *
 * Times are int64 TT2000, whatever the stream held: nanosecond resolution
 * kept, one type to compare and subtract.  das3.datetime converts.
 *
 * mexErrMsgIdAndTxt does not unwind C, and MATLAB running out of memory in
 * an mxCreate call leaves the same way.  That is a real prospect here, a
 * day of waveforms is gigabytes.  So the das2C objects in use are held in
 * the statics below and mxds_begin() frees whatever a call left behind.
 * Scratch memory is mxMalloc'd, which MATLAB frees on any exit.
 */

#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <math.h>

#include <das3/form.h>
#include <das3/form_cplx.h>
#include <das3/form_pos.h>    /* brings form_vec.h */
#include <das3/form_rot.h>
#include <das3/xport.h>

#include "das3mex.h"

/* ************************************************************************* */
/* What an interrupted call leaves behind */

static DasStream* g_pSd = NULL;    /* the stream being converted */
static DasAry* g_pAry = NULL;      /* one variable's values on their way out */
static DasVar* g_pSum = NULL;      /* a reference + offset made here */

static void dropAry(void){ if(g_pAry != NULL){ dec_DasAry(g_pAry); g_pAry = NULL; } }
static void dropSum(void){ if(g_pSum != NULL){ dec_DasVar(g_pSum); g_pSum = NULL; } }

void mxds_begin(void)
{
	dropAry();
	dropSum();
	if(g_pSd != NULL){ del_DasDesc((DasDesc*)g_pSd); g_pSd = NULL; }
}

/* ************************************************************************* */
/* Field names */

#define FIELD_SZ 64   /* namelengthmax is 63 */

/* A stream may name a property or a dimension anything; a MATLAB field
 * name is letters, digits and underscores, starting with a letter. */
static void fieldName(const char* sIn, char* sOut)
{
	size_t u = 0;
	if(sIn == NULL) sIn = "";
	unsigned char c = (unsigned char)sIn[0];
	if(!(((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')))) sOut[u++] = 'x';
	for(const unsigned char* p = (const unsigned char*)sIn; (*p != '\0') && (u < FIELD_SZ - 1); ++p){
		c = *p;
		bool bOk = ((c >= 'A') && (c <= 'Z')) || ((c >= 'a') && (c <= 'z')) ||
		           ((c >= '0') && (c <= '9')) || (c == '_');
		sOut[u++] = bOk ? (char)c : '_';
	}
	sOut[u] = '\0';
}

/* Set a field of a 1x1 struct, adding it.  Two names that come out the
 * same after fieldName() both survive, the later one numbered.  Returns
 * the name used, good until the next call. */
static const char* putField(mxArray* pS, const char* sName, mxArray* pVal)
{
	static char sTry[FIELD_SZ];
	char sField[FIELD_SZ];
	fieldName(sName, sField);
	snprintf(sTry, sizeof(sTry), "%s", sField);
	for(int n = 2; mxGetFieldNumber(pS, sTry) >= 0; ++n)
		snprintf(sTry, sizeof(sTry), "%.56s_%d", sField, n);
	int iField = mxAddField(pS, sTry);
	if(iField >= 0) mxSetFieldByNumber(pS, 0, iField, pVal);
	return sTry;
}

static mxArray* emptyStruct(void)
{
	return mxCreateStructMatrix(1, 1, 0, NULL);
}

/* ************************************************************************* */
/* Properties */

#define PROP_ITEMS 64

static mxArray* doubleRow(const double* pVals, int n)
{
	mxArray* pA = mxCreateDoubleMatrix(1, (mwSize)n, mxREAL);
	memcpy(mxGetData(pA), pVals, (size_t)n * sizeof(double));
	return pA;
}

/* A property's value as the MATLAB type its declared type calls for.  A
 * value that does not parse as declared is given as its text: a stream with
 * one sloppy property should still read. */
static mxArray* propValue(const DasProp* pProp, bool* pbTime)
{
	*pbTime = false;
	int nItems = DasProp_numItems(pProp);
	uint8_t uType = DasProp_type(pProp) & DASPROP_TYPE_MASK;
	bool bMulti = (DasProp_type(pProp) & DASPROP_MULTI_MASK) != DASPROP_SINGLE;
	const char* sVal = DasProp_value(pProp);
	if(sVal == NULL) sVal = "";

	if((nItems > 0) && (nItems <= PROP_ITEMS) && (uType != DASPROP_STRING)){
		int n = -1;
		mxArray* pA = NULL;
		if(uType == DASPROP_BOOL){
			uint8_t aB[PROP_ITEMS];
			if((n = DasProp_toBools(pProp, aB, PROP_ITEMS)) == nItems){
				pA = mxCreateLogicalMatrix(1, (mwSize)n);
				mxLogical* pL = mxGetLogicals(pA);
				for(int i = 0; i < n; ++i) pL[i] = (aB[i] != 0);
			}
		}
		else if(uType == DASPROP_INT){
			/* double, not int64: a count that turns every expression it
			   touches into integer arithmetic is a trap in MATLAB, and no
			   property is a number past 2^53 */
			int64_t aI[PROP_ITEMS];
			if((n = DasProp_toInts(pProp, aI, PROP_ITEMS)) == nItems){
				double aD[PROP_ITEMS];
				for(int i = 0; i < n; ++i) aD[i] = (double)aI[i];
				pA = doubleRow(aD, n);
			}
		}
		else if(uType == DASPROP_REAL){
			double aD[PROP_ITEMS];
			if((n = DasProp_toDoubles(pProp, aD, PROP_ITEMS)) == nItems) pA = doubleRow(aD, n);
		}
		else if(uType == DASPROP_DATETIME){
			int64_t aT[PROP_ITEMS];
			if((n = DasProp_toTt2ks(pProp, aT, PROP_ITEMS)) == nItems){
				pA = mxCreateNumericMatrix(1, (mwSize)n, mxINT64_CLASS, mxREAL);
				memcpy(mxGetData(pA), aT, (size_t)n * sizeof(int64_t));
				*pbTime = true;
			}
		}
		if(pA != NULL) return pA;
		das3mex_clearErr();   /* das2C logged the bad conversion, the text follows */
	}

	if(!bMulti || (nItems < 1)) return mx_str(sVal);

	/* A set or range of strings.  No item is longer than the whole. */
	size_t uLen = strlen(sVal) + 1;
	char** psItems = (char**)mxCalloc((size_t)nItems, sizeof(char*));
	for(int i = 0; i < nItems; ++i) psItems[i] = (char*)mxCalloc(uLen, 1);
	int nGot = DasProp_toStrs(pProp, psItems, (size_t)nItems, uLen);
	if(nGot < 0) nGot = 0;
	mxArray* pC = mxCreateCellMatrix(1, (mwSize)nGot);
	for(int i = 0; i < nGot; ++i) mxSetCell(pC, (mwIndex)i, mxCreateString(psItems[i]));
	for(int i = 0; i < nItems; ++i) mxFree(psItems[i]);
	mxFree(psItems);
	return pC;
}

/* The properties a descriptor holds itself, as an array of records: name,
 * value, units.  Those of its parents are in the parents' arrays, once.
 *
 * A record's name is a value, not a field name.  Properties are data the
 * stream carries, named however its author liked; as field names they
 * would have to be bent into MATLAB identifiers and would read like part
 * of the program.  It is also the form ncinfo and h5info give attributes
 * in, and one that a MAT file read by another program still holds.
 * das3.prop() looks one up. */
static mxArray* propsToMx(const DasDesc* pDesc)
{
	const char* aF[] = {"name", "value", "units"};
	size_t uProps = DasDesc_numProps(pDesc);
	size_t uValid = 0;
	for(size_t u = 0; u < uProps; ++u){
		const DasProp* pProp = DasDesc_propAt(pDesc, u);
		if((pProp != NULL) && DasProp_isValid(pProp)) ++uValid;
	}
	mxArray* pA = mxCreateStructMatrix((mwSize)uValid, 1, 3, aF);
	mwIndex iAt = 0;
	for(size_t u = 0; (u < uProps) && (iAt < uValid); ++u){
		const DasProp* pProp = DasDesc_propAt(pDesc, u);
		if((pProp == NULL) || !DasProp_isValid(pProp)) continue;
		bool bTime = false;
		mxSetField(pA, iAt, "name", mx_str(DasProp_name(pProp)));
		mxSetField(pA, iAt, "value", propValue(pProp, &bTime));
		DasUnits units = DasProp_units(pProp);
		mxSetField(pA, iAt, "units", mx_str(bTime ? "TT2000" : (units ? units : "")));
		++iAt;
	}
	return pA;
}

/* ************************************************************************* */
/* Shapes */

/* The widest a dataset gets along one index, for an index whose extent
 * varies with the ones before it.  Walks every position of those, which
 * for the usual case, records of differing length, is one call a record. */
static ptrdiff_t maxLenAt(const DasDs* pDs, int iTarget, ptrdiff_t* pAddr, int iDepth)
{
	ptrdiff_t nHere = DasDs_lengthIn(pDs, iDepth, pAddr);
	if(iDepth == iTarget) return nHere;
	ptrdiff_t nMax = 0;
	for(ptrdiff_t n = 0; n < nHere; ++n){
		pAddr[iDepth] = n;
		ptrdiff_t nLen = maxLenAt(pDs, iTarget, pAddr, iDepth + 1);
		if(nLen > nMax) nMax = nLen;
	}
	pAddr[iDepth] = 0;
	return nMax;
}

/* The shape of the rectangle the dataset fits in */
static int realShape(const DasDs* pDs, ptrdiff_t* pShape)
{
	int nRank = DasDs_shape(pDs, pShape);
	for(int i = 0; i < nRank; ++i){
		if(pShape[i] >= 0) continue;
		ptrdiff_t aAddr[DASIDX_MAX] = DASIDX_INIT_BEGIN;
		pShape[i] = maxLenAt(pDs, i, aAddr, 0);
		if(pShape[i] < 0) pShape[i] = 0;
	}
	return nRank;
}

/* ************************************************************************* */
/* Letting go of das2C's arrays as they are copied
 *
 * An array may be read by more than one variable: a reference and the
 * center the das2 reader made of it, or two variables mapping parts of
 * one array.  So the readers of each are counted first, a dimension at a
 * time, and an array's values are freed when the last dimension reading
 * it is done.  Only the values go.  The DasAry stays in its dataset, shape
 * and all, with nothing behind it; the rule this depends on is that no
 * variable is read after its dimension is finished. */

typedef struct {
	DasAry* pAry;
	int nReaders;
	bool bCounted;    /* some variable read it; one nothing reads is left alone */
} ary_use;

/* Add nBy to the count of every array a variable takes values from.  An
 * operation takes them from its operands' arrays, however deep.  A sequence
 * or a constant takes them from nowhere. */
static void countReads(const DasVar* pVar, ary_use* pUse, size_t uArys, int nBy)
{
	if(pVar == NULL) return;
	const DasAry* pAry = DasVar_ary(pVar);
	if(pAry != NULL){
		for(size_t u = 0; u < uArys; ++u){
			if(pUse[u].pAry != pAry) continue;
			pUse[u].nReaders += nBy;
			pUse[u].bCounted = true;
			break;
		}
		return;
	}
	if(DasVar_isBin(pVar)){
		countReads(DasVarBin_left(pVar), pUse, uArys, nBy);
		countReads(DasVarBin_right(pVar), pUse, uArys, nBy);
	}
}

static void countDim(const DasDim* pDim, ary_use* pUse, size_t uArys, int nBy)
{
	size_t uVars = DasDim_numVars(pDim);
	for(size_t u = 0; u < uVars; ++u) countReads(DasDim_varAt(pDim, u), pUse, uArys, nBy);
}

/* A dimension is done: free what it was the last to read.  das2C hands
 * over the buffer and from then on will not free it itself. */
static void letGo(const DasDim* pDim, ary_use* pUse, size_t uArys)
{
	countDim(pDim, pUse, uArys, -1);
	for(size_t u = 0; u < uArys; ++u){
		if((pUse[u].pAry == NULL) || !pUse[u].bCounted || (pUse[u].nReaders > 0)) continue;
		size_t uLen = 0, uOffset = 0;
		uint8_t* pBuf = DasAry_disownData(pUse[u].pAry, &uLen, &uOffset);
		if(pBuf != NULL) free(pBuf);
		pUse[u].pAry = NULL;
	}
}

/* ************************************************************************* */
/* Values
 *
 * Every converter below is handed its values in das2C's order, last index
 * fastest, and an array to fill whose sizes are those indices backwards.
 * The two orders are then the same walk through memory, so element u of
 * one is element u of the other and nothing is rearranged. */

#define TT2K_FILL INT64_MIN    /* as CDF has it */

static bool isTimeVar(das_vt vt, DasUnits units)
{
	return (vt == DASVT_TIME) || ((units != NULL) && DasUnits_isTimePoint(units));
}

static mxClassID classOf(das_vt vt)
{
	switch(vt){
	case DASVT_UBYTE:  return mxUINT8_CLASS;
	case DASVT_BYTE:   return mxINT8_CLASS;
	case DASVT_USHORT: return mxUINT16_CLASS;
	case DASVT_SHORT:  return mxINT16_CLASS;
	case DASVT_UINT:   return mxUINT32_CLASS;
	case DASVT_INT:    return mxINT32_CLASS;
	case DASVT_ULONG:  return mxUINT64_CLASS;
	case DASVT_LONG:   return mxINT64_CLASS;
	case DASVT_FLOAT:  return mxSINGLE_CLASS;
	case DASVT_DOUBLE: return mxDOUBLE_CLASS;
	default:           return mxUNKNOWN_CLASS;
	}
}

/* ************************************************************************* */
/* The parts of one value
 *
 * Vectors, positions and rotations are made whole on the way out: every
 * component of the system present, in the system's canonical order.  What
 * an absent component holds is das2C's to say, dasvecsys_dirDefault(), and
 * a rotation has no absent elements.  The component system is kept,
 * spherical stays spherical; only the order and the count change.
 *
 * Any other value with parts, a tensor say, is copied as it is stored. */

#define PARTS_MAX DASFORMROT_MATRIX

typedef struct {
	int nIntr;                    /* dimensions the parts take here, 0 for none */
	mwSize aIntr[DASIDX_MAX];     /* their sizes, in MATLAB's order */
	int nIn;                      /* numbers in one value as das2C holds it */
	int nOut;                     /* numbers in one value here */
	bool bWhole;                  /* the parts are rearranged on the way out */
	uint8_t aSlot[PARTS_MAX];     /* where stored number i goes */
	double aDefault[PARTS_MAX];   /* what a slot holds when nothing is sent */
	uint8_t uVecSys;              /* a whole vector or position: DASVECSYS_ code */
	int nRotSys;                  /* a whole rotation: DASFORMROT_ code */
} parts_t;

/* A rotation's sysorder= as slots.  das2C keeps the parsed order to itself
 * but gives the parameter as the stream spells it, "1;2;3;0", and has
 * already refused one that is not a full ordering. */
static bool orderOf(const DasForm* pForm, int nElems, uint8_t* pSlot)
{
	for(int i = 0; i < nElems; ++i) pSlot[i] = (uint8_t)i;
	const char* s = DasForm_param(pForm, "sysorder", NULL);
	if((s == NULL) || (s[0] == '\0')) return true;

	unsigned int uSeen = 0;
	for(int i = 0; i < nElems; ++i){
		char* pEnd = NULL;
		long nAt = strtol(s, &pEnd, 10);
		if((pEnd == s) || (nAt < 0) || (nAt >= nElems) || (uSeen & (1u << nAt))) return false;
		uSeen |= (1u << nAt);
		pSlot[i] = (uint8_t)nAt;
		s = pEnd;
		while((*s == ';') || (*s == ' ')) ++s;
	}
	return (*s == '\0');
}

/* How a variable's values are laid out along their parts, here and in
 * das2C.  False for an internal shape das2C cannot give a size for.
 *
 * A vector or rotation whose shape is not what its kind calls for is left
 * as stored rather than refused: das2C validates these on the way in, so
 * that is a stream this code does not understand, not one to guess at. */
static bool partsOf(const DasVar* pVar, parts_t* pParts)
{
	memset(pParts, 0, sizeof(parts_t));

	/* The bytes of a string are the value, not parts of it, and a complex
	   value's two numbers are one by the time it is in MATLAB */
	das_vt vt = DasVar_vt(pVar);
	if((vt == DASVT_TEXT) || (vt == DASVT_BYTESEQ) || DasVar_hasForm(pVar, DASFORM_CPLX))
		return true;

	ptrdiff_t aIntr[DASIDX_MAX] = DASIDX_INIT_UNUSED;
	int nIntr = DasVar_intrShape(pVar, aIntr);
	if(nIntr < 1) return true;

	/* das2C's innermost indices, so backwards they come first */
	pParts->nIn = 1;
	for(int i = nIntr - 1; i >= 0; --i){
		if(aIntr[i] < 1) return false;
		pParts->aIntr[pParts->nIntr++] = (mwSize)aIntr[i];
		pParts->nIn *= (int)aIntr[i];
	}
	pParts->nOut = pParts->nIn;

	const DasForm* pForm = DasVar_form(pVar);
	const uint8_t* pDirs = NULL;
	uint8_t uSys = 0;
	if(DasVar_hasForm(pVar, DASFORM_VEC)){
		pDirs = DasFormVec_dirs(pForm);
		uSys = DasFormVec_sysId(pForm);
	}
	else if(DasVar_hasForm(pVar, DASFORM_POS)){
		pDirs = DasFormPos_dirs(pForm);
		uSys = DasFormPos_sysId(pForm);
	}

	if(pDirs != NULL){
		if((nIntr != 1) || (aIntr[0] > 3)) return true;
		unsigned int uSeen = 0;
		for(int i = 0; i < pParts->nIn; ++i){
			if((pDirs[i] > 2) || (uSeen & (1u << pDirs[i]))) return true;
			uSeen |= (1u << pDirs[i]);
			pParts->aSlot[i] = pDirs[i];
		}
		for(int d = 0; d < 3; ++d) pParts->aDefault[d] = dasvecsys_dirDefault(uSys, d);
		pParts->bWhole = true;
		pParts->uVecSys = uSys;
		pParts->nOut = 3;
		pParts->aIntr[0] = 3;
		return true;
	}

	if(DasVar_hasForm(pVar, DASFORM_ROT)){
		int nSys = DasFormRot_sysId(pForm);
		bool bFits = (nSys == DASFORMROT_QUAT) ? ((nIntr == 1) && (aIntr[0] == 4))
			: ((nSys == DASFORMROT_MATRIX) && (nIntr == 2) && (aIntr[0] == 3) && (aIntr[1] == 3));
		if(bFits && orderOf(pForm, nSys, pParts->aSlot)){
			pParts->bWhole = true;
			pParts->nRotSys = nSys;
		}
	}
	return true;
}

/* Fill becomes NaN in floating point arrays: it is what every MATLAB
 * function already takes to mean "no value", and a plot of -1e31 is no
 * use to anyone.  Integer arrays have no such value and keep theirs.
 * NaN equals nothing, itself included, so a stream with no fill of its
 * own leaves the loop nothing to find. */
#define COPY_LOOP_NAN(T) do{ \
	const T* pS = (const T*)pMem; T* pD = (T*)mxGetData(pA); \
	T fill = (pFill != NULL) ? *((const T*)pFill) : (T)NAN; \
	for(size_t u = 0; u < uCount; ++u){ \
		T v = pS[u]; \
		pD[u] = (v == fill) ? (T)NAN : v; \
	} \
}while(0)

/* What marks no data in an array of numbers once it is in MATLAB */
static mxArray* fillToMx(das_vt vt, mxClassID nClass, const uint8_t* pFill)
{
	mxArray* pA = NULL;
	if((vt == DASVT_FLOAT) || (vt == DASVT_DOUBLE)){
		pA = mxCreateNumericMatrix(1, 1, nClass, mxREAL);
		if(vt == DASVT_FLOAT) *((float*)mxGetData(pA)) = NAN;
		else                  *((double*)mxGetData(pA)) = NAN;
	}
	else if(pFill != NULL){
		pA = mxCreateNumericMatrix(1, 1, nClass, mxREAL);
		memcpy(mxGetData(pA), pFill, dasvt_size(vt));
	}
	return pA;
}

/* Numbers, in the stream's own type */
static mxArray* numbersToMx(
	das_vt vt, const uint8_t* pMem, const uint8_t* pFill, int nDims,
	const mwSize* pDims, size_t uCount, mxArray** ppFill
){
	mxClassID nClass = classOf(vt);
	if(nClass == mxUNKNOWN_CLASS) return NULL;

	mxArray* pA = mxCreateUninitNumericArray((mwSize)nDims, (mwSize*)pDims, nClass, mxREAL);

	switch(vt){
	case DASVT_FLOAT:  COPY_LOOP_NAN(float);  break;
	case DASVT_DOUBLE: COPY_LOOP_NAN(double); break;
	default:           memcpy(mxGetData(pA), pMem, uCount * dasvt_size(vt)); break;
	}

	*ppFill = fillToMx(vt, nClass, pFill);
	return pA;
}

/* The same with a value's parts put in canonical order and the absent
 * ones filled in, see partsOf().  A default is written before what was
 * sent, so a component that came as fill reads as no data, not as the
 * default. */
#define PARTS_LOOP_NAN(T) do{ \
	const T* pS = (const T*)pMem; T* pD = (T*)mxGetData(pA); \
	T fill = (pFill != NULL) ? *((const T*)pFill) : (T)NAN; \
	T aDef[PARTS_MAX]; \
	for(int c = 0; c < nOut; ++c) aDef[c] = (T)pParts->aDefault[c]; \
	for(size_t u = 0; u < uVals; ++u, pS += nIn, pD += nOut){ \
		for(int c = 0; c < nOut; ++c) pD[c] = aDef[c]; \
		for(int c = 0; c < nIn; ++c){ \
			T v = pS[c]; \
			pD[pParts->aSlot[c]] = (v == fill) ? (T)NAN : v; \
		} \
	} \
}while(0)

#define PARTS_LOOP(T) do{ \
	const T* pS = (const T*)pMem; T* pD = (T*)mxGetData(pA); \
	T aDef[PARTS_MAX]; \
	for(int c = 0; c < nOut; ++c) aDef[c] = (T)pParts->aDefault[c]; \
	for(size_t u = 0; u < uVals; ++u, pS += nIn, pD += nOut){ \
		for(int c = 0; c < nOut; ++c) pD[c] = aDef[c]; \
		for(int c = 0; c < nIn; ++c) pD[pParts->aSlot[c]] = pS[c]; \
	} \
}while(0)

static mxArray* partsToMx(
	das_vt vt, const uint8_t* pMem, const uint8_t* pFill, const parts_t* pParts,
	int nDims, const mwSize* pDims, size_t uVals, mxArray** ppFill
){
	mxClassID nClass = classOf(vt);
	if(nClass == mxUNKNOWN_CLASS) return NULL;
	int nIn = pParts->nIn;
	int nOut = pParts->nOut;

	mxArray* pA = mxCreateUninitNumericArray((mwSize)nDims, (mwSize*)pDims, nClass, mxREAL);

	switch(vt){
	case DASVT_FLOAT:  PARTS_LOOP_NAN(float);  break;
	case DASVT_DOUBLE: PARTS_LOOP_NAN(double); break;
	case DASVT_UBYTE:  PARTS_LOOP(uint8_t);    break;
	case DASVT_BYTE:   PARTS_LOOP(int8_t);     break;
	case DASVT_USHORT: PARTS_LOOP(uint16_t);   break;
	case DASVT_SHORT:  PARTS_LOOP(int16_t);    break;
	case DASVT_UINT:   PARTS_LOOP(uint32_t);   break;
	case DASVT_INT:    PARTS_LOOP(int32_t);    break;
	case DASVT_ULONG:  PARTS_LOOP(uint64_t);   break;
	case DASVT_LONG:   PARTS_LOOP(int64_t);    break;
	default: mxDestroyArray(pA); return NULL;
	}

	*ppFill = fillToMx(vt, nClass, pFill);
	return pA;
}

/* Complex numbers, as MATLAB's own.
 *
 * A stream sends one as two numbers, real and imaginary or magnitude and
 * phase, and das2C holds what was sent.  MATLAB has a complex type that
 * every function understands, so both become that; form.system still says
 * which the stream held.  Polar goes through das2C's conversion (phase is
 * degrees, always), so what a polar value means is settled in one place.
 * Fill or NaN in either part makes the whole value NaN. */
static mxArray* complexToMx(
	das_vt vt, uint8_t uSys, const uint8_t* pMem, const uint8_t* pFill,
	int nDims, const mwSize* pDims, size_t uCount, mxArray** ppFill
){
	size_t uSz = dasvt_size(vt);
	if(uSz == 0) return NULL;
	bool bSingle = (vt == DASVT_FLOAT);
	mxClassID nClass = bSingle ? mxSINGLE_CLASS : mxDOUBLE_CLASS;

	mxArray* pA = mxCreateUninitNumericArray((mwSize)nDims, (mwSize*)pDims, nClass, mxCOMPLEX);
	void* pRe = mxGetData(pA);
	void* pIm = mxGetImagData(pA);

	for(size_t u = 0; u < uCount; ++u){
		const uint8_t* pPair = pMem + 2*u*uSz;
		double aIn[2] = {NAN, NAN};
		double aOut[2] = {NAN, NAN};
		bool bOk = true;
		for(int i = 0; i < 2; ++i){
			const uint8_t* pVal = pPair + (size_t)i*uSz;
			if(((pFill != NULL) && (memcmp(pVal, pFill, uSz) == 0)) ||
			   !daset_toDouble((das_et)vt, pVal, aIn + i) || isnan(aIn[i]))
				bOk = false;
		}
		if(bOk){
			if(uSys == DASCPLXSYS_POLAR){
				if(!dascplxsys_toRect(uSys, aIn, aOut)){ aOut[0] = NAN; aOut[1] = NAN; das3mex_clearErr(); }
			}
			else{ aOut[0] = aIn[0]; aOut[1] = aIn[1]; }
		}
		if(bSingle){
			((float*)pRe)[u] = (float)aOut[0];
			((float*)pIm)[u] = (float)aOut[1];
		}
		else{
			((double*)pRe)[u] = aOut[0];
			((double*)pIm)[u] = aOut[1];
		}
	}

	*ppFill = mxCreateNumericMatrix(1, 1, nClass, mxREAL);
	if(bSingle) *((float*)mxGetData(*ppFill)) = NAN;
	else        *((double*)mxGetData(*ppFill)) = NAN;
	return pA;
}

/* Times, from whatever the stream held to TT2000 */
static mxArray* timesToMx(
	das_vt vt, DasUnits units, const uint8_t* pMem, const uint8_t* pFill,
	int nDims, const mwSize* pDims, size_t uCount, mxArray** ppFill
){
	size_t uSz = dasvt_size(vt);
	if(uSz == 0) return NULL;

	mxArray* pA = mxCreateUninitNumericArray((mwSize)nDims, (mwSize*)pDims, mxINT64_CLASS, mxREAL);
	int64_t* pD = (int64_t*)mxGetData(pA);

	bool bTt2k = (vt == DASVT_LONG) && (units == DASUNITS_TT2000);
	for(size_t u = 0; u < uCount; ++u){
		const uint8_t* pVal = pMem + u*uSz;
		int64_t nTt = TT2K_FILL;
		if((pFill != NULL) && (memcmp(pVal, pFill, uSz) == 0)){
			/* stays fill */
		}
		else if(bTt2k){
			nTt = *((const int64_t*)pVal);
		}
		else if(vt == DASVT_TIME){
			nTt = DasTime_toTt2k((const DasTime*)pVal);
			if(nTt == DASTIME_TT2K_ILLEGAL) nTt = TT2K_FILL;
		}
		else{
			double rVal = 0.0;
			DasTime dt;
			if(daset_toDouble((das_et)vt, pVal, &rVal) && !isnan(rVal) &&
			   (DasTime_fromPoint(&dt, rVal, units) == DAS_OKAY)){
				nTt = DasTime_toTt2k(&dt);
				if(nTt == DASTIME_TT2K_ILLEGAL) nTt = TT2K_FILL;
			}
		}
		pD[u] = nTt;
	}

	*ppFill = mxCreateNumericMatrix(1, 1, mxINT64_CLASS, mxREAL);
	*((int64_t*)mxGetData(*ppFill)) = TT2K_FILL;
	return pA;
}

/* Text, squared off by das2C so that every string has the same room, the
 * last array index.  The pad reads as the end of the string.
 *
 * A cell array of char, not a string array: a string array saved to a MAT
 * file is an object only MATLAB can open, and what comes out of here is
 * meant to be savable for other programs.  string() converts it. */
static mxArray* textToMx(
	const DasAry* pAry, int nDims, const mwSize* pDims, size_t uCount
){
	das_vt vt = DasAry_vt(pAry);
	if((vt != DASVT_UBYTE) && (vt != DASVT_BYTE)) return NULL;
	ptrdiff_t nHave = 0;
	const uint8_t* pMem = DasAry_valsIn(pAry, vt, DAS_ADDR0, &nHave);
	if((pMem == NULL) || (nHave < 0) || (uCount == 0) || (((size_t)nHave % uCount) != 0)) return NULL;
	size_t uRoom = (size_t)nHave / uCount;

	mxArray* pC = mxCreateCellArray((mwSize)nDims, (mwSize*)pDims);
	char* sOne = (char*)mxCalloc(uRoom + 1, 1);
	for(size_t u = 0; u < uCount; ++u){
		memcpy(sOne, pMem + u*uRoom, uRoom);
		sOne[uRoom] = '\0';
		mxSetCell(pC, (mwIndex)u, mxCreateString(sOne));
	}
	mxFree(sOne);
	return pC;
}

/* Runs of bytes, each its own length: a cell array of uint8 rows.  The
 * array is in das2C's natural, ragged shape here; squaring off would lose
 * where each run ends, no byte value being free to mean "not data". */
static mxArray* blobsToMx(
	const DasAry* pAry, int nDims, const mwSize* pDims, size_t uCount
){
	ptrdiff_t aShape[DASIDX_MAX] = DASIDX_INIT_UNUSED;
	int nAryRank = DasAry_shape(pAry, aShape);
	int nAddr = nAryRank - 1;
	size_t uItems = 1;
	for(int i = 0; i < nAddr; ++i){
		if(aShape[i] < 0) return NULL;    /* ragged above the runs too */
		uItems *= (size_t)aShape[i];
	}
	if((nAddr < 1) || (uItems != uCount)) return NULL;

	mxArray* pC = mxCreateCellArray((mwSize)nDims, (mwSize*)pDims);
	ptrdiff_t aAddr[DASIDX_MAX] = DASIDX_INIT_BEGIN;
	for(size_t u = 0; u < uCount; ++u){
		ptrdiff_t nLen = 0;
		const uint8_t* pRun = DasAry_valsIn(pAry, DasAry_vt(pAry), nAddr, aAddr, &nLen);
		if(nLen < 0){ das3mex_clearErr(); nLen = 0; }
		mxArray* pRow = mxCreateNumericMatrix(1, (mwSize)nLen, mxUINT8_CLASS, mxREAL);
		if((pRun != NULL) && (nLen > 0)) memcpy(mxGetData(pRow), pRun, (size_t)nLen);
		mxSetCell(pC, (mwIndex)u, pRow);

		/* on to the next run, last index fastest */
		for(int i = nAddr - 1; i >= 0; --i){
			if(++aAddr[i] < aShape[i]) break;
			aAddr[i] = 0;
		}
	}
	return pC;
}

/* A variable's values over the whole dataset.
 *
 * Each index the variable ignores is pinned to one position, which is
 * where the sizes of 1 come from, and das2C is asked for the rest squared
 * off: records of differing length are padded with fill to the longest.
 * das2C drops a pinned index from what it returns; a size of 1 put back
 * in its place changes no element's position.
 *
 * pDsShape is in das2C's order, as everything is until the sizes MATLAB
 * will see are written down.
 *
 * NULL after das2C logged why not, or with nothing logged for a kind of
 * value this code does not convert. */
static mxArray* valuesToMx(
	const DasVar* pVar, const parts_t* pParts, int nRank, const ptrdiff_t* pDsShape,
	mxArray** ppFill
){
	*ppFill = NULL;
	ptrdiff_t aMin[DASIDX_MAX] = DASIDX_INIT_BEGIN;
	ptrdiff_t aMax[DASIDX_MAX] = DASIDX_INIT_BEGIN;
	mwSize aDims[2*DASIDX_MAX];
	int nDims = 0;
	size_t uCount = 1;
	for(int i = 0; i < nRank; ++i){
		aMax[i] = DasVar_isDegenerate(pVar, i) ? 1 : pDsShape[i];
		uCount *= (size_t)aMax[i];
	}

	das_vt vtVar = DasVar_vt(pVar);
	bool bText = (vtVar == DASVT_TEXT);
	bool bBlob = (vtVar == DASVT_BYTESEQ);

	/* A complex number is two numbers in the stream and one here */
	uint8_t uCplx = DasVar_hasForm(pVar, DASFORM_CPLX) ? DasFormCplx_sysId(DasVar_form(pVar)) : 0;
	size_t uRead = uCount;
	if(uCplx != 0){
		ptrdiff_t aIntr[DASIDX_MAX] = DASIDX_INIT_UNUSED;
		if((DasVar_intrShape(pVar, aIntr) != 1) || (aIntr[0] != 2)) return NULL;
		uRead = uCount * 2;
	}

	/* The parts of one value come first.  das2C may hold fewer numbers for
	   a value than go out, a vector sent as one angle say. */
	size_t uVals = uCount;
	if(pParts->nIntr > 0){
		for(int i = 0; i < pParts->nIntr; ++i) aDims[nDims++] = pParts->aIntr[i];
		uCount = uVals * (size_t)pParts->nOut;
		uRead = uVals * (size_t)pParts->nIn;
	}
	for(int i = nRank - 1; i >= 0; --i) aDims[nDims++] = (mwSize)aMax[i];

	/* mxCreate wants two sizes at least.  One index alone is a column, as
	   it is to MATLAB itself: sizes of 1 are what follows the last index */
	while(nDims < 2) aDims[nDims++] = 1;

	/* Nothing to read is not something das2C will make an array of */
	if(uCount == 0){
		if(bText || bBlob) return mxCreateCellArray((mwSize)nDims, aDims);
		mxClassID nClass = isTimeVar(vtVar, DasVar_units(pVar)) ? mxINT64_CLASS : classOf((das_vt)DasVar_et(pVar));
		if(nClass == mxUNKNOWN_CLASS) nClass = mxDOUBLE_CLASS;
		return mxCreateNumericArray((mwSize)nDims, aDims, nClass, mxREAL);
	}

	/* One plain number is a "rank 0 array" to das2C, which it will not
	   make.  It comes as a datum instead: a constant, or a dataset of one
	   record. */
	if((uCount == 1) && !bText && !bBlob && (pParts->nIntr == 0)){
		DasDatum dm;
		uint8_t aWork[128];
		DasByteSeq work = {aWork, sizeof(aWork)};
		if((DasVar_datumAt(pVar, aMin, work, &dm) != 0) || DasDatum_isNull(&dm)) return NULL;
		if(isTimeVar(dm.vt, dm.units))
			return timesToMx(dm.vt, dm.units, dm.bytes, NULL, nDims, aDims, 1, ppFill);
		return numbersToMx(dm.vt, dm.bytes, NULL, nDims, aDims, 1, ppFill);
	}

	dropAry();
	if(bBlob) g_pAry = new_DasAry_subset(pVar, nRank, aMin, aMax, NULL);
	else      g_pAry = new_DasAry_subsetQube(pVar, nRank, aMin, aMax, NULL);
	if(g_pAry == NULL) return NULL;

	mxArray* pA = NULL;
	if(bText)      pA = textToMx(g_pAry, nDims, aDims, uCount);
	else if(bBlob) pA = blobsToMx(g_pAry, nDims, aDims, uCount);
	else{
		das_vt vt = DasAry_vt(g_pAry);
		DasUnits units = DasAry_units(g_pAry);
		ptrdiff_t nHave = 0;
		const uint8_t* pMem = DasAry_valsIn(g_pAry, vt, DAS_ADDR0, &nHave);
		const uint8_t* pFill = DasAry_fill(g_pAry);
		if((pMem != NULL) && (nHave >= 0) && ((size_t)nHave == uRead)){
			if(uCplx != 0)
				pA = complexToMx(vt, uCplx, pMem, pFill, nDims, aDims, uCount, ppFill);
			else if(isTimeVar(vt, units))
				pA = timesToMx(vt, units, pMem, pFill, nDims, aDims, uCount, ppFill);
			else if(pParts->bWhole)
				pA = partsToMx(vt, pMem, pFill, pParts, nDims, aDims, uVals, ppFill);
			else
				pA = numbersToMx(vt, pMem, pFill, nDims, aDims, uCount, ppFill);
		}
		else if(nHave >= 0){
			daslog_errorf("das2C gave %td values where %zu were expected", nHave, uRead);
		}
	}
	dropAry();
	return pA;
}

/* ************************************************************************* */
/* Variables, dimensions, datasets */

/* The formalism: what kind of quantity the numbers are and what is needed
 * to interpret them, a vector's frame say.  The kind, then its parameters
 * by name, then info: das2C's own account of the component system, which
 * is where the conventions live (which angle is which, what an absent
 * component holds, which way a rotation goes).  Composite values take
 * explaining, and the explanation travels with the values.
 *
 * sysorder= is left out of a whole value's parameters, since it describes
 * an order the values are no longer in.  info is '' for a complex number:
 * das2C's text describes the two numbers of the stream and here it is one
 * MATLAB complex. */
static mxArray* formToMx(const DasVar* pVar, const parts_t* pParts)
{
	mxArray* pS = emptyStruct();
	const DasForm* pForm = DasVar_form(pVar);
	putField(pS, "kind", mx_str(pForm ? DasForm_kind(pForm) : ""));
	int nParams = DasForm_numParams(pForm);
	for(int i = 0; i < nParams; ++i){
		DasFormParamBuf buf;
		const DasProp* pParam = DasForm_paramAt(pForm, i, &buf);
		if(pParam == NULL) continue;
		if(pParts->bWhole && (strcmp(DasProp_name(pParam), "sysorder") == 0)) continue;
		bool bTime = false;
		putField(pS, DasProp_name(pParam), propValue(pParam, &bTime));
	}

	const char* sInfo = NULL;
	if(DasVar_hasForm(pVar, DASFORM_VEC))      sInfo = dasvecsys_info(DasFormVec_sysId(pForm));
	else if(DasVar_hasForm(pVar, DASFORM_POS)) sInfo = dasvecsys_info(DasFormPos_sysId(pForm));
	else if(DasVar_hasForm(pVar, DASFORM_ROT)) sInfo = dasrotsys_info(DasFormRot_sysId(pForm));
	putField(pS, "info", mx_str(sInfo));
	return pS;
}

/* What each component is called.  Laid out as the components are, a
 * column for a vector and 3 x 3 for a matrix, so that comps{c} names
 * values(c,...) and comps{J,I} names values(J,I,...).  {} for a scalar
 * and for a kind of value whose parts have no names.
 *
 * Twice over: comps holds names that can be typed on any keyboard,
 * 'theta', and symbols what a plot label wants, the Greek letter.  They
 * differ only for a vector or position; das2C has one set for the rest. */
static mxArray* compsToMx(const DasVar* pVar, const parts_t* pParts, bool bSymbols)
{
	if(pParts->nIntr < 1) return mxCreateCellMatrix(1, 0);

	mwSize aDims[DASIDX_MAX + 1];
	int nDims = 0;
	for(int i = 0; i < pParts->nIntr; ++i) aDims[nDims++] = pParts->aIntr[i];
	while(nDims < 2) aDims[nDims++] = 1;

	mxArray* pC = mxCreateCellArray((mwSize)nDims, aDims);
	bool bAny = false;
	if(pParts->uVecSys != 0){
		for(int d = 0; d < 3; ++d){
			const char* sName = bSymbols ? dasvecsys_dirSym(pParts->uVecSys, d)
			                             : dasvecsys_dirName(pParts->uVecSys, d);
			if((sName != NULL) && (sName[0] != '\0')) bAny = true;
			mxSetCell(pC, (mwIndex)d, mx_str(sName));
		}
	}
	else{
		/* das2C answers by storage slot; a whole rotation's slot i is
		   element aSlot[i] here */
		for(int i = 0; i < pParts->nIn; ++i){
			const char* sSym = DasVar_compSym(pVar, i);
			if((sSym != NULL) && (sSym[0] != '\0')) bAny = true;
			mxSetCell(pC, (mwIndex)(pParts->bWhole ? pParts->aSlot[i] : i), mx_str(sSym));
		}
	}
	if(!bAny){
		mxDestroyArray(pC);
		return mxCreateCellMatrix(1, 0);
	}
	return pC;
}

static mxArray* varToMx(
	const DasDs* pDs, const DasDim* pDim, const char* sRole, const DasVar* pVar,
	int nRank, const ptrdiff_t* pDsShape, bool bDerived
){
	const char* aF[] = {
		"values", "varies", "intern", "extern", "units", "fill", "type", "form",
		"comps", "symbols", "derived", "props"
	};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);

	parts_t parts;
	bool bParts = partsOf(pVar, &parts);

	/* Which of the dataset's indices the variable depends on, the positive
	   of DasVar_isDegenerate(), in MATLAB's order as shape is: the last
	   flag is for the record index.  The size of values says the same
	   thing until the dataset itself is one long along an index, and then
	   a size of 1 could mean either. */
	mxArray* pVaries = mxCreateLogicalMatrix(1, (mwSize)nRank);
	for(int i = 0; i < nRank; ++i)
		mxGetLogicals(pVaries)[nRank - 1 - i] = !DasVar_isDegenerate(pVar, i);
	mxSetField(pS, 0, "varies", pVaries);

	das_vt vt = DasVar_vt(pVar);
	DasUnits units = DasVar_units(pVar);
	bool bTime = isTimeVar(vt, units);

	mxArray* pFill = NULL;
	mxArray* pVals = bParts ? valuesToMx(pVar, &parts, nRank, pDsShape, &pFill) : NULL;
	if(pVals == NULL){
		/* One variable that will not convert should not cost the user the
		   rest of the stream */
		const char* sWhy = das3mex_lastErr();
		das3mex_warn("%s %s.%s was not read, its values are left empty.  %s",
			DasDs_name(pDs), DasDim_name(pDim), sRole,
			sWhy[0] ? sWhy : "This kind of value is not converted yet.");
		das3mex_clearErr();
		dropAry();
		pVals = mxCreateDoubleMatrix(0, 0, mxREAL);
		memset(&parts, 0, sizeof(parts_t));
	}
	mxSetField(pS, 0, "values", pVals);

	/* The size of values in two pieces, the parts of one value and the
	   dataset's indices, with every size present: MATLAB drops sizes of 1
	   from the end of an array, and a one before the end could be either. */
	mxArray* pIntern = mxCreateDoubleMatrix(1, (mwSize)parts.nIntr, mxREAL);
	for(int i = 0; i < parts.nIntr; ++i) mxGetPr(pIntern)[i] = (double)parts.aIntr[i];
	mxSetField(pS, 0, "intern", pIntern);
	mxArray* pExtern = mxCreateDoubleMatrix(1, (mwSize)nRank, mxREAL);
	for(int i = 0; i < nRank; ++i)
		mxGetPr(pExtern)[nRank - 1 - i] = DasVar_isDegenerate(pVar, i) ? 1.0 : (double)pDsShape[i];
	mxSetField(pS, 0, "extern", pExtern);

	/* A vector's units are those of its lengths: angles are degrees in
	   every das stream.  A stream sending angles alone has no length to
	   give units for and may say degrees instead; the radius filled in for
	   it is a bare 1, a unit vector, and so the units are none. */
	if((parts.uVecSys != 0) && (parts.uVecSys != DASVECSYS_CART) && DasUnits_isAngle(units))
		units = NULL;
	mxSetField(pS, 0, "units", mx_str(bTime ? "TT2000" : (units ? units : "")));
	mxSetField(pS, 0, "fill", pFill ? pFill : mxCreateDoubleMatrix(0, 0, mxREAL));
	/* das2C's names for the last two are C's, char* and ubyte* */
	const char* sType = dasvt_name(vt);
	if(bTime) sType = "time";
	else if(vt == DASVT_TEXT) sType = "text";
	else if(vt == DASVT_BYTESEQ) sType = "bytes";
	mxSetField(pS, 0, "type", mx_str(sType));
	mxSetField(pS, 0, "form", formToMx(pVar, &parts));
	mxSetField(pS, 0, "comps", compsToMx(pVar, &parts, false));
	mxSetField(pS, 0, "symbols", compsToMx(pVar, &parts, true));
	mxSetField(pS, 0, "derived", mxCreateLogicalScalar(bDerived));
	mxSetField(pS, 0, "props", propsToMx((const DasDesc*)pVar));
	return pS;
}

static mxArray* dimToMx(const DasDs* pDs, DasDim* pDim, int nRank, const ptrdiff_t* pDsShape)
{
	const char* aF[] = {"name", "physdim", "axis", "primary", "props", "roles"};
	mxArray* pS = mx_struct(sizeof(aF)/sizeof(aF[0]), aF);
	mxSetField(pS, 0, "name", mx_str(DasDim_name(pDim)));
	mxSetField(pS, 0, "physdim", mx_str(DasDim_physDim(pDim)));

	int nAxes = DasDim_numAxes(pDim);
	mxArray* pAxes = mxCreateCellMatrix(1, (mwSize)(nAxes > 0 ? nAxes : 0));
	for(int i = 0; i < nAxes; ++i) mxSetCell(pAxes, (mwIndex)i, mx_str(DasDim_axisSymAt(pDim, i)));
	mxSetField(pS, 0, "axis", pAxes);
	mxSetField(pS, 0, "primary", mxCreateLogicalScalar(DasDim_isPrimeCoord(pDim)));
	mxSetField(pS, 0, "props", propsToMx((const DasDesc*)pDim));

	/* The roles are fields of the dimension itself, dim.center, and listed
	   here too, under the names they got, for code that loops over them */
	size_t uVars = DasDim_numVars(pDim);
	bool bSum = (DasDim_var(pDim, DASDIM_ROLE_CENTER) == NULL) &&
	            (DasDim_var(pDim, DASDIM_ROLE_REF) != NULL) &&
	            (DasDim_var(pDim, DASDIM_ROLE_OFFSET) != NULL);
	mxArray* pRoles = mxCreateCellMatrix(1, (mwSize)(uVars + (bSum ? 1 : 0)));
	mwIndex iRole = 0;
	for(size_t u = 0; u < uVars; ++u){
		const DasVar* pVar = DasDim_varAt(pDim, u);
		const char* sRole = DasDim_roleAt(pDim, u);
		if((pVar == NULL) || (sRole == NULL)) continue;
		const char* sField = putField(pS, sRole, varToMx(pDs, pDim, sRole, pVar, nRank, pDsShape, false));
		mxSetCell(pRoles, iRole++, mxCreateString(sField));
	}

	/* A coordinate given as reference + offset has no array of its own to
	   plot against, so the sum is made here, as das3_csv makes it.  It is
	   as large as the data: a day of 2 kHz waveforms is over a GB of time
	   tags.  The parts stay, they are what the stream said. */
	if(bSum){
		dropSum();
		g_pSum = new_DasVarBin(DasDim_var(pDim, DASDIM_ROLE_REF), '+', DasDim_var(pDim, DASDIM_ROLE_OFFSET));
		if(g_pSum != NULL){
			const char* sField = putField(pS, DASDIM_ROLE_CENTER,
				varToMx(pDs, pDim, DASDIM_ROLE_CENTER, g_pSum, nRank, pDsShape, true));
			mxSetCell(pRoles, iRole++, mxCreateString(sField));
			dropSum();
		}
		else{
			das3mex_warn("%s %s has a reference and an offset that would not add.  %s",
				DasDs_name(pDs), DasDim_name(pDim), das3mex_lastErr());
			das3mex_clearErr();
		}
	}
	/* Roles skipped leave empty cells at the end; trim to what was set */
	if(iRole < mxGetNumberOfElements(pRoles)) mxSetN(pRoles, iRole);
	mxSetField(pS, 0, "roles", pRoles);
	return pS;
}

static mxArray* dimsToMx(
	DasDs* pDs, das_dimtype nType, int nRank, const ptrdiff_t* pDsShape,
	ary_use* pUse, size_t uArys
){
	mxArray* pS = emptyStruct();
	size_t uDims = DasDs_numDims(pDs, nType);
	for(size_t u = 0; u < uDims; ++u){
		DasDim* pDim = DasDs_dimAt(pDs, u, nType);
		if(pDim == NULL) continue;

		/* Coordinates are what code finds its way around a dataset by, and
		   one server's Time is another's time, so their fields are lower
		   case.  Data names are the instrument team's and are left alone:
		   B_scse is not b_scse.  The dimension's name field has the
		   stream's spelling either way. */
		char sName[DASID_SZ];
		snprintf(sName, sizeof(sName), "%s", DasDim_name(pDim) ? DasDim_name(pDim) : "");
		if(nType == DASDIMTYPE_COORD)
			for(char* p = sName; *p != '\0'; ++p)
				if((*p >= 'A') && (*p <= 'Z')) *p = (char)(*p - 'A' + 'a');
		putField(pS, sName, dimToMx(pDs, pDim, nRank, pDsShape));
		letGo(pDim, pUse, uArys);
	}
	return pS;
}

static const char* g_aDsFields[] = {
	"name", "group", "id", "rank", "shape", "plot", "props", "coords", "data"
};
#define DS_FIELDS ((int)(sizeof(g_aDsFields)/sizeof(g_aDsFields[0])))

static void dsToMx(const DasStream* pSd, DasDs* pDs, mxArray* pA, mwIndex iAt)
{
	ptrdiff_t aShape[DASIDX_MAX] = DASIDX_INIT_BEGIN;
	int nRank = realShape(pDs, aShape);

	mxSetField(pA, iAt, "name", mx_str(DasDs_name(pDs)));
	mxSetField(pA, iAt, "group", mx_str(DasDs_group(pDs)));
	mxSetField(pA, iAt, "id", mxCreateDoubleScalar((double)DasStream_pktId(pSd, (const DasDesc*)pDs)));
	mxSetField(pA, iAt, "rank", mxCreateDoubleScalar((double)nRank));
	/* Backwards, as the arrays are: the last entry counts records */
	mxArray* pShape = mxCreateDoubleMatrix(1, (mwSize)nRank, mxREAL);
	for(int i = 0; i < nRank; ++i) mxGetPr(pShape)[nRank - 1 - i] = (double)aShape[i];
	mxSetField(pA, iAt, "shape", pShape);
	mxSetField(pA, iAt, "plot", mx_str(DasDs_plot(pDs)));
	mxSetField(pA, iAt, "props", propsToMx((const DasDesc*)pDs));

	/* Who reads which array, counted before anything is let go */
	size_t uArys = DasDs_numArys(pDs);
	ary_use* pUse = (ary_use*)mxCalloc(uArys + 1, sizeof(ary_use));
	for(size_t u = 0; u < uArys; ++u) pUse[u].pAry = DasDs_aryAt(pDs, u);
	const das_dimtype aTypes[] = {DASDIMTYPE_COORD, DASDIMTYPE_DATA};
	for(int t = 0; t < 2; ++t){
		size_t uDims = DasDs_numDims(pDs, aTypes[t]);
		for(size_t u = 0; u < uDims; ++u){
			const DasDim* pDim = DasDs_dimAt(pDs, u, aTypes[t]);
			if(pDim != NULL) countDim(pDim, pUse, uArys, 1);
		}
	}

	mxSetField(pA, iAt, "coords", dimsToMx(pDs, DASDIMTYPE_COORD, nRank, aShape, pUse, uArys));
	mxSetField(pA, iAt, "data", dimsToMx(pDs, DASDIMTYPE_DATA, nRank, aShape, pUse, uArys));
	mxFree(pUse);
}

/* ************************************************************************* */
/* Streams */

DasStream* mxds_readStream(DasXport* pX)
{
	if(pX == NULL) return NULL;
	DasIO* pIn = new_DasIO("das3mat", pX, "r");
	if(pIn == NULL){
		del_DasXport(pX);
		return NULL;
	}
	/* das2 packets come up as datasets, every record is kept, and a value
	   in a format das2C has no decoder for, an embedded image say, comes
	   through as its bytes instead of stopping the read */
	DasIO_setModel(pIn, DASIOMODEL_V3);
	DasIO_setEmbedAsBytes(pIn, true);
	DasIO_setAccum(pIn, true);

	DasStream* pSd = NULL;
	if(DasIO_readAll(pIn) == DAS_OKAY){
		pSd = DasIO_takeStream(pIn);
		if(pSd == NULL) daslog_errorf("%s", "The input ended before a stream header was read");
	}
	del_DasIO(pIn);
	return pSd;
}

mxArray* mxds_toMx(DasStream* pSd)
{
	mxds_begin();
	g_pSd = pSd;

	const char* aTop[] = {"stream", "datasets"};
	mxArray* pTop = mx_struct(2, aTop);

	const char* aHdr[] = {"type", "version", "props"};
	mxArray* pHdr = mx_struct(3, aHdr);
	mxSetField(pHdr, 0, "type", mx_str(DasStream_typeToStr(DasStream_type(pSd))));
	mxSetField(pHdr, 0, "version", mx_str(DasStream_verToStr(DasStream_ver(pSd))));
	mxSetField(pHdr, 0, "props", propsToMx((const DasDesc*)pSd));
	mxSetField(pTop, 0, "stream", pHdr);

	size_t uSets = DasStream_numDesc(pSd, DASDESCTYPE_DS);
	mxArray* pSets = mxCreateStructMatrix((mwSize)uSets, 1, DS_FIELDS, g_aDsFields);
	mwIndex iAt = 0;
	DasDesc* pDesc = NULL;
	while(((pDesc = DasStream_nextDesc(pSd, pDesc, DASDESCTYPE_DS)) != NULL) && (iAt < uSets))
		dsToMx(pSd, (DasDs*)pDesc, pSets, iAt++);
	mxSetField(pTop, 0, "datasets", pSets);

	mxds_begin();   /* frees the stream */
	return pTop;
}

mxArray* mxds_read(const char* sFile)
{
	DasXport* pX = new_DasXport_file(sFile, "r");
	if(pX == NULL) das3mex_raise(ERRID_IO, NULL);
	DasStream* pSd = mxds_readStream(pX);
	if(pSd == NULL) das3mex_raise(ERRID_IO, sFile);
	return mxds_toMx(pSd);
}

/* ************************************************************************* */
/* TT2000 and MATLAB's datetime
 *
 * das3mat runs on R2020b, whose datetime cannot be made from TT2000.  So
 * the leap second arithmetic is done here, by das2C, on every release,
 * and MATLAB is handed UTC as POSIX seconds in two parts: whole seconds
 * and the fraction.  One double holds either exactly, and neither holds
 * both: a nanosecond is lost in 1.7e9 seconds.  datetime adds the two
 * without losing it.
 *
 * POSIX time has no leap seconds, so 23:59:60.5 has no number of its own.
 * It is given the one for 00:00:00.5 of the next day, which is what
 * datetime would show for it in any case. */

#define JDN_1970 2440588

mxArray* mxds_tt2kToPosix(const mxArray* pIn)
{
	if(!mxIsInt64(pIn) || mxIsComplex(pIn))
		das3mex_fail(ERRID_ARG, "TT2000 times are int64");
	size_t uCount = mxGetNumberOfElements(pIn);
	const int64_t* pTt = (const int64_t*)mxGetData(pIn);

	mxArray* pSec = mxCreateUninitNumericArray(mxGetNumberOfDimensions(pIn),
		(mwSize*)mxGetDimensions(pIn), mxDOUBLE_CLASS, mxREAL);
	mxArray* pFrac = mxCreateUninitNumericArray(mxGetNumberOfDimensions(pIn),
		(mwSize*)mxGetDimensions(pIn), mxDOUBLE_CLASS, mxREAL);
	double* pS = mxGetPr(pSec);
	double* pF = mxGetPr(pFrac);

	for(size_t u = 0; u < uCount; ++u){
		if((pTt[u] == TT2K_FILL) || (pTt[u] == DASTIME_TT2K_ILLEGAL)){
			pS[u] = NAN; pF[u] = 0.0;     /* datetime makes NaT of it */
			continue;
		}
		int nYr, nMon, nDay, nHr, nMin, nSec;
		int32_t nNano;
		DasTime_tt2kToUtc(pTt[u], &nYr, &nMon, &nDay, &nHr, &nMin, &nSec, &nNano);
		double rDays = (double)(DasTime_utcToJdn(nYr, nMon, nDay) - JDN_1970);
		pS[u] = rDays*86400.0 + nHr*3600.0 + nMin*60.0 + nSec;
		pF[u] = nNano * 1.0e-9;
	}
	mxArray* pC = mxCreateCellMatrix(1, 2);
	mxSetCell(pC, 0, pSec);
	mxSetCell(pC, 1, pFrac);
	return pC;
}

mxArray* mxds_posixToTt2k(const mxArray* pSec, const mxArray* pFrac)
{
	if(!mxIsDouble(pSec) || !mxIsDouble(pFrac) || mxIsComplex(pSec) || mxIsComplex(pFrac) ||
	   (mxGetNumberOfElements(pSec) != mxGetNumberOfElements(pFrac)))
		das3mex_fail(ERRID_ARG, "posix2tt2k takes whole seconds and fractions, doubles of one size");
	size_t uCount = mxGetNumberOfElements(pSec);
	const double* pS = mxGetPr(pSec);
	const double* pF = mxGetPr(pFrac);

	mxArray* pOut = mxCreateUninitNumericArray(mxGetNumberOfDimensions(pSec),
		(mwSize*)mxGetDimensions(pSec), mxINT64_CLASS, mxREAL);
	int64_t* pTt = (int64_t*)mxGetData(pOut);

	for(size_t u = 0; u < uCount; ++u){
		pTt[u] = TT2K_FILL;
		if(!isfinite(pS[u]) || !isfinite(pF[u])) continue;

		double rDays = floor(pS[u] / 86400.0);
		double rInDay = pS[u] - rDays*86400.0;
		int nHr = (int)(rInDay / 3600.0);
		int nMin = (int)((rInDay - nHr*3600.0) / 60.0);
		int nSec = (int)(rInDay - nHr*3600.0 - nMin*60.0);
		double rNano = floor(pF[u]*1.0e9 + 0.5);
		if((rNano < 0.0) || (rNano > 2.0e9) || (fabs(rDays) > 1.0e6)) continue;

		/* The calendar date from a day count: DasTime_fromPoint() knows the
		   way and a whole number of days is exact in a double */
		DasTime dt;
		if(DasTime_fromPoint(&dt, rDays*86400.0, DASUNITS_T1970) != DAS_OKAY){
			das3mex_clearErr();
			continue;
		}
		int64_t nTt = 0;
		if(DasTime_utcToTt2k(dt.year, dt.month, dt.mday, nHr, nMin, nSec, (int32_t)rNano, &nTt) == DAS_OKAY)
			pTt[u] = nTt;
		else
			das3mex_clearErr();
	}
	return pOut;
}

/* Time text to TT2000, by das2C's parser, so that das3.tt2000 takes what
 * every das program takes: a day of year, a missing time of day.  One bad
 * string fails the call, naming it. */
mxArray* mxds_strToTt2k(const mxArray* pCell)
{
	if(!mxIsCell(pCell)) das3mex_fail(ERRID_ARG, "str2tt2k takes a cell array of text");
	size_t uCount = mxGetNumberOfElements(pCell);
	mxArray* pOut = mxCreateUninitNumericArray(mxGetNumberOfDimensions(pCell),
		(mwSize*)mxGetDimensions(pCell), mxINT64_CLASS, mxREAL);
	int64_t* pTt = (int64_t*)mxGetData(pOut);

	for(size_t u = 0; u < uCount; ++u){
		char sTime[128];
		DasTime dt;
		pTt[u] = TT2K_FILL;
		if(!mx_cellStr(pCell, u, sTime, sizeof(sTime)))
			das3mex_fail(ERRID_ARG, "Item %zu is not text", u + 1);
		if(sTime[0] == '\0') continue;       /* no time given, no time back */
		if(!DasTime_fromStr(&dt, sTime) ||
		   ((pTt[u] = DasTime_toTt2k(&dt)) == DASTIME_TT2K_ILLEGAL))
			das3mex_fail(ERRID_ARG, "'%s' is not a time das3 can read", sTime);
	}
	return pOut;
}
