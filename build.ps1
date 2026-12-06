param(
    [string]$SourceModDir = $env:SOURCEMOD_DIR,
    [string]$Output = (Join-Path $PSScriptRoot "plugins\bot_random_skins.smx")
)

$ErrorActionPreference = "Stop"

if (-not $SourceModDir) {
    throw "Set SOURCEMOD_DIR to the SourceMod 'addons/sourcemod' directory, or pass -SourceModDir."
}

$compiler = Join-Path $SourceModDir "scripting\spcomp64.exe"
if (-not (Test-Path $compiler)) {
    $compiler = Join-Path $SourceModDir "scripting\spcomp.exe"
}
if (-not (Test-Path $compiler)) {
    throw "SourcePawn compiler not found under '$SourceModDir\scripting'."
}

$includeDir = Join-Path $SourceModDir "scripting\include"
$source = Join-Path $PSScriptRoot "scripting\bot_random_skins.sp"

New-Item -ItemType Directory -Force -Path (Split-Path $Output) | Out-Null

& $compiler -i $includeDir -o $Output $source
exit $LASTEXITCODE
