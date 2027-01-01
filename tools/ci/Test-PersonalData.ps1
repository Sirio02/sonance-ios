#Requires -Version 5.1
<#
.SYNOPSIS
  Personal-data gate for the PUBLIC repo (SPEC 14/16, review checklist item 5, ADR 0023).

.DESCRIPTION
  Scans every tracked text file and the commit history for personal data:
    - Windows user paths (X:\Users\<name>, X:/Users/<name>) and home paths (/Users/<name>, /home/<name>),
      except the CI runner and placeholders;
    - email addresses, except GitHub noreply and example domains (files, commit
      authors/committers and commit messages);
    - device UDIDs (new 8-16 hex format; 40-hex only on a line that mentions a UDID);
    - private terms (name, Apple ID, ...): one per line in the PRIVATE_TERMS environment variable (a GitHub
      secret in CI) or in tmp/private-terms.txt (git-ignored) locally.

  Prints only "file:line: category", never the matched text: CI logs are public too.
  Runs on Windows PowerShell 5.1 (before a push) and on pwsh 7 (CI). Exit code 1 when anything is found.

.EXAMPLE
  powershell -NoProfile -File tools/ci/Test-PersonalData.ps1
#>
[CmdletBinding()]
param(
    [string]$TermsFile = 'tmp/private-terms.txt',
    [switch]$SkipHistory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# git writes UTF-8; Windows PowerShell 5.1 would decode it with the OEM code page and garble accented file
# names (then skipped as missing) and commit text.
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$root = (& git rev-parse --show-toplevel).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Not inside a git repository.' }
Set-Location -LiteralPath $root

$ic = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
$checks = @(
    @{ Name = 'Windows user path'
       Rx = [regex]::new('\b[A-Za-z]:(\\\\?|/)Users(\\\\?|/)(?!(Public|Default|runner|runneradmin)\b)[A-Za-z0-9._ -]*[A-Za-z0-9]', $ic) },
    @{ Name = 'home path'
       Rx = [regex]::new('(?<![\w.:/])/(Users|home)/(?!(runner|runneradmin|Shared|user|username|me|example|linuxbrew)\b)[A-Za-z0-9._-]+') },
    @{ Name = 'email'
       Rx = [regex]::new('(?<![\w.%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b') },
    @{ Name = 'UDID'
       Rx = [regex]::new('\b[0-9A-F]{8}-[0-9A-F]{16}\b', $ic) }
)
# The last address is the copyright holder's own, in the notice of a bundled font's licence (assets/fonts/OFL-Sacramento.txt):
# the OFL asks for that notice word for word.
$allowedEmail = [regex]::new(
    '(@users\.noreply\.github\.com|^noreply@github\.com|@example\.(com|org|net)|^git@github\.com|' +
    '^astigma@astigmatic\.com|' +
    '\.(png|jpe?g|gif|svg|pdf|swift|m4a|mp3|flac|wav))$', $ic)
$udidContext = [regex]::new('udid', $ic)
$hex40 = [regex]::new('\b[0-9a-f]{40}\b', $ic)

# Private terms: secret in CI, git-ignored file locally. Never printed.
$terms = [System.Collections.Generic.List[string]]::new()
$rawTerms = @()
if ($env:PRIVATE_TERMS) { $rawTerms += ($env:PRIVATE_TERMS -split "`r?`n") }
if (Test-Path -LiteralPath $TermsFile) { $rawTerms += [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $TermsFile)) }
foreach ($t in $rawTerms) {
    $t = $t.Trim()
    if ($t.Length -ge 3 -and -not $t.StartsWith('#')) { $terms.Add($t) }
}

$binaryExt = @('.png', '.jpg', '.jpeg', '.gif', '.ico', '.pdf', '.zip', '.ipa', '.wav', '.mp3', '.m4a', '.flac',
    '.aiff', '.caf', '.car', '.xcresult')
$findings = [System.Collections.Generic.List[string]]::new()

function Test-Line([string]$where, [string]$line) {
    foreach ($c in $checks) {
        foreach ($m in $c.Rx.Matches($line)) {
            if ($c.Name -eq 'email' -and $allowedEmail.IsMatch($m.Value)) { continue }
            $findings.Add("${where}: $($c.Name)")
            break
        }
    }
    if ($udidContext.IsMatch($line) -and $hex40.IsMatch($line)) { $findings.Add("${where}: UDID (40 hex)") }
    foreach ($t in $terms) {
        if ($line.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $findings.Add("${where}: private term"); break }
    }
}

# ---- Tracked files ---------------------------------------------------------------------------------
$files = @(& git -c core.quotepath=off ls-files)
if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed' }
$scanned = 0
foreach ($f in $files) {
    # The file name first, for every file, binaries included (real music file names must never be committed).
    Test-Line "${f}:path" $f
    if ($binaryExt -contains [IO.Path]::GetExtension($f).ToLowerInvariant()) { continue }
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }   # deleted in the working tree
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $f))
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { continue }          # binary
    $scanned++
    $lines = [Text.Encoding]::UTF8.GetString($bytes) -split "`r?`n"
    for ($i = 0; $i -lt $lines.Length; $i++) { Test-Line "${f}:$($i + 1)" $lines[$i] }
}

# ---- Commit history --------------------------------------------------------------------------------
$commits = 0
if (-not $SkipHistory) {
    $log = @(& git log --format='%H%x09%ae%x09%ce%x09%an%x09%cn')
    if ($LASTEXITCODE -ne 0) { throw 'git log failed' }
    foreach ($entry in $log) {
        $commits++
        $p = $entry -split "`t"
        $sha = $p[0].Substring(0, 9)
        foreach ($mail in @($p[1], $p[2])) {
            if (-not $allowedEmail.IsMatch($mail)) { $findings.Add("commit ${sha}: author/committer email is not a noreply address") }
        }
        foreach ($name in @($p[3], $p[4])) {
            foreach ($t in $terms) {
                if ($name.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $findings.Add("commit ${sha}: private term in author/committer name"); break }
            }
        }
    }
    $messages = @(& git log --format='%H%x09%B%x1e')
    $sha = ''
    foreach ($line in $messages) {
        if ($line -match '^([0-9a-f]{40})\t(.*)$') { $sha = $Matches[1].Substring(0, 9); $line = $Matches[2] }
        Test-Line "commit ${sha} message" $line
    }
}

$unique = @($findings | Select-Object -Unique)
Write-Output ("Personal-data check: {0} files, {1} commits, {2} private term(s) loaded, {3} finding(s)." -f `
    $scanned, $commits, $terms.Count, $unique.Count)
foreach ($u in $unique) { Write-Output "  $u" }
if ($terms.Count -eq 0) { Write-Output '  note: no private terms loaded (PRIVATE_TERMS secret or tmp/private-terms.txt).' }
if ($unique.Count -gt 0) { exit 1 }
exit 0
