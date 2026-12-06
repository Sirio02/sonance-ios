<#
.SYNOPSIS
  Generates the three Sonance logo concepts of slice 3.1 as SVG (SPEC 5, brief in ADR 0024).
.DESCRIPTION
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
    ink = '#2A211C'; inkDeep = '#1C1612'; inkDisc = '#352A24'
    cream = '#F2E9DA'; terra = '#C0623B'; sheetBg = '#E6E0D6'; caption = '#6B5D52'
}
$serif = "'Fraunces', 'Iowan Old Style', Georgia, serif"

function Theme([string] $mode) {
    if ($mode -eq 'light') { @{ bg = $palette.cream; fg = $palette.ink; disc = $palette.ink; hole = $palette.cream } }
    else { @{ bg = $palette.inkDeep; fg = $palette.cream; disc = $palette.inkDisc; hole = $palette.inkDeep } }
}

function Polar([double] $r, [double] $deg) {
    $a = $deg * [Math]::PI / 180
    "$(N (512 + $r * [Math]::Cos($a))),$(N (512 + $r * [Math]::Sin($a)))"
}

function Arc([double] $r, [double] $from, [double] $to) {
    $large = if ([Math]::Abs($to - $from) -gt 180) { 1 } else { 0 }
    "M $(Polar $r $from) A $(N $r) $(N $r) 0 $large 1 $(Polar $r $to)"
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

# --- Concept B, "Riflesso": a disc under a lamp; the two light wedges twist into an S (I-08 tilt sheen).
function Wedge([double] $base) {
    $edgeA = @(); $edgeB = @()
    for ($r = 150; $r -le 424; $r += 4) {
        $t = ($r - 150) / 274
        $a = $base + 46 * $t
        $edgeA += Polar $r $a
        $edgeB += Polar $r ($a + 11 + 24 * $t)
    }
    [array]::Reverse($edgeB)
    "M $($edgeA -join ' L ') L $($edgeB -join ' L ') Z"
}
function Glyph-B($t) {
    $grooves = for ($r = 146; $r -le 430; $r += 12) {
        "<circle cx='512' cy='512' r='$r' fill='none' stroke='$($palette.cream)' stroke-width='1.6' opacity='0.08'/>"
    }
    $rim = if ($t.bg -eq $palette.inkDeep) { " stroke='$($palette.cream)' stroke-opacity='0.14' stroke-width='3'" } else { '' }
    "<circle cx='512' cy='512' r='440' fill='$($t.disc)'$rim/>" + ($grooves -join '') +
        "<path d='$(Wedge 196)' fill='$($palette.cream)' opacity='0.9'/>" +
        "<path d='$(Wedge 16)' fill='$($palette.cream)' opacity='0.9'/>" +
        "<circle cx='512' cy='512' r='128' fill='$($palette.terra)'/>" +
        "<circle cx='512' cy='512' r='17' fill='$($t.hole)'/>"
}

# --- Concept C, "Etichetta": the record label itself (I-09), ringed by the platter's strobe dots. In the icon the
# dots go all the way round; in the lockup the name runs on a curve over the top of the label.
function Glyph-C($t, [bool] $withText = $false) {
    $c = $palette.cream
    $dots = for ($i = 0; $i -lt 48; $i++) {
        $deg = $i * 7.5
        if ($withText -and $deg -gt 196 -and $deg -lt 344) { continue }
        "<line x1='$(N (512 + 300 * [Math]::Cos($deg * [Math]::PI / 180)))' y1='$(N (512 + 300 * [Math]::Sin($deg * [Math]::PI / 180)))' " +
        "x2='$(N (512 + 350 * [Math]::Cos($deg * [Math]::PI / 180)))' y2='$(N (512 + 350 * [Math]::Sin($deg * [Math]::PI / 180)))' " +
        "stroke='$c' stroke-width='15' stroke-linecap='round'/>"
    }
    $top = if ($withText) {
        "<path id='c-top-$($t.fg.Substring(1))' d='$(Arc 300 196 344)' fill='none'/>" +
        "<text font-family=""$serif"" font-size='96' letter-spacing='16' fill='$c' text-anchor='middle'>" +
        "<textPath href='#c-top-$($t.fg.Substring(1))' startOffset='50%'>SONANCE</textPath></text>"
    } else { '' }
    "<circle cx='512' cy='512' r='452' fill='$($palette.terra)'/>" +
        "<circle cx='512' cy='512' r='404' fill='none' stroke='$c' stroke-width='8'/>" + ($dots -join '') + $top +
        "<circle cx='512' cy='512' r='236' fill='none' stroke='$c' stroke-width='4' opacity='0.7'/>" +
        "<circle cx='512' cy='512' r='26' fill='$($t.hole)'/>"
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
       caption = 'L''etichetta &#232; la sorgente: i solchi si allargano come onde e sfumano. Disco e suono in un segno.' },
    @{ id = 'b'; title = 'B &#183; Riflesso'; glyph = ${function:Glyph-B}
       caption = 'Un disco sotto la lampada: i due cunei di luce, appena torti, disegnano una S (la luce radente, I-08).' },
    @{ id = 'c'; title = 'C &#183; Etichetta'; glyph = ${function:Glyph-C}; lockup = { param($t) Glyph-C $t $true }
       caption = 'L''etichetta di una stampa: nel logo il nome corre in curva, nell''icona restano i puntini stroboscopici del piatto (I-09).' }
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
