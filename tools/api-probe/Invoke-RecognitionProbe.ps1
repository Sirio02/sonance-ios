<#
.SYNOPSIS
  Spike S0.6 half A: recognize audio files from their file name + exact duration with MusicBrainz and iTunes.

.DESCRIPTION
  For every MP4/M4A file directly in -Path (subfolders are not read):
    1. reads the exact duration (mvhd) and any title/artist tags (ilst), on the PC, no decoding;
    2. cleans the file name (noise, duplicates, prod credits, feat markers; versions kept as attributes);
    3. queries MusicBrainz with two strategies:
         S  split-free: all name tokens on both fields, restricted by a duration window;
         F  fielded: "artist - title" split candidates, no duration filter;
       and iTunes Search (free-text term, one call) as a second witness;
    4. scores every returned recording with the same function: title coverage x artist coverage x explained
       share of the name x duration closeness x release-type prior; accepts only above a threshold AND with a
       margin over the best competing song (different title/artist key).
  Real names never leave the local output folder (default tmp/probe-out, git-ignored; any other -OutDir must
  stay outside the repo or under tmp/, the repo is public). The console prints counts
  only. Raw responses are cached there, so re-scoring with other -Threshold/-Margin values costs no network.
  Windows PowerShell 5.1 and pwsh 7.

.EXAMPLE
  .\tools\api-probe\Invoke-RecognitionProbe.ps1 -Path .\tmp
  .\tools\api-probe\Invoke-RecognitionProbe.ps1 -Path .\tmp -Threshold 0.5 -Margin 0.15
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$OutDir = '',
    [string]$UserAgent = 'Sonance/0.1 ( https://github.com/Sirio02/sonance-ios )',
    [double]$Threshold = 0.6,
    [double]$Margin = 0.1,
    [int]$DurWindowMs = 5000,
    [switch]$SkipITunes,
    [int]$MaxRetries = 10
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$started = Get-Date
# $PSScriptRoot is empty in param defaults on Windows PowerShell 5.1.
if ($OutDir -eq '') { $OutDir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..\..\tmp\probe-out' }
New-Item -ItemType Directory -Force -Path (Join-Path $OutDir 'cache') | Out-Null

# ---------------------------------------------------------------- network (rate limit, retry, cache)

$script:MinIntervalMs = @{ 'musicbrainz.org' = 1100; 'itunes.apple.com' = 3100 }
$script:LastRequest = @{}
$script:Stats = @{ Network = 0; Cached = 0; Errors = 0; Busy = 0 }

function Wait-RateLimit([string]$HostName) {
    $interval = $script:MinIntervalMs[$HostName]
    if ($null -eq $interval) { $interval = 1000 }
    if ($script:LastRequest.ContainsKey($HostName)) {
        $elapsed = ((Get-Date) - $script:LastRequest[$HostName]).TotalMilliseconds
        if ($elapsed -lt $interval) { Start-Sleep -Milliseconds ([int]($interval - $elapsed)) }
    }
    $script:LastRequest[$HostName] = Get-Date
}

function Get-UrlHash([string]$Url) {
    $sha = [Security.Cryptography.SHA1]::Create()
    $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Url))
    ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
}

