<#
.SYNOPSIS
  Generates the Sonance logo, concept A "Risonanza" chosen in slice 3.1 (ADR 0025), as SVG (SPEC 5, ADR 0024).
.DESCRIPTION
  Concepts B "Riflesso" and C "Etichetta" were not chosen; they are in git history (commit 85f00bc).
  Everything is drawn from code: no external assets. Per concept it writes
    <id>-icon-light.svg, <id>-icon-dark.svg   1024x1024 app icon, no transparency, glyph only
    <id>-sheet.svg                            review sheet: icons, small sizes, lockups light and dark
  The wordmark uses a placeholder serif stack until slice 3.2 picks the OFL typeface. Colours are provisional
  hex values of the brief palette (espresso, cream, terracotta); the OKLCH tokens arrive in 3.2.
.EXAMPLE
  powershell -File tools/brand/New-LogoConcepts.ps1
  powershell -File tools/brand/Export-SvgPng.ps1 -Svg (Get-ChildItem assets/brand/concepts/*-sheet.svg) -OutDir <dir>
#>
param([string] $OutDir = (Join-Path $PSScriptRoot '..\..\assets\brand\concepts'))
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture

function N([double] $x) { $x.ToString('0.##', $inv) }

$palette = @{
    ink = '#2A211C'; inkDeep = '#1C1612'
    cream = '#F2E9DA'; terra = '#C0623B'; sheetBg = '#E6E0D6'; caption = '#6B5D52'
}
$serif = "'Fraunces', 'Iowan Old Style', Georgia, serif"

function Theme([string] $mode) {
    if ($mode -eq 'light') { @{ bg = $palette.cream; fg = $palette.ink; hole = $palette.cream } }
    else { @{ bg = $palette.inkDeep; fg = $palette.cream; hole = $palette.inkDeep } }
}

function Polar([double] $r, [double] $deg) {
    $a = $deg * [Math]::PI / 180
    "$(N (512 + $r * [Math]::Cos($a))),$(N (512 + $r * [Math]::Sin($a)))"
}

# --- Concept A, "Risonanza": the label is the source, the grooves spread out like resonance and fade.
function Glyph-A($t) {
    $rings = @(@(178, 26, 1.0), @(240, 22, 0.78), @(311, 18, 0.58), @(390, 14, 0.4), @(474, 10, 0.24))
    $out = foreach ($ring in $rings) {
        "<circle cx='512' cy='512' r='$($ring[0])' fill='none' stroke='$($t.fg)' stroke-width='$($ring[1])' opacity='$(N $ring[2])'/>"
    }
    ($out -join '') + "<circle cx='512' cy='512' r='118' fill='$($palette.terra)'/>" +
        "<circle cx='512' cy='512' r='17' fill='$($t.hole)'/>"
}

function Icon-Svg([string] $glyph, $t, [int] $size = 1024) {
    "<svg xmlns='http://www.w3.org/2000/svg' width='$size' height='$size' viewBox='0 0 1024 1024'>" +
        "<rect width='1024' height='1024' fill='$($t.bg)'/>$glyph</svg>`n"
}

function Sheet-Svg($concept) {
    $L = Theme 'light'; $D = Theme 'dark'
    $gl = & $concept.glyph $L; $gd = & $concept.glyph $D
    $lockL = if ($concept.lockup) { & $concept.lockup $L } else { $gl }
    $lockD = if ($concept.lockup) { & $concept.lockup $D } else { $gd }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("<svg xmlns='http://www.w3.org/2000/svg' width='1600' height='1000' viewBox='0 0 1600 1000'>")
    [void]$sb.Append("<defs><clipPath id='sq'><rect width='1024' height='1024' rx='229'/></clipPath>")
    [void]$sb.Append("<symbol id='iL' viewBox='0 0 1024 1024'><g clip-path='url(#sq)'><rect width='1024' height='1024' fill='$($L.bg)'/>$gl</g></symbol>")
    [void]$sb.Append("<symbol id='iD' viewBox='0 0 1024 1024'><g clip-path='url(#sq)'><rect width='1024' height='1024' fill='$($D.bg)'/>$gd</g></symbol>")
    [void]$sb.Append("<symbol id='gL' viewBox='0 0 1024 1024'>$lockL</symbol><symbol id='gD' viewBox='0 0 1024 1024'>$lockD</symbol></defs>")
    [void]$sb.Append("<rect width='1600' height='1000' fill='$($palette.sheetBg)'/>")
    [void]$sb.Append("<text x='60' y='62' font-family=""$serif"" font-size='34' fill='$($palette.ink)'>$($concept.title)</text>")
    [void]$sb.Append("<text x='60' y='92' font-family='Segoe UI, sans-serif' font-size='17' fill='$($palette.caption)'>$($concept.caption)</text>")
    [void]$sb.Append("<use href='#iL' x='60' y='120' width='440' height='440'/><use href='#iD' x='540' y='120' width='440' height='440'/>")
    $x = 1040
    foreach ($s in 180, 120, 60, 40, 29) {
        [void]$sb.Append("<use href='#iL' x='$x' y='120' width='$s' height='$s'/><use href='#iD' x='$x' y='340' width='$s' height='$s'/>")
        [void]$sb.Append("<text x='$x' y='$(120 + $s + 22)' font-family='Segoe UI, sans-serif' font-size='14' fill='$($palette.caption)'>$s</text>")
        $x += $s + 24
    }
    foreach ($row in @(@{ y = 610; t = $L; g = 'gL' }, @{ y = 790; t = $D; g = 'gD' })) {
        [void]$sb.Append("<rect x='60' y='$($row.y)' width='920' height='160' rx='24' fill='$($row.t.bg)'/>")
        [void]$sb.Append("<use href='#$($row.g)' x='100' y='$($row.y + 20)' width='120' height='120'/>")
        [void]$sb.Append("<text x='252' y='$($row.y + 108)' font-family=""$serif"" font-size='84' letter-spacing='1' fill='$($row.t.fg)'>Sonance</text>")
        [void]$sb.Append("<rect x='1020' y='$($row.y)' width='520' height='160' rx='24' fill='$($row.t.bg)'/>")
        [void]$sb.Append("<use href='#$($row.g)' x='1040' y='$($row.y + 34)' width='92' height='92'/>")
        [void]$sb.Append("<text x='1150' y='$($row.y + 72)' font-family='Segoe UI, sans-serif' font-size='16' fill='$($row.t.fg)' opacity='0.7'>mini-vinile 92 pt sopra il contenuto</text>")
        [void]$sb.Append("<text x='1150' y='$($row.y + 98)' font-family='Segoe UI, sans-serif' font-size='16' fill='$($row.t.fg)' opacity='0.7'>(il glifo dove vive il disco)</text>")
    }
    [void]$sb.Append("<text x='60' y='985' font-family='Segoe UI, sans-serif' font-size='14' fill='$($palette.caption)'>Wordmark in serif provvisorio (Georgia): il carattere OFL si sceglie nella 3.2. Colori provvisori.</text>")
    [void]$sb.Append("</svg>`n")
    $sb.ToString()
}

$concepts = @(
    @{ id = 'a'; title = 'A &#183; Risonanza'; glyph = ${function:Glyph-A}
       caption = 'L''etichetta &#232; la sorgente: i solchi si allargano come onde e sfumano. Disco e suono in un segno.' }
)

New-Item -ItemType Directory -Force $OutDir | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false
foreach ($c in $concepts) {
    foreach ($mode in 'light', 'dark') {
        $t = Theme $mode
        [IO.File]::WriteAllText((Join-Path $OutDir "$($c.id)-icon-$mode.svg"), (Icon-Svg (& $c.glyph $t) $t), $utf8)
    }
    [IO.File]::WriteAllText((Join-Path $OutDir "$($c.id)-sheet.svg"), (Sheet-Svg $c), $utf8)
    Write-Output "concept $($c.id): icon-light, icon-dark, sheet"
}
