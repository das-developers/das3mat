##############################################################################
# Print the build record of a das3mat mex file on Windows: where, when and
# with what it was built, and what it asks of a machine that loads it.  The
# Windows partner of build_record.sh, with the same keys.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File build_record.ps1 ^
#      N_ARCH MEXFILE MATLAB_ROOT DAS2C_DIR [OPENSSL_INC]
#
# windows.mak calls this as soon as the mex file is linked, inside the
# Visual C++ build environment, since cl and dumpbin are read from the path.
# Run from the top of the das3mat tree.  Windows PowerShell 5.1 is enough.
#
# Output is "key = value" lines on standard output, ASCII.  das3mat_package.m
# reads them, see the header of build_record.sh.

# History
#
# 2026-12-01  CO 5.5, CP  First version
#
# CF - Claude Fable, CO - Claude Opus, CP - C. Piker

param(
	[Parameter(Mandatory=$true)][string]$Arch,
	[Parameter(Mandatory=$true)][string]$Mex,
	[Parameter(Mandatory=$true)][string]$MatlabRoot,
	[Parameter(Mandatory=$true)][string]$Das2C,
	[string]$SslInc = ''
)

$ErrorActionPreference = 'Stop'

if(-not (Test-Path -LiteralPath $Mex -PathType Leaf)){
	[Console]::Error.WriteLine("build_record.ps1: no mex file at $Mex")
	exit 1
}

function Put([string]$sKey, [string]$sVal){
	[Console]::Out.Write(('{0,-12} = {1}' -f $sKey, $sVal) + "`n")
}

# Native commands whose failure leaves a key empty rather than ending the
# record, as 2>/dev/null does in build_record.sh
function Run([string]$sCmd){
	$s = cmd /c "$sCmd 2>nul"
	if($LASTEXITCODE -ne 0){ return '' }
	return (($s | Out-String).Trim())
}

$sSum = (Get-FileHash -LiteralPath $Mex -Algorithm SHA256).Hash.ToLower()

# A tree hash of src/ identifies the gateway's source whatever else in the
# repository has been committed since.  It is of the last commit, so sources
# edited and not committed are marked.
$sTree = Run 'git rev-parse HEAD:src'
if((Run 'git status --porcelain -- src') -ne ''){ $sTree = "$sTree-dirty" }

$sMatlab = ''
$sVerInfo = Join-Path $MatlabRoot 'VersionInfo.xml'
if(Test-Path -LiteralPath $sVerInfo){
	$m = [regex]::Match((Get-Content -LiteralPath $sVerInfo -Raw), '<release>(.*?)</release>')
	if($m.Success){ $sMatlab = $m.Groups[1].Value }
}

Put 'platform'     $Arch
Put 'mexfile'      (Split-Path -Leaf $Mex)
Put 'sha256'       $sSum
Put 'built'        ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))
Put 'matlab'       $sMatlab
Put 'das3mat'      (Run 'git describe --tags --always --dirty')
Put 'src_tree'     $sTree
Put 'das2c'        (Run "git -C `"$Das2C`" describe --tags --always --dirty")
Put 'das2c_commit' (Run "git -C `"$Das2C`" rev-parse HEAD")

# OpenSSL is named only when it is inside the mex file
$sSslHdr = Join-Path $SslInc 'openssl\opensslv.h'
if(($SslInc -ne '') -and (Test-Path -LiteralPath $sSslHdr)){
	$m = [regex]::Match((Get-Content -LiteralPath $sSslHdr -Raw),
		'#\s*define\s+OPENSSL_VERSION_STR\s+"([^"]*)"')
	if($m.Success){ Put 'openssl' $m.Groups[1].Value }
}

$os = Get-CimInstance Win32_OperatingSystem
Put 'os' ('{0} {1}' -f $os.Caption.Trim(), $os.Version)

# cl prints its banner on stderr when given nothing to do
$sCl = cmd /c 'cl 2>&1' | Select-Object -First 1
Put 'compiler' ([string]$sCl).Trim()

# DLLs to be found at load time, less the ones MATLAB brings itself.  The
# api-ms-win-crt-* names are the Universal C runtime, part of Windows 10 and
# later, and VCRUNTIME140.dll is in every MATLAB's bin folder.
$aNeeds = cmd /c "dumpbin /nologo /dependents `"$Mex`"" |
	Where-Object { $_ -match '^\s+\S+\.dll\s*$' } |
	ForEach-Object { $_.Trim() } |
	Where-Object { $_ -notmatch '^lib(mx|mex|mat)\.dll$' }
Put 'needs' ($aNeeds -join ' ')