function Invoke-Json([string]$Url) {
    # Returns the parsed JSON or $null. Successful bodies are cached by URL hash.
    $cacheFile = Join-Path $OutDir ('cache\' + (Get-UrlHash $Url) + '.json')
    if (Test-Path $cacheFile) {
        $script:Stats.Cached++
        return ([IO.File]::ReadAllText($cacheFile, [Text.Encoding]::UTF8) | ConvertFrom-Json)
    }
    $hostName = ([Uri]$Url).Host
    for ($attempt = 0; $attempt -le $MaxRetries; $attempt++) {
        Wait-RateLimit $hostName
        try {
            $script:Stats.Network++
            $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20 `
                -Headers @{ 'User-Agent' = $UserAgent; 'Accept' = 'application/json' }
            $text = [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
            [IO.File]::WriteAllText($cacheFile, $text, (New-Object Text.UTF8Encoding($false)))
            return ($text | ConvertFrom-Json)
        } catch {
            $status = 0
            $retryAfter = $null
            if ($null -ne $_.Exception.Response) {
                $status = [int]$_.Exception.Response.StatusCode
                # Windows PowerShell 5.1: WebHeaderCollection; pwsh 7: HttpResponseHeaders (no string indexer).
                try { $retryAfter = $_.Exception.Response.Headers['Retry-After'] } catch {
                    try { $retryAfter = [string][int]$_.Exception.Response.Headers.RetryAfter.Delta.TotalSeconds } catch { }
                }
            }
            if ($status -eq 503) { $script:Stats.Busy++ }
            # 403 means the client is refused: never retried.
            if (($status -eq 429 -or $status -eq 503) -and $attempt -lt $MaxRetries) {
                # MusicBrainz sheds search load with 503 + Retry-After: 1 (X-RateLimit-Who: search-shed), so
                # honour short Retry-After values and grow the wait slowly.
                $delay = [math]::Min(30, [math]::Max(2, $attempt * 2))
                if ($retryAfter -match '^\d+$') { $delay = [math]::Max([int]$retryAfter, $delay) }
                Write-Verbose "$hostName returned $status, retrying in $delay s"
                Start-Sleep -Seconds $delay
                continue
            }
            Write-Verbose "$hostName failed: HTTP $status"
            $script:Stats.Errors++
            if (-not $script:Stats.ContainsKey("Fail $hostName")) { $script:Stats["Fail $hostName"] = 0 }
            $script:Stats["Fail $hostName"]++
            return $null
        }
    }
    $null
}

# ---------------------------------------------------------------- MP4 duration and tags

$latin1 = [Text.Encoding]::GetEncoding(28591)

function Read-BE([IO.BinaryReader]$Br, [int]$Count) {
    $b = $Br.ReadBytes($Count)
    [Array]::Reverse($b)
    if ($Count -eq 8) { return [BitConverter]::ToUInt64($b, 0) }
    [BitConverter]::ToUInt32($b, 0)
}

function Find-Atom($Fs, $Br, [long]$Start, [long]$End, [string]$Type) {
    $pos = $Start
    while ($pos + 8 -le $End) {
        $Fs.Position = $pos
        $size = [long](Read-BE $Br 4)
        $t = $latin1.GetString($Br.ReadBytes(4))
        $header = 8
        if ($size -eq 1) { $size = [long](Read-BE $Br 8); $header = 16 }
        elseif ($size -eq 0) { $size = $End - $pos }
        if ($size -lt $header) { return $null }
        if ($t -eq $Type) { return @{ Data = $pos + $header; End = $pos + $size } }
        $pos += $size
    }
    $null
}

function Read-IlstText($Fs, $Br, $Ilst, [string]$Type) {
    $item = Find-Atom $Fs $Br $Ilst.Data $Ilst.End $Type
    if ($null -eq $item) { return $null }
    $data = Find-Atom $Fs $Br $item.Data $item.End 'data'
    if ($null -eq $data -or $data.End - $data.Data -le 8) { return $null }
    $Fs.Position = $data.Data + 8
    [Text.Encoding]::UTF8.GetString($Br.ReadBytes([int]($data.End - $data.Data - 8)))
}

function Get-Mp4Info([string]$File) {
    $fs = [IO.File]::OpenRead($File)
    try {
        $br = New-Object IO.BinaryReader($fs)
        $moov = Find-Atom $fs $br 0 $fs.Length 'moov'
        if ($null -eq $moov) { return $null }
        $mvhd = Find-Atom $fs $br $moov.Data $moov.End 'mvhd'
        if ($null -eq $mvhd) { return $null }
        $fs.Position = $mvhd.Data
        $version = $br.ReadByte()
        $fs.Position = $mvhd.Data + 4
        if ($version -eq 1) { $fs.Position += 16; $scale = Read-BE $br 4; $dur = Read-BE $br 8 }
        else { $fs.Position += 8; $scale = Read-BE $br 4; $dur = Read-BE $br 4 }
        if ($scale -eq 0) { return $null }
        # Duration 0 (fragmented MP4): unknown, scored as such.
        $info = @{ DurMs = [long]([double]$dur * 1000 / $scale); Title = $null; Artist = $null }
        $udta = Find-Atom $fs $br $moov.Data $moov.End 'udta'
        if ($null -ne $udta) {
            $meta = Find-Atom $fs $br $udta.Data $udta.End 'meta'
            if ($null -ne $meta) {
                $ilst = Find-Atom $fs $br ($meta.Data + 4) $meta.End 'ilst'
                if ($null -ne $ilst) {
                    $c = [string][char]0xA9
                    $info.Title = Read-IlstText $fs $br $ilst ($c + 'nam')
                    $info.Artist = Read-IlstText $fs $br $ilst ($c + 'ART')
                }
            }
        }
        $info
    } finally { $fs.Dispose() }
}

# ---------------------------------------------------------------- text: folding, cleaning, similarity

$NoiseTokens = @('visual', 'video', 'videoclip', 'official', 'officiel', 'ufficiale', 'clip', 'lyrics', 'lyric',
    'testo', 'audio', 'hd', 'hq', '4k', 'amazon', 'original', 'sanremo', 'feat', 'ft', 'featuring')
$VersionTokens = @('live', 'remix', 'rmx', 'mix', 'cover', 'unplugged', 'acoustic', 'acustica', 'remastered', 'remaster',
    'edit', 'version', 'versione', 'demo', 'instrumental', 'strumentale')

function ConvertTo-Folded([string]$S) {
    if ([string]::IsNullOrEmpty($S)) { return '' }
    $d = $S.Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $d.ToCharArray()) {
        $cat = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch)
        if ($cat -eq [Globalization.UnicodeCategory]::NonSpacingMark) { continue }
        if ([char]::IsLetterOrDigit($ch)) { [void]$sb.Append([char]::ToLowerInvariant($ch)) }
        else { [void]$sb.Append(' ') }
    }
    ($sb.ToString() -replace '\s+', ' ').Trim()
}

function Get-Tokens([string]$S) {
    $f = ConvertTo-Folded $S
    if ($f -eq '') { return @() }
    @($f.Split(' '))
}

function Get-CleanName([string]$Base) {
    # Returns the cleaned name with " - " separators kept, for both strategies.
    $s = $Base -replace '_', ' '
    $s = $s -replace '\s*\(\d+\)\s*$', ''
    $evaluator = [Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $inner = $m.Groups[1].Value.Trim()
        if ($inner -match '^(?i)(feat|ft|featuring|con|with)\b\.?\s*(.*)$') { return ' ' + $Matches[2] + ' ' }
        if ($inner -match '^(?i)prod\b') { return ' ' }
        $toks = Get-Tokens $inner
        $kept = @($toks | Where-Object { $NoiseTokens -notcontains $_ -and $_ -notmatch '^(19|20)\d\d$' })
        if ($kept.Count -eq 0) { return ' ' }
        ' ' + $inner + ' '
    }
    $s = [regex]::Replace($s, '[\(\[]([^\)\]]*)[\)\]]', $evaluator)
    # Unbracketed producer credit: up to a feat marker, a " - " separator or the end.
    $s = [regex]::Replace($s, '(?i)\bprod\b\.?\s*(by\s+)?.*?(?=\s+(feat|ft|featuring)\b|\s+-\s+|$)', ' ')
    ($s -replace '\s+', ' ').Trim()
}

function Get-NameTokens([string]$Clean) {
    @(Get-Tokens $Clean | Where-Object { $NoiseTokens -notcontains $_ })
}

function Get-Lev([string]$A, [string]$B) {
    $n = $A.Length; $m = $B.Length
    $prev = New-Object int[] ($m + 1); $cur = New-Object int[] ($m + 1)
    for ($j = 0; $j -le $m; $j++) { $prev[$j] = $j }
    for ($i = 1; $i -le $n; $i++) {
        $cur[0] = $i
        for ($j = 1; $j -le $m; $j++) {
            $cost = 1; if ($A[$i - 1] -eq $B[$j - 1]) { $cost = 0 }
            $cur[$j] = [math]::Min([math]::Min($prev[$j] + 1, $cur[$j - 1] + 1), $prev[$j - 1] + $cost)
        }
        $tmp = $prev; $prev = $cur; $cur = $tmp
    }
    $prev[$m]
}

function Test-TokenMatch([string]$A, [string]$B) {
    if ($A -eq $B) { return $true }
    if ($A.Length -ge 5 -and $B.Length -ge 5) { return ((Get-Lev $A $B) -le 1) }
    $false
}

function Get-Coverage([string[]]$Need, [string[]]$Have) {
    # Share of $Need tokens found in $Have, without claiming (used to compare two catalog entries).
    $used = New-Object bool[] $Have.Count
    Get-Claim $Need $Have $used
}

function Get-Claim([string[]]$Need, [string[]]$Have, [bool[]]$Used) {
    # Share of $Need tokens matched to still-unused $Have tokens; marks the ones it takes, so a name token
    # explains at most one field ("X - X" with a single "x" in the name cannot be both title and artist).
    # Typo-tolerant on long tokens. If tokens alone fall short, the joined $Need may equal a run of adjacent
    # unused $Have tokens ("dark side" = "darkside"), never an arbitrary substring.
    if ($Need.Count -eq 0) { return 0.0 }
    $taken = New-Object System.Collections.Generic.List[int]
    foreach ($t in $Need) {
        for ($k = 0; $k -lt $Have.Count; $k++) {
            if (-not $Used[$k] -and (Test-TokenMatch $t $Have[$k])) { $Used[$k] = $true; $taken.Add($k); break }
        }
    }
    if ($taken.Count -eq $Need.Count) { return 1.0 }
    $joined = $Need -join ''
    if ($joined.Length -ge 4) {
        foreach ($k in $taken) { $Used[$k] = $false }
        for ($i = 0; $i -lt $Have.Count; $i++) {
            $s = ''
            for ($j = $i; $j -lt $Have.Count -and -not $Used[$j]; $j++) {
                $s += $Have[$j]
                if ($s -eq $joined) { for ($x = $i; $x -le $j; $x++) { $Used[$x] = $true }; return 1.0 }
                if ($s.Length -ge $joined.Length) { break }
            }
        }
        foreach ($k in $taken) { $Used[$k] = $true }
    }
    $taken.Count / $Need.Count
}

function Get-MainTitle([string]$Title) { ($Title -replace '[\(\[][^\)\]]*[\)\]]', ' ').Trim() }

# ---------------------------------------------------------------- scoring

function Get-DurFactor($CandMs, [long]$FileMs) {
    # Asymmetric: video rips are often longer than the studio track (intro, outro, skit); a file shorter than
    # the candidate is more likely a different edit.
    if ($null -eq $CandMs -or $CandMs -le 0 -or $FileMs -le 0) { return 0.6 }
    $d = ([double]$FileMs - $CandMs) / 1000
    $a = [math]::Abs($d)
    if ($a -le 2) { return 1.0 }
    if ($a -le 5) { return 0.9 }
    if ($d -gt 0) {
        if ($d -le 15) { return 0.85 }
        if ($d -le 45) { return 0.7 }
        return 0.2
    }
    if ($a -le 10) { return 0.7 }
    0.1
}

function Get-MbPrior($Rec, [bool]$FileLive) {
    $best = 0.0
    $recLive = (ConvertTo-Folded ($Rec.title + ' ' + $Rec.disambiguation)) -match '\blive\b'
    foreach ($rel in @($Rec.releases)) {
        if ($null -eq $rel) { continue }
        $rg = $rel.'release-group'
        $pt = $null; $st = @()
        if ($null -ne $rg) { $pt = $rg.'primary-type'; $st = @($rg.'secondary-types' | Where-Object { $_ }) }
        $p = 0.8
        if ($st -contains 'Live') { $recLive = $true; $p = 0.7 }
        elseif ($st -contains 'Compilation' -or $st -contains 'Soundtrack' -or $st -contains 'DJ-mix') { $p = 0.85 }
        elseif ($st.Count -eq 0 -and @('Album', 'Single', 'EP') -contains $pt) { $p = 1.0 }
        if ($rel.status -and $rel.status -ne 'Official') { $p *= 0.9 }
        if ($p -gt $best) { $best = $p }
    }
    if ($best -eq 0) { $best = 0.8 }
    if ($FileLive -and $recLive) { $best = 1.0 }
    elseif ($FileLive -ne $recLive) { $best *= 0.8 }
    $best
}

function New-Candidate([string]$Source, [string]$Title, [string]$PrimaryArtist, [string[]]$ArtistVariants,
                       [string[]]$AllArtists, $LenMs, [double]$Prior, $File) {
    $F = [string[]]@($File.Tokens)
    $mainT = @(Get-Tokens (Get-MainTitle $Title))
    $allT = @(Get-Tokens $Title)
    $credT = @(); foreach ($a in $AllArtists) { $credT += @(Get-Tokens $a) }
    # Title and primary artist claim name tokens disjointly; try both orders and every artist spelling
    # (credited name, artist name, aliases) and keep the best product.
    $covT = 0.0; $covA = 0.0; $used = New-Object bool[] $F.Count
    foreach ($variant in $ArtistVariants) {
        $vt = @(Get-Tokens $variant)
        if ($vt.Count -eq 0) { continue }
        foreach ($titleFirst in @($true, $false)) {
            $u = New-Object bool[] $F.Count
            if ($titleFirst) { $ct = Get-Claim $mainT $F $u; $ca = Get-Claim $vt $F $u }
            else { $ca = Get-Claim $vt $F $u; $ct = Get-Claim $mainT $F $u }
            if ($ct * $ca -gt $covT * $covA -or ($covT * $covA -eq 0 -and $ct + $ca -gt $covT + $covA)) {
                $covT = $ct; $covA = $ca; $used = $u
            }
        }
    }
    # Explained share of the name: claimed tokens, version words, and tokens of the other credited artists
    # or of the bracketed part of the title.
    $explained = 0
    for ($k = 0; $k -lt $F.Count; $k++) {
        $t = $F[$k]
        if ($used[$k] -or $VersionTokens -contains $t) { $explained++; continue }
        foreach ($h in ($allT + $credT)) { if (Test-TokenMatch $t $h) { $explained++; break } }
    }
    $expl = 0.0; if ($F.Count -gt 0) { $expl = $explained / $F.Count }
    $durF = Get-DurFactor $LenMs $File.DurMs
    # A version word in the candidate title (remix, mix, live...) that the name does not carry: another
    # version of the song. The song may be right, but its album and cover would not be.
    foreach ($t in $allT) {
        if ($VersionTokens -contains $t -and $F -notcontains $t) { $Prior *= 0.7; break }
    }
    $score = $covT * $covA * (0.5 + 0.5 * $expl) * $durF * $Prior
    [pscustomobject]@{
        Source = $Source; Title = $Title; Artist = $PrimaryArtist; LenMs = $LenMs; Score = [math]::Round($score, 3)
        CovT = [math]::Round($covT, 2); CovA = [math]::Round($covA, 2); Expl = [math]::Round($expl, 2)
        DurF = $durF; Prior = $Prior; Key = ((ConvertTo-Folded (Get-MainTitle $Title)) + '|' + (ConvertTo-Folded $PrimaryArtist))
    }
}

function Select-Best($Cands) {
    # Best candidate and its margin over the best candidate with a different song key.
    $sorted = @($Cands | Sort-Object Score -Descending)
    if ($sorted.Count -eq 0) { return @{ Best = $null; Margin = 0.0 } }
    $best = $sorted[0]
    $rival = @($sorted | Where-Object { -not (Test-SameSong $_ $best) }) | Select-Object -First 1
    $m = $best.Score; if ($null -ne $rival) { $m = $best.Score - $rival.Score }
    @{ Best = $best; Margin = [math]::Round($m, 3) }
}

function Test-SameSong($A, $B) {
    if ($null -eq $A -or $null -eq $B) { return $false }
    if ($A.Key -eq $B.Key) { return $true }
    $ta = Get-Tokens (Get-MainTitle $A.Title); $tb = Get-Tokens (Get-MainTitle $B.Title)
    $aa = Get-Tokens ($A.Artist -split '(?i)\s*(&|,|\bfeat\b|\bft\b|\bx\b)\s*' | Select-Object -First 1)
    $ab = Get-Tokens ($B.Artist -split '(?i)\s*(&|,|\bfeat\b|\bft\b|\bx\b)\s*' | Select-Object -First 1)
    ((Get-Coverage $ta $tb) -ge 0.8) -and ((Get-Coverage $tb $ta) -ge 0.8) -and
        (((Get-Coverage $aa $ab) -ge 0.8) -or ((Get-Coverage $ab $aa) -ge 0.8))
}

function Test-Accepted($Sel) { $null -ne $Sel.Best -and $Sel.Best.Score -ge $Threshold -and $Sel.Margin -ge $Margin }

# ---------------------------------------------------------------- queries

function Get-MbCandidates([string]$Query, [string]$Source, $File, [int]$Limit) {
    $url = 'https://musicbrainz.org/ws/2/recording?fmt=json&limit=' + $Limit + '&query=' + [Uri]::EscapeDataString($Query)
    $json = Invoke-Json $url
    $out = @()
    if ($null -eq $json) { return $out }
    foreach ($rec in @($json.recordings)) {
        if ($null -eq $rec) { continue }
        $credits = @($rec.'artist-credit')
        $names = @($credits | ForEach-Object { $_.name })
        $primary = ''; $variants = @()
        if ($names.Count -gt 0) {
            $primary = $names[0]
            $variants = @($primary, $credits[0].artist.name) + @($credits[0].artist.aliases | ForEach-Object { $_.name })
            $variants = @($variants | Where-Object { $_ } | Select-Object -Unique)
        }
        $out += New-Candidate $Source $rec.title $primary $variants $names $rec.length (Get-MbPrior $rec $File.Live) $File
    }
    $out
}

function Get-SplitCandidates([string]$Clean) {
    $parts = @([regex]::Split($Clean, '\s+-\s+') | Where-Object { $_.Trim() -ne '' })
    $pairs = @()
    if ($parts.Count -ge 2) {
        $pairs += , @($parts[0], ($parts[1..($parts.Count - 1)] -join ' '))
        if ($parts.Count -ge 3) { $pairs += , @($parts[1], ($parts[2..($parts.Count - 1)] -join ' ')) }
    }
    # The leading comma stops PowerShell from unrolling a single pair into its two strings.
    , $pairs
}

function Get-ITunesCandidates($File) {
    $term = ($File.Tokens | Where-Object { $VersionTokens -notcontains $_ }) -join ' '
    if ($term -eq '') { return @() }
    $url = 'https://itunes.apple.com/search?media=music&entity=song&limit=25&term=' + [Uri]::EscapeDataString($term)
    $json = Invoke-Json $url
    $out = @()
    if ($null -eq $json) { return $out }
    foreach ($r in @($json.results)) {
        if ($null -eq $r -or $null -eq $r.trackName) { continue }
        $primary = ($r.artistName -split '(?i)\s*(&|,|\bfeat\.?\b)\s*')[0]
        $prior = 1.0
        $live = (ConvertTo-Folded ($r.trackName + ' ' + $r.collectionName)) -match '\blive\b'
        if ($live -ne $File.Live) { $prior = 0.8 }
        $out += New-Candidate 'IT' $r.trackName $primary @($primary) @($r.artistName) $r.trackTimeMillis $prior $File
    }
    $out
}

# ---------------------------------------------------------------- main

$files = @(Get-ChildItem -LiteralPath $Path -File | Where-Object { @('.m4a', '.mp4') -contains $_.Extension.ToLowerInvariant() })
$skipped = @(Get-ChildItem -LiteralPath $Path -File).Count - $files.Count
$rows = New-Object System.Collections.Generic.List[object]
$seen = @{}
$idx = 0
foreach ($fi in $files) {
    $idx++
    Write-Progress -Activity 'S0.6 probe' -Status "$idx / $($files.Count)" -PercentComplete (100 * $idx / $files.Count)
    # A truncated or foreign file is skipped, never fatal: the rows already computed must reach the CSV.
    $info = $null
    try { $info = Get-Mp4Info $fi.FullName } catch { Write-Verbose "unreadable: $($_.Exception.Message)" }
    if ($null -eq $info) { $skipped++; continue }
    $clean = Get-CleanName $fi.BaseName
    $tokens = Get-NameTokens $clean
    $file = @{ DurMs = $info.DurMs; Tokens = $tokens; Live = ($tokens -contains 'live' -or $tokens -contains 'unplugged') }
    $dupKey = ($tokens -join ' ') + '|' + [math]::Round($info.DurMs / 1000)
    if ($info.DurMs -le 0) { $dupKey += '|' + $fi.Name }
    $dupOf = $null
    if ($seen.ContainsKey($dupKey)) { $dupOf = $seen[$dupKey] } else { $seen[$dupKey] = $idx }

    $sCands = @(); $fCands = @()
    if ($tokens.Count -gt 0) {
        $tq = ($tokens | Where-Object { $_.Length -ge 2 -or $_ -match '\d' }) -join ' '
        $lo = [math]::Max(0, $info.DurMs - $DurWindowMs); $hi = $info.DurMs + $DurWindowMs
        if ($tq -ne '' -and $info.DurMs -gt 0) {
            $sCands = @(Get-MbCandidates "recording:($tq) AND artist:($tq) AND dur:[$lo TO $hi]" 'S' $file 50)
        }
        # Only the "artist - title" order is queried; "title - artist" names rely on S and iTunes (not
        # measured: none in the corpus looked swapped).
        foreach ($pair in (Get-SplitCandidates $clean)) {
            $a = (Get-NameTokens $pair[0]) -join ' '; $t = (Get-NameTokens $pair[1]) -join ' '
            if ($a -eq '' -or $t -eq '') { continue }
            $fCands += @(Get-MbCandidates "recording:($t) AND artist:($a)" 'F' $file 25)
        }
    }
    $mbS = Select-Best $sCands
    $mbF = Select-Best $fCands
    $mb = Select-Best ($sCands + $fCands)
    $it = @{ Best = $null; Margin = 0.0 }
    if (-not $SkipITunes -and $tokens.Count -gt 0) { $it = Select-Best (Get-ITunesCandidates $file) }

    $accS = Test-Accepted $mbS; $accF = Test-Accepted $mbF; $accMb = Test-Accepted $mb; $accIt = Test-Accepted $it
    $agree = Test-SameSong $mb.Best $it.Best
    $b = $mb.Best; $ib = $it.Best
    $rows.Add([pscustomobject]@{
        N = $idx; File = $fi.Name; DupOf = $dupOf; DurS = [math]::Round($info.DurMs / 1000, 1)
        TagTitle = $info.Title; TagArtist = $info.Artist; Clean = $clean
        MbArtist = $b.Artist; MbTitle = $b.Title; MbLenS = $(if ($b -and $b.LenMs) { [math]::Round($b.LenMs / 1000, 1) })
        MbSource = $b.Source; MbScore = $b.Score; MbMargin = $mb.Margin
        MbDetail = $(if ($b) { "T$($b.CovT) A$($b.CovA) E$($b.Expl) D$($b.DurF) P$($b.Prior)" })
        ItArtist = $ib.Artist; ItTitle = $ib.Title; ItLenS = $(if ($ib -and $ib.LenMs) { [math]::Round($ib.LenMs / 1000, 1) })
        ItScore = $ib.Score; ItMargin = $it.Margin; Agree = $agree
        AccS = $accS; AccF = $accF; AccMB = $accMb; AccIT = $accIt
        AccMBandIT = ($accMb -and $accIt -and $agree)
        AccEither = (($accMb -or $accIt) -and -not ($accMb -and $accIt -and -not $agree))
        Verdict = ''
    })
}
Write-Progress -Activity 'S0.6 probe' -Completed

$csv = Join-Path $OutDir 'results.csv'
$rows | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8

# Counts only on the console (no names).
$uniq = @($rows | Where-Object { $null -eq $_.DupOf })
$n = $uniq.Count
function Show-Count([string]$Label, [string]$Prop) {
    $k = @($uniq | Where-Object { $_.$Prop }).Count
    '{0,-32} {1,3} / {2}  ({3:P0})' -f $Label, $k, $n, ($k / [math]::Max(1, $n))
}
''
"S0.6 probe  threshold $Threshold  margin $Margin  window +-$($DurWindowMs/1000) s"
"files read {0}, duplicates {1}, unique {2}, skipped {3}, tagged (title+artist) {4}" -f $rows.Count,
    ($rows.Count - $n), $n, $skipped, @($uniq | Where-Object { $_.TagTitle -and $_.TagArtist }).Count
Show-Count 'MB split-free (S) accepted' 'AccS'
Show-Count 'MB fielded (F) accepted' 'AccF'
Show-Count 'MB S+F accepted' 'AccMB'
Show-Count 'iTunes accepted' 'AccIT'
Show-Count 'MB and iTunes agree, accepted' 'AccMBandIT'
Show-Count 'MB or iTunes, no conflict' 'AccEither'
$fails = ($script:Stats.Keys | Where-Object { $_ -like 'Fail *' } | ForEach-Object { "$_ $($script:Stats[$_])" }) -join ', '
"requests: network {0}, cached {1}, busy 503 seen {2}, gave up {3} ({4}); elapsed {5} s" -f $script:Stats.Network,
    $script:Stats.Cached, $script:Stats.Busy, $script:Stats.Errors, $fails, [int]((Get-Date) - $started).TotalSeconds
"local results (real names, git-ignored): $csv"
