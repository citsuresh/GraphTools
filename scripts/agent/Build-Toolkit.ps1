<#
.SYNOPSIS
Builds GraphTools in place (Debug) and records what was built in a .built-version marker.
.DESCRIPTION
Used by Install-Skills.ps1 from the Visual-Studio-Copilot-Skills repo, which keeps a clone of this
repo under %USERPROFILE%\.copilot\toolkits\GraphTools and rebuilds it when VERSION or the commit changes.
The skills call tools\Invoke-GraphTools.ps1, which runs GraphTools.<Tool>\bin\Debug\net8.0\*.exe, so
this script builds the Debug configuration to match.
Steps: check a .NET SDK is installed, dotnet build GraphTools.slnx, smoke check (Builder analyzes this
repo's own solution into a temp folder, then Query lists its symbols), then write .built-version.
The marker is written only after every step succeeds, so a failed build is never reported as current.
Modifies only bin/obj under this checkout, a temp folder (removed afterwards) and .built-version.
Exit code 0 on success, 1 on any failure.
.PARAMETER SourceRoot
Root of the GraphTools checkout. Defaults to the folder two levels above this script (resolved in the body, because $PSScriptRoot is empty in a parameter default on Windows PowerShell 5.1).
.PARAMETER SkipSmokeCheck
Skip the Builder/Query smoke check (faster; the exes are then only checked for existence).
.EXAMPLE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\agent\Build-Toolkit.ps1
#>
[CmdletBinding()]
param(
    [string]$SourceRoot,
    [switch]$SkipSmokeCheck
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$Message) {
    Write-Host "BUILD: Failed - $Message" -ForegroundColor Red
    exit 1
}

if (-not $SourceRoot) { $SourceRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot) }
$SourceRoot = (Resolve-Path -LiteralPath $SourceRoot).Path
$versionFile = Join-Path $SourceRoot 'VERSION'
$marker = Join-Path $SourceRoot '.built-version'
$solution = Join-Path $SourceRoot 'GraphTools.slnx'

if (-not (Test-Path -LiteralPath $versionFile)) { Fail "VERSION file not found in $SourceRoot" }
$version = (Get-Content -LiteralPath $versionFile -Raw).Trim()
if ($version -notmatch '^\d+$') { Fail "VERSION must be a whole number, found '$version'" }
if (-not (Test-Path -LiteralPath $solution)) { Fail "GraphTools.slnx not found in $SourceRoot" }

if (-not (Get-Command dotnet -CommandType Application -ErrorAction SilentlyContinue)) {
    Fail 'No .NET SDK found (dotnet is not on PATH). Install a .NET SDK 8 or later, then run again.'
}
$sdks = @(& dotnet --list-sdks 2>$null)
if ($sdks.Count -eq 0) { Fail 'dotnet is installed but no SDK is present (runtime only). Install a .NET SDK 8 or later.' }

$commit = ''
if (Get-Command git -CommandType Application -ErrorAction SilentlyContinue) {
    $commit = ((& git -C $SourceRoot rev-parse HEAD 2>$null) | Out-String).Trim()
}

# A stale marker must not survive a failed build.
if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force }

Write-Host "Building GraphTools version $version (Debug)..." -ForegroundColor Cyan
& dotnet build $solution -c Debug --nologo -v q -p:NuGetAudit=false
if ($LASTEXITCODE -ne 0) { Fail "dotnet build exited with code $LASTEXITCODE" }

$wrapper = Join-Path $SourceRoot 'tools\Invoke-GraphTools.ps1'
foreach ($tool in 'Builder', 'Query') {
    $exe = Join-Path $SourceRoot "GraphTools.$tool\bin\Debug\net8.0\GraphTools.$tool.exe"
    if (-not (Test-Path -LiteralPath $exe)) { Fail "Build succeeded but $exe is missing" }
}

if (-not $SkipSmokeCheck) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('graphtools-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    # The tools may write notes to stderr (for example which MSBuild was registered). On Windows PowerShell 5.1 a redirected native
    # stderr line becomes a terminating error under 'Stop', so the smoke check runs with 'Continue' and judges only exit codes and output.
    $savedPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $graph = Join-Path $tmp 'full-graph.json'
        & $wrapper -Tool Builder -- --solution $solution --output $graph --mode full *> (Join-Path $tmp 'builder.log')
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $graph)) {
            Fail "Smoke check: Builder could not analyze GraphTools.slnx (exit $LASTEXITCODE). See $tmp\builder.log"
        }
        $out = & $wrapper -Tool Query -- --graph $graph --list-symbols --project GraphTools.Core 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0 -or $out.Length -lt 50) {
            Fail "Smoke check: Query returned no symbols (exit $LASTEXITCODE). See $tmp"
        }
        Remove-Item -LiteralPath $tmp -Recurse -Force
    }
    catch {
        $ErrorActionPreference = $savedPreference
        Fail "Smoke check threw: $($_.Exception.Message). Files kept in $tmp"
    }
    $ErrorActionPreference = $savedPreference
}

$json = "{`r`n  `"toolkit`": `"GraphTools`",`r`n  `"version`": $version,`r`n  `"commit`": `"$commit`",`r`n  `"builtUtc`": `"$([DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))`"`r`n}`r`n"
[IO.File]::WriteAllText($marker, $json, (New-Object Text.UTF8Encoding($false)))
Write-Host "BUILD: OK (GraphTools version $version, commit $($commit.Substring(0, [Math]::Min(7, $commit.Length))))" -ForegroundColor Green
exit 0
