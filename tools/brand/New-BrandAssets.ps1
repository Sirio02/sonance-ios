<#
.SYNOPSIS
  Generates the Sonance brand assets as SVG, then renders the PNGs with Export-SvgPng.ps1.
.DESCRIPTION
  Mark: "Solco e anello" (ADR 0061, docs/DESIGN.md "Brand"): a cream groove that winds toward the centre and
  thickens, a terracotta ring drawn by the same hand, a dot. The numbers below are the ones of
  src/SonanceCore/Sources/BrandMarkGeometry.swift (a test there pins them); colours are the brand tokens of
  DesignTokens.swift (a test checks the hex literals below). The wordmark is Fraunces (OFL, assets/fonts),
  loaded by each SVG through @font-face. Everything is drawn from code; no external assets. Output in
  assets/brand/:
    app-icon-{light,dark,tinted}.svg   1024, opaque, the mark only (PNG goes to the app's AppIcon set);
                                       light and dark are the same ink icon: the app has one look
    home-logo.svg                      mark + wordmark, transparent
    brand-sheet.svg                    review sheet (icons at real sizes, lockup, the mark on other grounds)
.PARAMETER Png
  Also render the PNGs (1x/2x/3x; icons 1x into App/Resources/Assets.xcassets/AppIcon.appiconset).
#>
param([switch] $Png)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$outDir = Join-Path $root 'assets\brand'

function N([double] $x) { $x.ToString('0.#', $inv) }

$palette = @{
    # Brand tokens: must equal BrandColor in src/SonanceCore/Sources/DesignTokens.swift (checked by a test).
    espresso = '#2B221D'; ink = '#18120F'; cream = '#EFE7D9'; terracotta = '#BF623D'
    # Review sheet only, not brand colours. The tinted icon uses system grayscale (black, white, #B4B4B4).
    sheetBg = '#0D0A08'; panel = '#251D19'; caption = '#B7AC9F'; petrol = '#2E5E63'
}
$fontFace = "<style>@font-face{font-family:'Fraunces';src:url('../fonts/Fraunces-Variable.ttf') format('truetype');" +
    "font-weight:100 900;}.w{font-family:'Fraunces',serif;font-weight:500;font-variation-settings:'SOFT' 100,'WONK' 0;" +
    "font-optical-sizing:auto;}</style>"

# The mark on its 1024 grid (BrandMarkGeometry.swift): y down, angles clockwise on screen from the east.
$mark = @{
    evenCenterX = 493.0; oddCenterX = 531.0; centerY = 512.0; innerRadius = 165.0; radiusStep = 38.0
    grooveStart = 8.5; grooveEnd = 30.0
    ringRadius = 104.0; ringFrom = -14.0; ringSweep = -500.0; ringGrow = -0.16; ringStart = 16.0; ringEnd = 34.0
    dotX = 511.0; dotY = 511.0; dotRadius = 22.0; dotPhase = 1.0; dotRough = 1.4; dotPoints = 8
}

# Eight half turns, outside in: half turn k has radius innerRadius + radiusStep * k, its centre at oddCenterX
# for odd k and evenCenterX for even k; it starts at the east for odd k, at the west for even k.
function GroovePoints {
    $pts = New-Object 'System.Collections.Generic.List[double[]]'
    for ($k = 7; $k -ge 0; $k--) {
        $odd = ($k % 2) -eq 1
        $cx = if ($odd) { $mark.oddCenterX } else { $mark.evenCenterX }
        $r = $mark.innerRadius + $mark.radiusStep * $k
        $a0 = if ($odd) { 0.0 } else { 180.0 }
        for ($i = 0; $i -lt 48; $i++) {
            $a = ($a0 - 180.0 * $i / 48) * [Math]::PI / 180
            $pts.Add([double[]]@(($cx + $r * [Math]::Cos($a)), ($mark.centerY + $r * [Math]::Sin($a))))
        }
    }
    $pts.Add([double[]]@(($mark.evenCenterX + $mark.innerRadius), $mark.centerY))
    , $pts
}

function RingPoints {
    $pts = New-Object 'System.Collections.Generic.List[double[]]'
    $n = 250
    for ($i = 0; $i -le $n; $i++) {
        $a = ($mark.ringFrom + $mark.ringSweep * $i / $n) * [Math]::PI / 180
        $r = $mark.ringRadius * (1 + $mark.ringGrow * $i / $n)
        $pts.Add([double[]]@((512 + $r * [Math]::Cos($a)), (512 + $r * [Math]::Sin($a))))
    }
    , $pts
}

# A line that grows from $w0 to $w1: pieces of constant width, round caps hide the joints.
function Tapered($pts, [double] $w0, [double] $w1, [int] $parts, [string] $color) {
    $n = $pts.Count - 1
    $b = New-Object Text.StringBuilder
    [void]$b.Append("<g fill='none' stroke='$color' stroke-linecap='round' stroke-linejoin='round'>")
    for ($k = 0; $k -lt $parts; $k++) {
        $i0 = [int][Math]::Floor($n * $k / $parts); $i1 = [int][Math]::Floor($n * ($k + 1) / $parts)
        if ($i1 -le $i0) { continue }
        $w = $w0 + ($w1 - $w0) * ($k + 0.5) / $parts
        $d = for ($i = $i0; $i -le $i1; $i++) { "$(N $pts[$i][0]) $(N $pts[$i][1])" }
        [void]$b.Append("<path d='M$($d -join 'L')' stroke-width='$($w.ToString('0.##', $inv))'/>")
    }
    [void]$b.Append('</g>')
    $b.ToString()
}

# The dot: a closed curve through a few points of a slightly uneven circle (HandLine.blob).
function Dot([string] $color) {
    $n = $mark.dotPoints
    $p = for ($i = 0; $i -lt $n; $i++) {
        $t = 2 * [Math]::PI * $i / $n
        $k = 1 + $mark.dotRough * (0.035 * [Math]::Sin(2 * $t + 1.1 + $mark.dotPhase) +
            0.022 * [Math]::Sin(3 * $t + 4.0 + $mark.dotPhase) + 0.012 * [Math]::Sin(5 * $t + 2.0))
        , [double[]]@(($mark.dotX + $mark.dotRadius * $k * [Math]::Cos($t)), ($mark.dotY + $mark.dotRadius * $k * [Math]::Sin($t)))
    }
    $d = "M$(N $p[0][0]) $(N $p[0][1])"
    for ($i = 0; $i -lt $n; $i++) {
        $p0 = $p[($i - 1 + $n) % $n]; $p1 = $p[$i]; $p2 = $p[($i + 1) % $n]; $p3 = $p[($i + 2) % $n]
        $d += "C$(N ($p1[0] + ($p2[0] - $p0[0]) / 6)) $(N ($p1[1] + ($p2[1] - $p0[1]) / 6)) " +
            "$(N ($p2[0] - ($p3[0] - $p1[0]) / 6)) $(N ($p2[1] - ($p3[1] - $p1[1]) / 6)) $(N $p2[0]) $(N $p2[1])"
    }
    "<path d='${d}Z' fill='$color'/>"
}

$groovePoints = GroovePoints
$ringPoints = RingPoints

function Theme([string] $mode) {
    switch ($mode) {
        # One look: the same ink icon in the light and in the dark appearance.
        'light' { @{ bg = $palette.ink; groove = $palette.cream; ring = $palette.terracotta } }
        'dark' { @{ bg = $palette.ink; groove = $palette.cream; ring = $palette.terracotta } }
        # Tinted home screen (iOS 18+): grayscale on black, the system applies the tint.
        'tinted' { @{ bg = '#000000'; groove = '#FFFFFF'; ring = '#B4B4B4' } }
        'paper' { @{ bg = $palette.cream; groove = $palette.ink; ring = $palette.terracotta } }
        'single' { @{ bg = $palette.petrol; groove = $palette.cream; ring = $palette.cream } }
    }
}

function Glyph($t) {
    (Tapered $groovePoints $mark.grooveStart $mark.grooveEnd 64 $t.groove) +
        (Tapered $ringPoints $mark.ringStart $mark.ringEnd 20 $t.ring) + (Dot $t.ring)
}

function Svg([int] $w, [int] $h, [string] $body, [string] $viewBox = "0 0 $w $h") {
    "<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' width='$w' height='$h' viewBox='$viewBox'>$body</svg>`n"
}

# The mark placed at (x, y) with side s, inside another document.
function Place($t, [double] $x, [double] $y, [double] $s) {
    "<svg x='$(N $x)' y='$(N $y)' width='$(N $s)' height='$(N $s)' viewBox='0 0 1024 1024'>$(Glyph $t)</svg>"
}

# The mark fills 85 % of the icon, as on the concept board.
function AppIcon($t) {
    Svg 1024 1024 "<rect width='1024' height='1024' fill='$($t.bg)'/>$(Place $t 76.8 76.8 870.4)"
}

function HomeLogo($t) {
    Svg 560 160 ("$fontFace$(Place $t 8 8 144)" +
        "<text class='w' x='176' y='111' font-size='96' fill='$($t.groove)'>Sonance</text>")
}

function Sheet {
    $D = Theme 'dark'; $T = Theme 'tinted'; $P = Theme 'paper'; $S = Theme 'single'
    $b = New-Object Text.StringBuilder
    [void]$b.Append("$fontFace<defs><clipPath id='sq'><rect width='1024' height='1024' rx='229'/></clipPath>")
    foreach ($pair in @(@('iD', $D), @('iT', $T), @('iP', $P), @('iS', $S))) {
        [void]$b.Append("<symbol id='$($pair[0])' viewBox='0 0 1024 1024'><g clip-path='url(#sq)'><rect width='1024' height='1024' fill='$($pair[1].bg)'/>$(Place $pair[1] 76.8 76.8 870.4)</g></symbol>")
    }
    [void]$b.Append("</defs><rect width='1600' height='1000' fill='$($palette.sheetBg)'/>")
    [void]$b.Append("<text class='w' x='60' y='66' font-size='36' fill='$($palette.cream)'>Sonance &#183; il marchio</text>")
    [void]$b.Append("<rect x='60' y='100' width='420' height='420' rx='40' fill='$($palette.panel)'/><use href='#iD' x='120' y='160' width='300' height='300'/>")
    $x = 540
    foreach ($id in 'iT', 'iP', 'iS') {
        [void]$b.Append("<use href='#$id' x='$x' y='100' width='200' height='200'/>"); $x += 230
    }
    $x = 540
    foreach ($s in 120, 60, 40, 29) {
        [void]$b.Append("<use href='#iD' x='$x' y='360' width='$s' height='$s'/>")
        $x += $s + 24
    }
    [void]$b.Append("<rect x='60' y='580' width='640' height='170' rx='24' fill='$($palette.panel)'/>")
    [void]$b.Append("$(Place $D 90 593 144)<text class='w' x='258' y='696' font-size='96' fill='$($palette.cream)'>Sonance</text>")
    [void]$b.Append("<text x='60' y='960' font-family='Segoe UI, sans-serif' font-size='15' fill='$($palette.caption)'>Icona &#183; tinted, su fondo chiaro, un solo colore &#183; taglie reali 120-29 px &#183; logo della Home</text>")
    Svg 1600 1000 $b.ToString()
}

New-Item -ItemType Directory -Force $outDir | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false
function Save([string] $name, [string] $svg) { [IO.File]::WriteAllText((Join-Path $outDir $name), $svg, $utf8) }

foreach ($mode in 'light', 'dark', 'tinted') { Save "app-icon-$mode.svg" (AppIcon (Theme $mode)) }
Save 'home-logo.svg' (HomeLogo (Theme 'dark'))
Save 'brand-sheet.svg' (Sheet)
Write-Output 'SVG written to assets/brand.'

if ($Png) {
    $export = Join-Path $PSScriptRoot 'Export-SvgPng.ps1'
    $iconSet = Join-Path $root 'App\Resources\Assets.xcassets\AppIcon.appiconset'
    & $export -Svg (Join-Path $outDir 'app-icon-*.svg') -OutDir $iconSet -Opaque
    & $export -Svg (Join-Path $outDir 'home-logo.svg') -OutDir (Join-Path $outDir 'png') -Scale 1, 2, 3
}
