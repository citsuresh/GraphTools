<#
.SYNOPSIS
Runs linked-source CLI regressions against the Debug Builder and Query binaries.
.DESCRIPTION
Run dotnet build GraphTools.slnx first. Uses a temporary copy of a two-project
fixture, tests full/incremental/diff/query paths, and removes its temporary files.
No test framework or additional NuGet packages are required.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$sourceRoot = Split-Path -Parent $PSScriptRoot
$wrapper = Join-Path $sourceRoot 'tools\Invoke-GraphTools.ps1'
$temp = Join-Path ([IO.Path]::GetTempPath()) ('graphtools-linked-' + [guid]::NewGuid().ToString('N'))
$assertions = 0
$runId = 'LinkedSources.SharedApi.Run()'
$hitId = 'LinkedSources.SharedTarget.Hit()'

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "Assertion failed: $Message" }
    $script:assertions++
}

function Invoke-Tool([string]$Tool, [string[]]$ToolArguments) {
    $stderr = Join-Path $temp 'stderr.log'
    $savedPreference = $ErrorActionPreference
    try {
        # Native stderr notes are not failures on Windows PowerShell 5.1.
        $ErrorActionPreference = 'Continue'
        $output = & $wrapper -Tool $Tool -- @ToolArguments 2> $stderr | Out-String
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $savedPreference
    }
    if ($exitCode -ne 0) {
        throw "$Tool exited with code ${exitCode}: $output $(Get-Content -LiteralPath $stderr -Raw)"
    }
    return $output
}

