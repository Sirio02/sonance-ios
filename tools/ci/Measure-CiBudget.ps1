#Requires -Version 5.1
<#
.SYNOPSIS
  Read-only CI budget measurement for reports/ci-budget.md (SPEC 16, ADR 0002, ADR 0020 "runner queue speed").

.DESCRIPTION
  Reads GitHub Actions runs and jobs with the GitHub CLI (already authenticated by the user; read-only API
  calls) and prints Markdown:
    - runs per workflow and conclusion;
    - job minutes per runner OS (each job rounded up to the minute, as GitHub counts them);
    - push-to-green for successful CI push runs (latest attempt started -> last job completed): median, p90, max;
    - queue wait per job (job created -> started), by OS: median, p90, max;
    - cancelled runs (superseded or runner capacity).
  Nothing is written to the repo; redirect the output if needed.

.EXAMPLE
  powershell -NoProfile -File tools/ci/Measure-CiBudget.ps1 -Since 2026-11-30
#>
[CmdletBinding()]
param(
    [string]$Since = '2026-11-01',
    [int]$Limit = 400,
    [string]$Repo
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $Repo) { $Repo = (& gh repo view --json nameWithOwner -q .nameWithOwner).Trim() }
$sinceDate = [datetimeoffset]::Parse($Since)

function ConvertTo-Time($value) {
    if ($null -eq $value -or "$value" -eq '') { return $null }
    if ($value -is [datetime]) { return [datetimeoffset]$value.ToUniversalTime() }
    return [datetimeoffset]::Parse("$value", [Globalization.CultureInfo]::InvariantCulture)
}

function Get-Stats([double[]]$values) {
    if ($values.Count -eq 0) { return 'n/a' }
    $s = @($values | Sort-Object)
    $median = if ($s.Count % 2) { $s[($s.Count - 1) / 2] } else { ($s[$s.Count / 2 - 1] + $s[$s.Count / 2]) / 2 }
    $p90 = $s[[Math]::Min($s.Count - 1, [int][Math]::Ceiling(0.9 * $s.Count) - 1)]
    return ('median {0:0.0} min, p90 {1:0.0} min, max {2:0.0} min (n={3})' -f $median, $p90, $s[-1], $s.Count)
}

# Windows PowerShell 5.1 emits a JSON array as one object: parse first, then enumerate.
$parsed = (& gh run list --repo $Repo --limit $Limit --json databaseId,workflowName,event,status,conclusion,createdAt,startedAt,headBranch) -join "`n" |
    ConvertFrom-Json
$runs = @($parsed) | Where-Object { (ConvertTo-Time $_.createdAt) -ge $sinceDate -and $_.status -eq 'completed' }

$minutes = @{ macOS = 0; Linux = 0 }
$queue = @{ macOS = [System.Collections.Generic.List[double]]::new(); Linux = [System.Collections.Generic.List[double]]::new() }
$pushToGreen = [System.Collections.Generic.List[double]]::new()
$byWorkflow = @{}
$jobMinutes = @{}

foreach ($run in $runs) {
    $key = "$($run.workflowName), $($run.conclusion)"
    $byWorkflow[$key] = 1 + ($(if ($byWorkflow.ContainsKey($key)) { $byWorkflow[$key] } else { 0 }))
    $jobs = @(((& gh api "repos/$Repo/actions/runs/$($run.databaseId)/jobs?per_page=100") -join "`n" | ConvertFrom-Json).jobs)
    $lastCompleted = $null
    foreach ($job in $jobs) {
        if ($job.conclusion -eq 'skipped') { continue }   # e.g. the UI smoke on push: no runner, no minutes
        $started = ConvertTo-Time $job.started_at
        $completed = ConvertTo-Time $job.completed_at
        $created = ConvertTo-Time $job.created_at
        if ($null -eq $started -or $null -eq $completed -or $completed -lt $started) { continue }
        $os = if (@($job.labels) -match 'macos') { 'macOS' } else { 'Linux' }
        $billed = [Math]::Ceiling(($completed - $started).TotalSeconds / 60)
        $minutes[$os] += $billed
        $jobKey = "$os, $($job.name)"
        if (-not $jobMinutes.ContainsKey($jobKey)) { $jobMinutes[$jobKey] = [System.Collections.Generic.List[double]]::new() }
        $jobMinutes[$jobKey].Add(($completed - $started).TotalMinutes)
        if ($null -ne $created -and $started -ge $created) { $queue[$os].Add(($started - $created).TotalMinutes) }
        if ($null -eq $lastCompleted -or $completed -gt $lastCompleted) { $lastCompleted = $completed }
    }
    if ($run.workflowName -eq 'CI' -and $run.event -eq 'push' -and $run.conclusion -eq 'success' -and $null -ne $lastCompleted) {
        # From the start of the latest attempt: a re-run must not count the wait before it.
        $pushToGreen.Add(($lastCompleted - (ConvertTo-Time $run.startedAt)).TotalMinutes)
    }
}

"## CI budget ($Repo, completed runs since $Since)"
''
"Runs: $($runs.Count)"
''
'| Workflow, conclusion | Runs |'
'|---|---|'
foreach ($k in ($byWorkflow.Keys | Sort-Object)) { "| $k | $($byWorkflow[$k]) |" }
''
'| Runner | Job minutes (rounded up per job) |'
'|---|---|'
"| macOS | $($minutes.macOS) |"
"| Linux | $($minutes.Linux) |"
''
'| Job | Duration |'
'|---|---|'
foreach ($k in ($jobMinutes.Keys | Sort-Object)) { "| $k | $(Get-Stats $jobMinutes[$k].ToArray()) |" }
''
"Push-to-green (CI, push, success): $(Get-Stats $pushToGreen.ToArray())"
''
"Queue wait macOS: $(Get-Stats $queue.macOS.ToArray())"
''
"Queue wait Linux: $(Get-Stats $queue.Linux.ToArray())"
