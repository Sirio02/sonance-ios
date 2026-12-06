<#
.SYNOPSIS
  Generates the Sonance brand assets of SPEC 5 as SVG, then renders the PNGs with Export-SvgPng.ps1.
.DESCRIPTION
  Mark: concept A "Risonanza" (ADR 0025). Colours are the brand tokens (OKLCH in
  src/SonanceCore/Sources/DesignTokens.swift, docs/DESIGN.md; a test checks the hex literals below). The
  wordmark is Fraunces (OFL, assets/fonts), loaded by each SVG through @font-face. Everything is drawn from
  code; no external assets. Output in assets/brand/:
    app-icon-{light,dark,tinted}.svg   1024, opaque, glyph only (PNG goes to the app's AppIcon set)
    home-logo-{light,dark}.svg         glyph + wordmark, no motto, transparent
    splash-{light,dark}-{it,en}.svg    glyph + wordmark + motto on the theme background (final frame)
    vinyl-label.svg                    default label for tracks without a cover
    brand-sheet.svg                    review sheet (icons at real sizes, lockups)
.PARAMETER Png
  Also render the PNGs (1x/2x/3x; icons 1x into App/Resources/Assets.xcassets/AppIcon.appiconset).
#>
param([switch] $Png)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$outDir = Join-Path $root 'assets\brand'

function N([double] $x) { $x.ToString('0.##', $inv) }

$palette = @{
    # Brand tokens: must equal BrandColor in src/SonanceCore/Sources/DesignTokens.swift (checked by a test).
    espresso = '#2B221D'; ink = '#18120F'; cream = '#F3ECE0'; terracotta = '#BF623D'
    # Review sheet only, not brand colours. The tinted icon uses system grayscale (black, white, #B4B4B4).
    sheetBg = '#E6E0D6'; caption = '#6B5D52'
}
$fontFace = "<style>@font-face{font-family:'Fraunces';src:url('../fonts/Fraunces-Variable.ttf') format('truetype');" +
    "font-weight:100 900;}.w{font-family:'Fraunces',serif;font-variation-settings:'SOFT' 100,'WONK' 0;" +
    "font-optical-sizing:auto;}</style>"
$motto = @{ it = 'Lascialo girare.'; en = 'Let it spin.' }

function Theme([string] $mode) {
    switch ($mode) {
        'light' { @{ bg = $palette.cream; fg = $palette.espresso; label = $palette.terracotta; hole = $palette.cream } }
        'dark' { @{ bg = $palette.ink; fg = $palette.cream; label = $palette.terracotta; hole = $palette.ink } }
        # Tinted home screen (iOS 18+): grayscale on black, the system applies the tint.
        'tinted' { @{ bg = '#000000'; fg = '#FFFFFF'; label = '#B4B4B4'; hole = '#000000' } }
    }
}

# The mark: the label is the source, five rings spread out like resonance and fade (ADR 0025).
function Glyph($t) {
    $rings = @(@(178, 26, 1.0), @(240, 22, 0.78), @(311, 18, 0.58), @(390, 14, 0.4), @(474, 10, 0.24))
    $out = foreach ($ring in $rings) {
        "<circle cx='512' cy='512' r='$($ring[0])' fill='none' stroke='$($t.fg)' stroke-width='$($ring[1])' opacity='$(N $ring[2])'/>"
    }
    ($out -join '') + "<circle cx='512' cy='512' r='118' fill='$($t.label)'/>" +
        "<circle cx='512' cy='512' r='17' fill='$($t.hole)'/>"
}

function Svg([int] $w, [int] $h, [string] $body, [string] $viewBox = "0 0 $w $h") {
    "<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' width='$w' height='$h' viewBox='$viewBox'>$body</svg>`n"
}

# Glyph placed at (x, y) with side s, inside another document.
function Place($t, [double] $x, [double] $y, [double] $s) {
    "<svg x='$(N $x)' y='$(N $y)' width='$(N $s)' height='$(N $s)' viewBox='0 0 1024 1024'>$(Glyph $t)</svg>"
}

function AppIcon($t) { Svg 1024 1024 "<rect width='1024' height='1024' fill='$($t.bg)'/>$(Glyph $t)" }

function HomeLogo($t) {
    Svg 560 160 ("$fontFace$(Place $t 8 8 144)" +
        "<text class='w' x='176' y='111' font-size='96' fill='$($t.fg)'>Sonance</text>")
}

function Splash($t, [string] $lang) {
    Svg 390 844 ("$fontFace<rect width='390' height='844' fill='$($t.bg)'/>$(Place $t 105 262 180)" +
        "<text class='w' x='195' y='520' font-size='54' text-anchor='middle' fill='$($t.fg)'>Sonance</text>" +
        "<text class='w' x='195' y='560' font-size='20' text-anchor='middle' fill='$($t.fg)' opacity='0.72'>$($motto[$lang])</text>")
}

# Default label (SPEC 5 item 4): the terracotta label with the mark's rings in cream, small spindle hole.
function VinylLabel {
    $c = $palette.cream
    $rings = foreach ($ring in @(@(150, 16, 0.9), @(200, 12, 0.6), @(244, 8, 0.35))) {
        "<circle cx='256' cy='256' r='$($ring[0])' fill='none' stroke='$c' stroke-width='$($ring[1])' opacity='$(N $ring[2])'/>"
    }
    Svg 512 512 ("<circle cx='256' cy='256' r='256' fill='$($palette.terracotta)'/>" + ($rings -join '') +
        "<circle cx='256' cy='256' r='70' fill='$c' opacity='0.14'/><circle cx='256' cy='256' r='12' fill='$($palette.ink)'/>")
}

function Sheet {
    $L = Theme 'light'; $D = Theme 'dark'; $T = Theme 'tinted'
    $b = New-Object Text.StringBuilder
    [void]$b.Append("$fontFace<defs><clipPath id='sq'><rect width='1024' height='1024' rx='229'/></clipPath>")
    foreach ($pair in @(@('iL', $L), @('iD', $D), @('iT', $T))) {
        [void]$b.Append("<symbol id='$($pair[0])' viewBox='0 0 1024 1024'><g clip-path='url(#sq)'><rect width='1024' height='1024' fill='$($pair[1].bg)'/>$(Glyph $pair[1])</g></symbol>")
    }
    [void]$b.Append("</defs><rect width='1600' height='1000' fill='$($palette.sheetBg)'/>")
    [void]$b.Append("<text class='w' x='60' y='66' font-size='36' fill='$($palette.espresso)'>Sonance &#183; asset del brand</text>")
    $x = 60
    foreach ($id in 'iL', 'iD', 'iT') {
        [void]$b.Append("<use href='#$id' x='$x' y='100' width='300' height='300'/>"); $x += 330
    }
    $x = 1060
    foreach ($s in 120, 60, 40, 29) {
        [void]$b.Append("<use href='#iL' x='$x' y='100' width='$s' height='$s'/><use href='#iD' x='$x' y='260' width='$s' height='$s'/>")
        $x += $s + 24
    }
    foreach ($row in @(@{ y = 450; t = $L }, @{ y = 650; t = $D })) {
        [void]$b.Append("<rect x='60' y='$($row.y)' width='640' height='170' rx='24' fill='$($row.t.bg)'/>")
        [void]$b.Append("$(Place $row.t 90 ($row.y + 13) 144)<text class='w' x='258' y='$($row.y + 116)' font-size='96' fill='$($row.t.fg)'>Sonance</text>")
    }
    foreach ($col in @(@{ x = 760; t = $L; lang = 'it' }, @{ x = 1000; t = $D; lang = 'en' })) {
        [void]$b.Append("<svg x='$($col.x)' y='430' width='210' height='454' viewBox='0 0 390 844'><rect width='390' height='844' rx='40' fill='$($col.t.bg)'/>")
        [void]$b.Append("$(Place $col.t 105 262 180)<text class='w' x='195' y='520' font-size='54' text-anchor='middle' fill='$($col.t.fg)'>Sonance</text>")
        [void]$b.Append("<text class='w' x='195' y='560' font-size='20' text-anchor='middle' fill='$($col.t.fg)' opacity='0.72'>$($motto[$col.lang])</text></svg>")
    }
    [void]$b.Append("<svg x='1250' y='480' width='280' height='280' viewBox='0 0 512 512'>$((VinylLabel) -replace '^<svg[^>]*>|</svg>\s*$', '')</svg>")
    [void]$b.Append("<text x='60' y='960' font-family='Segoe UI, sans-serif' font-size='15' fill='$($palette.caption)'>Icona chiara / scura / tinted &#183; taglie reali 120-29 px &#183; logo Home &#183; splash IT/EN (fotogramma finale) &#183; etichetta predefinita</text>")
    Svg 1600 1000 $b.ToString()
}

New-Item -ItemType Directory -Force $outDir | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false
function Save([string] $name, [string] $svg) { [IO.File]::WriteAllText((Join-Path $outDir $name), $svg, $utf8) }

foreach ($mode in 'light', 'dark', 'tinted') { Save "app-icon-$mode.svg" (AppIcon (Theme $mode)) }
foreach ($mode in 'light', 'dark') {
    Save "home-logo-$mode.svg" (HomeLogo (Theme $mode))
    foreach ($lang in 'it', 'en') { Save "splash-$mode-$lang.svg" (Splash (Theme $mode) $lang) }
}
Save 'vinyl-label.svg' (VinylLabel)
Save 'brand-sheet.svg' (Sheet)
Write-Output 'SVG written to assets/brand.'

if ($Png) {
    $export = Join-Path $PSScriptRoot 'Export-SvgPng.ps1'
    $iconSet = Join-Path $root 'App\Resources\Assets.xcassets\AppIcon.appiconset'
    & $export -Svg (Join-Path $outDir 'app-icon-*.svg') -OutDir $iconSet -Opaque
    & $export -Svg ((Join-Path $outDir 'home-logo-*.svg'), (Join-Path $outDir 'splash-*.svg'),
        (Join-Path $outDir 'vinyl-label.svg')) -OutDir (Join-Path $outDir 'png') -Scale 1, 2, 3
}