function Read-Json([string]$Path) {
    return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Write-Json([string]$Path, $Value) {
    $Value | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $Path
}

function Assert-Graph($Graph, [string]$TargetId) {
    Assert-True (@($Graph.nodes).Count -eq 8) 'one node per stable ID (8 fixture symbols)'
    Assert-True (@($Graph.nodes | Group-Object id | Where-Object Count -gt 1).Count -eq 0) 'no duplicate IDs'
    Assert-True (@($Graph.edges).Count -eq 4) 'duplicate edges removed but two separate shared call sites retained'
    foreach ($node in $Graph.nodes) {
        $expected = if ($node.id -match '^LinkedSources.Shared') { 'ProjectA,ProjectB' }
                    elseif ($node.id -match '^LinkedSources.ConsumerA') { 'ProjectA' } else { 'ProjectB' }
        Assert-True (($node.projects -join ',') -ceq $expected) "all owners for $($node.id)"
        Assert-True ($node.projects -ccontains $node.project) "legacy project retained for $($node.id)"
    }
    $calls = @($Graph.edges | Where-Object { $_.sourceId -ceq $runId -and $_.targetId -ceq $TargetId })
    Assert-True ($calls.Count -eq 2) 'both shared call sites retained'
    Assert-True (@($calls.line | Select-Object -Unique).Count -eq 2) 'call-site lines remain distinct'
}

function Assert-Queries([string]$GraphPath, [string]$TargetId) {
    $all = @((Invoke-Tool Query @('--graph', $GraphPath, '--list-symbols') | ConvertFrom-Json))
    Assert-True ($all.Count -eq 8) 'list-symbols returns unique IDs'
    foreach ($project in 'ProjectA', 'ProjectB') {
        $listed = @((Invoke-Tool Query @('--graph', $GraphPath, '--list-symbols', '--project', $project) | ConvertFrom-Json))
        Assert-True ($listed.Count -eq 6) "six symbols listed for $project, including linked source"
        Assert-True (@($listed | Where-Object id -CEQ $runId).Count -eq 1) "shared method listed once for $project"
        Assert-True (@($listed | Where-Object id -CEQ $TargetId).Count -eq 1) "shared target listed for $project"
    }
    $missing = @((Invoke-Tool Query @('--graph', $GraphPath, '--list-symbols', '--project', 'Missing') | ConvertFrom-Json))
    Assert-True ($missing.Count -eq 0) 'unknown project remains empty'
    $symbol = Invoke-Tool Query @('--graph', $GraphPath, '--symbol', $runId) | ConvertFrom-Json
    Assert-True ($symbol.node.id -ceq $runId) 'symbol ID unchanged'
    Assert-True (($symbol.node.projects -join ',') -ceq 'ProjectA,ProjectB') 'symbol query retains both owners'
    Assert-True ($symbol.incomingEdgeCount -eq 2 -and $symbol.outgoingEdgeCount -eq 2) 'edge counts normalized'
    $callers = @((Invoke-Tool Query @('--graph', $GraphPath, '--symbol', $runId, '--direction', 'callers') | ConvertFrom-Json))
    Assert-True ($callers.Count -eq 2) 'callers from both projects'
    Assert-True (($callers.source.id | Sort-Object) -join ',' -ceq 'LinkedSources.ConsumerA.Call(),LinkedSources.ConsumerB.Call()') 'exact caller IDs'
    $callees = @((Invoke-Tool Query @('--graph', $GraphPath, '--symbol', $runId, '--direction', 'callees') | ConvertFrom-Json))
    Assert-True ($callees.Count -eq 2) 'callees preserve distinct call sites'
    Assert-True (@($callees | Where-Object { $_.target.id -ceq $TargetId -and $_.target.startLine -gt 0 }).Count -eq 2) 'callees resolve target declarations'
}

function Assert-EmptyDiff($Diff) {
    foreach ($property in 'addedNodes', 'removedNodes', 'modifiedNodes', 'addedEdges', 'removedEdges') {
        Assert-True (@($Diff.$property).Count -eq 0) "no spurious $property"
    }
}

New-Item -ItemType Directory -Path $temp | Out-Null
try {
    foreach ($tool in 'Builder', 'Query') {
        Assert-True (Test-Path -LiteralPath (Join-Path $sourceRoot "GraphTools.$tool\bin\Debug\net8.0\GraphTools.$tool.exe")) "$tool built"
    }
    Copy-Item -LiteralPath (Join-Path $sourceRoot 'tests\fixtures\LinkedSources') -Destination $temp -Recurse
    $solution = Join-Path $temp 'LinkedSources\LinkedSources.slnx'
    & dotnet build $solution --nologo -v q -p:NuGetAudit=false
    if ($LASTEXITCODE -ne 0) { throw "Fixture build failed with exit code $LASTEXITCODE" }

    $fullPath = Join-Path $temp 'full-graph.json'
    Invoke-Tool Builder @('--solution', $solution, '--output', $fullPath, '--mode', 'full') | Out-Null
    $full = Read-Json $fullPath
    Assert-Graph $full $hitId
    Assert-Queries $fullPath $hitId
    Assert-True (Test-Path -LiteralPath (Join-Path $temp 'project-dependencies.json')) 'dependency output name unchanged'
    Write-Host 'PASS: full build, callers/callees, and project listings for both owners'

    # Reconstruct the old format: one linked node per project, no projects list.
    $legacy = Read-Json $fullPath
    $legacy.nodes = @($full.nodes | ForEach-Object {
        $original = $_
        foreach ($project in $original.projects) {
            $copy = $original | ConvertTo-Json -Depth 10 | ConvertFrom-Json
            $copy.project = $project
            $copy.PSObject.Properties.Remove('projects')
            $copy
        }
    })
    $legacy.edges = @($full.edges) + @($full.edges)
    $legacyPath = Join-Path $temp 'legacy.json'
    Write-Json $legacyPath $legacy
    Assert-True ($legacy.nodes.Count -eq 12) 'legacy fixture really contains duplicate IDs'
    Assert-Queries $legacyPath $hitId
    Write-Host 'PASS: legacy duplicate-ID graph queries and project listings'

    $diffPath = Join-Path $temp 'diff.json'
    Invoke-Tool Builder @('--diff', $legacyPath, $fullPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Invoke-Tool Builder @('--diff', $legacyPath, $legacyPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Write-Host 'PASS: diff accepts duplicate IDs in either input with no spurious changes'

    $mixed = Read-Json $legacyPath
    $mixedSharedNode = @($mixed.nodes | Where-Object id -CEQ $runId)[0]
    $mixedSharedNode | Add-Member -NotePropertyName projects -NotePropertyValue @('ProjectB', 'ProjectA', 'ProjectB')
    $mixedPath = Join-Path $temp 'mixed.json'
    Write-Json $mixedPath $mixed
    Assert-Queries $mixedPath $hitId
    Invoke-Tool Builder @('--diff', $mixedPath, $fullPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Write-Host 'PASS: overlapping projects lists merge with legacy primary owners'

    $nullProjects = Read-Json $legacyPath
    $nullSharedNode = @($nullProjects.nodes | Where-Object id -CEQ $runId)[0]
    $nullSharedNode | Add-Member -NotePropertyName projects -NotePropertyValue $null
    $nullPath = Join-Path $temp 'null-projects.json'
    Write-Json $nullPath $nullProjects
    Assert-Queries $nullPath $hitId
    $normalizedNullPath = Join-Path $temp 'normalized-null-projects.json'
    Invoke-Tool Builder @('--solution', $solution, '--output', $normalizedNullPath, '--mode', 'incremental', '--graph', $nullPath) | Out-Null
    $normalizedNull = Read-Json $normalizedNullPath
    Assert-True (@($normalizedNull.nodes | Where-Object { $null -eq $_.projects }).Count -eq 0) 'every merged node has non-null projects'
    Assert-Graph $normalizedNull $hitId
    Invoke-Tool Builder @('--diff', $nullPath, $fullPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Write-Host 'PASS: explicit null projects normalize to non-null lists with all owners retained'

    $singleOwner = Read-Json $fullPath
    foreach ($node in $singleOwner.nodes | Where-Object id -Like 'LinkedSources.Shared*') {
        $node.project = 'ProjectA'
        $node.projects = @('ProjectA')
    }
    $singlePath = Join-Path $temp 'single-owner.json'
    Write-Json $singlePath $singleOwner
    Invoke-Tool Builder @('--diff', $fullPath, $singlePath, '--output', $diffPath) | Out-Null
    $ownershipDiff = Read-Json $diffPath
    Assert-True ($ownershipDiff.modifiedNodes.Count -eq 4) 'ownership changes detected for shared symbols'
    Assert-True (@($ownershipDiff.modifiedNodes | Where-Object change -CEQ 'projects changed').Count -eq 4) 'ownership change reason'
    Write-Host 'PASS: diff detects project ownership changes'

    $withoutEdges = Read-Json $fullPath
    $withoutEdges.edges = @()
    $emptyEdgesPath = Join-Path $temp 'empty-edges.json'
    Write-Json $emptyEdgesPath $withoutEdges
    Invoke-Tool Builder @('--diff', $emptyEdgesPath, $legacyPath, '--output', $diffPath) | Out-Null
    Assert-True (@((Read-Json $diffPath).addedEdges).Count -eq 3) 'diff reports each added relationship once'
    Invoke-Tool Builder @('--diff', $legacyPath, $emptyEdgesPath, '--output', $diffPath) | Out-Null
    Assert-True (@((Read-Json $diffPath).removedEdges).Count -eq 3) 'diff reports each removed relationship once'
    Write-Host 'PASS: diff edge deduplication preserves relationship output shape'

    $incrementalPath = Join-Path $temp 'incremental.json'
    $output = Invoke-Tool Builder @('--solution', $solution, '--output', $incrementalPath, '--mode', 'incremental', '--graph', $legacyPath)
    Assert-True ($output.Contains('Detected 0 changed file(s).')) 'no-change incremental exercised'
    Assert-Graph (Read-Json $incrementalPath) $hitId
    Assert-Queries $incrementalPath $hitId
    Invoke-Tool Builder @('--diff', $fullPath, $incrementalPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Write-Host 'PASS: no-change incremental normalizes old graphs without losing owners'

    $sharedPath = Join-Path $temp 'LinkedSources\Shared\SharedApi.cs'
    $changedSource = (Get-Content -LiteralPath $sharedPath -Raw).Replace('Hit()', 'HitChanged()')
    Set-Content -LiteralPath $sharedPath -Value $changedSource
    [IO.File]::SetLastWriteTimeUtc($sharedPath, [DateTime]::UtcNow.AddSeconds(2))
    $changedPath = Join-Path $temp 'changed.json'
    $output = Invoke-Tool Builder @('--solution', $solution, '--output', $changedPath, '--mode', 'incremental', '--graph', $legacyPath)
    Assert-True ($output.Contains('Detected 1 changed file(s).')) 'only linked source changed'
    Assert-True ($output.Contains('Analyzing project 2 of 2:')) 'both owners re-extracted'
    $changedHitId = 'LinkedSources.SharedTarget.HitChanged()'
    $changed = Read-Json $changedPath
    Assert-Graph $changed $changedHitId
    Assert-Queries $changedPath $changedHitId
    Assert-True (@($changed.nodes | Where-Object id -CEQ $hitId).Count -eq 0) 'old shared method removed'
    Invoke-Tool Builder @('--diff', $legacyPath, $changedPath, '--output', $diffPath) | Out-Null
    $changeDiff = Read-Json $diffPath
    Assert-True (($changeDiff.addedNodes -join ',') -ceq $changedHitId) 'exact added method ID'
    Assert-True (($changeDiff.removedNodes -join ',') -ceq $hitId) 'exact removed method ID'
    Assert-True ($changeDiff.addedEdges.Count -eq 1 -and $changeDiff.removedEdges.Count -eq 1) 'one changed call relationship in each direction'
    Write-Host 'PASS: changed linked source incremental, queries and diff'

    $rebuiltPath = Join-Path $temp 'rebuilt.json'
    Invoke-Tool Builder @('--solution', $solution, '--output', $rebuiltPath, '--mode', 'full') | Out-Null
    Assert-Graph (Read-Json $rebuiltPath) $changedHitId
    Invoke-Tool Builder @('--diff', $changedPath, $rebuiltPath, '--output', $diffPath) | Out-Null
    Assert-EmptyDiff (Read-Json $diffPath)
    Write-Host 'PASS: changed incremental graph matches a fresh full build'
    Write-Host "PASS: $assertions assertions"
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}