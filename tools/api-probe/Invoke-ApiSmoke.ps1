<#
.SYNOPSIS
  Spike S0.4: smoke test of the metadata APIs Sonance plans to use (MusicBrainz, Cover Art Archive, Deezer, LRCLIB).

.DESCRIPTION
  One public, well-known track is looked up on each service, with a descriptive User-Agent, a per-host rate
  limiter and retry with backoff on 429/503. Prints one line per service and exits 0 only if all four pass.
  Network only: no files are written and no personal data is sent. Works on Windows PowerShell 5.1 and pwsh 7.

.EXAMPLE
  .\tools\api-probe\Invoke-ApiSmoke.ps1
  .\tools\api-probe\Invoke-ApiSmoke.ps1 -Artist 'Queen' -Title 'Bohemian Rhapsody'
#>
[CmdletBinding()]
param(
    [string]$Artist = 'Queen',
    [string]$Title = 'Bohemian Rhapsody',
    [string]$UserAgent = 'Sonance/0.1 ( https://github.com/Sirio02/sonance-ios )',
    [int]$MaxRetries = 3
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Minimum spacing between requests to the same host (ms). MusicBrainz documents 1 request/s per client;
# Deezer documents 50 requests / 5 s; the others publish no hard limit, so stay polite.
$script:MinIntervalMs = @{
    'musicbrainz.org'    = 1100
    'coverartarchive.org' = 1000
    'api.deezer.com'     = 250
    'lrclib.net'         = 500
}
$script:LastRequest = @{}

function Wait-RateLimit([string]$HostName) {
    $interval = $script:MinIntervalMs[$HostName]
    if ($null -eq $interval) { $interval = 1000 }
    if ($script:LastRequest.ContainsKey($HostName)) {
        $elapsed = ((Get-Date) - $script:LastRequest[$HostName]).TotalMilliseconds
        if ($elapsed -lt $interval) { Start-Sleep -Milliseconds ([int]($interval - $elapsed)) }
    }
    $script:LastRequest[$HostName] = Get-Date
}

function Invoke-Probe([string]$Url) {
    # Returns @{ Status; Ms; Json; RateHeaders; Error }. Never throws for HTTP errors.
    $hostName = ([Uri]$Url).Host
    for ($attempt = 0; $attempt -le $MaxRetries; $attempt++) {
        Wait-RateLimit $hostName
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20 `
                -Headers @{ 'User-Agent' = $UserAgent; 'Accept' = 'application/json' }
            $sw.Stop()
            $bytes = $resp.RawContentStream.ToArray()
            $text = [Text.Encoding]::UTF8.GetString($bytes)
            $rate = @()
            foreach ($k in $resp.Headers.Keys) {
                if ($k -match '(?i)rate|retry') { $rate += "$k=$($resp.Headers[$k])" }
            }
            return @{ Status = [int]$resp.StatusCode; Ms = $sw.ElapsedMilliseconds; Json = ($text | ConvertFrom-Json)
                      RateHeaders = ($rate -join ' '); Error = $null }
        } catch {
            $sw.Stop()
            $status = 0
            $retryAfter = $null
            if ($null -ne $_.Exception.Response) {
                $status = [int]$_.Exception.Response.StatusCode
                $retryAfter = $_.Exception.Response.Headers['Retry-After']
            }
            if (($status -eq 429 -or $status -eq 503) -and $attempt -lt $MaxRetries) {
                $delay = [math]::Pow(2, $attempt + 1)
                if ($retryAfter -match '^\d+$') { $delay = [int]$retryAfter }
                Write-Verbose "$hostName returned $status, retrying in $delay s"
                Start-Sleep -Seconds $delay
                continue
            }
            return @{ Status = $status; Ms = $sw.ElapsedMilliseconds; Json = $null; RateHeaders = ''
                      Error = $_.Exception.Message }
        }
    }
}

function Encode([string]$s) { [Uri]::EscapeDataString($s) }

$results = New-Object System.Collections.Generic.List[object]
function Add-Result($Service, $Probe, [bool]$Ok, [string]$Detail) {
    $results.Add([pscustomobject]@{
        Service = $Service; Ok = $Ok; Http = $Probe.Status; Ms = $Probe.Ms
        Detail = $Detail; RateHeaders = $Probe.RateHeaders
    })
}

# 1. MusicBrainz: recording search -> release group ids for the cover lookup.
$query = "recording:`"$Title`" AND artist:`"$Artist`""
$mb = Invoke-Probe "https://musicbrainz.org/ws/2/recording?query=$(Encode $query)&fmt=json&limit=10"
$releaseGroups = @()
if ($null -ne $mb.Json -and $mb.Json.recordings.Count -gt 0) {
    $rec = $mb.Json.recordings[0]
    foreach ($r in $mb.Json.recordings) {
        foreach ($rel in @($r.releases)) {
            if ($null -ne $rel.'release-group' -and $releaseGroups -notcontains $rel.'release-group'.id) {
                $releaseGroups += $rel.'release-group'.id
            }
        }
    }
    Add-Result 'MusicBrainz' $mb $true ("{0} recordings; top: '{1}' score {2}; {3} release groups" -f `
        $mb.Json.count, $rec.title, $rec.score, $releaseGroups.Count)
} else {
    Add-Result 'MusicBrainz' $mb $false ("no recordings. $($mb.Error)")
}

# 2. Cover Art Archive: first release group (of up to 5) that has a front cover.
$caaOk = $false
$caa = @{ Status = 0; Ms = 0; RateHeaders = ''; Error = 'no release group to try' }
foreach ($rg in ($releaseGroups | Select-Object -First 5)) {
    $caa = Invoke-Probe "https://coverartarchive.org/release-group/$rg"
    if ($null -ne $caa.Json) {
        $front = @($caa.Json.images | Where-Object { $_.front }) | Select-Object -First 1
        if ($null -ne $front) {
            $sizes = @($front.thumbnails.PSObject.Properties.Name) -join ','
            Add-Result 'CoverArtArchive' $caa $true ("front cover for release group $rg; thumbnails: $sizes")
            $caaOk = $true
            break
        }
    }
}
if (-not $caaOk) { Add-Result 'CoverArtArchive' $caa $false ("no front cover. $($caa.Error)") }

# 3. Deezer: track search (also gives the duration used by LRCLIB).
$dzQuery = "artist:`"$Artist`" track:`"$Title`""
$dz = Invoke-Probe "https://api.deezer.com/search?q=$(Encode $dzQuery)&limit=5"
$duration = $null
$album = $null
if ($null -ne $dz.Json -and $null -ne $dz.Json.data -and $dz.Json.data.Count -gt 0) {
    $t = $dz.Json.data[0]
    $duration = [int]$t.duration
    $album = $t.album.title
    $hasCover = -not [string]::IsNullOrEmpty($t.album.cover_xl)
    Add-Result 'Deezer' $dz $true ("{0} hits; top: '{1}' by '{2}', {3} s, cover_xl={4}, preview={5}" -f `
        $dz.Json.total, $t.title, $t.artist.name, $duration, $hasCover, (-not [string]::IsNullOrEmpty($t.preview)))
} else {
    $err = $dz.Error
    if ($null -ne $dz.Json -and $null -ne $dz.Json.error) { $err = $dz.Json.error.message }
    Add-Result 'Deezer' $dz $false ("no results. $err")
}

# 4. LRCLIB: exact get (needs duration), fallback to search.
$lr = $null
$lyric = $null
if ($null -ne $duration) {
    $url = "https://lrclib.net/api/get?artist_name=$(Encode $Artist)&track_name=$(Encode $Title)&duration=$duration"
    if ($album) { $url += "&album_name=$(Encode $album)" }
    $lr = Invoke-Probe $url
    if ($null -ne $lr.Json) { $lyric = $lr.Json }
}
$mode = 'get'
if ($null -eq $lyric) {
    $mode = 'search'
    $lr = Invoke-Probe "https://lrclib.net/api/search?artist_name=$(Encode $Artist)&track_name=$(Encode $Title)"
    if ($null -ne $lr.Json) { $lyric = @($lr.Json | Where-Object { $_.syncedLyrics }) | Select-Object -First 1 }
}
if ($null -ne $lyric -and -not [string]::IsNullOrEmpty($lyric.syncedLyrics)) {
    $lines = @($lyric.syncedLyrics -split "`n" | Where-Object { $_ -match '^\[\d{2}:\d{2}' }).Count
    Add-Result 'LRCLIB' $lr $true ("$mode ok; synced lines: $lines; duration $($lyric.duration) s")
} else {
    Add-Result 'LRCLIB' $lr $false ("$mode found no synced lyrics. $($lr.Error)")
}

$results | Format-Table Service, Ok, Http, Ms, Detail -AutoSize -Wrap | Out-String -Width 200 | Write-Output
$withHeaders = @($results | Where-Object { $_.RateHeaders })
if ($withHeaders.Count -gt 0) {
    'Rate-limit headers:'
    foreach ($r in $withHeaders) { "  $($r.Service): $($r.RateHeaders)" }
}
$passed = @($results | Where-Object { $_.Ok }).Count
"Result: $passed/4 services OK (User-Agent: $UserAgent)"
if ($passed -eq 4) { exit 0 } else { exit 1 }
