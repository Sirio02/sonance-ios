<#
.SYNOPSIS
  Renders SVG files to PNG with Microsoft Edge in headless mode (already on Windows, nothing to install).
.DESCRIPTION
  The PNG size is the SVG's width/height attributes times each scale (1x/2x/3x for SPEC 5 exports).
  Output: <OutDir>/<name>.png at scale 1, <name>@2x.png and <name>@3x.png above it.
.EXAMPLE
  powershell -File tools/brand/Export-SvgPng.ps1 -Svg assets/brand/brand-sheet.svg -Opaque -OutDir $env:TEMP/sonance-png
#>
param(
    [Parameter(Mandatory)] [string[]] $Svg,
    [Parameter(Mandatory)] [string] $OutDir,
    [int[]] $Scale = @(1),
    # Keep Edge's white page behind the SVG (app icons must be opaque); otherwise the PNG is transparent.
    [switch] $Opaque
)
$ErrorActionPreference = 'Stop'

function Find-Edge {
    $candidates = @(
        (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' -ErrorAction SilentlyContinue).'(default)',
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )
    $core = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft\EdgeCore" -Directory -ErrorAction SilentlyContinue |
        Sort-Object { try { [version]$_.Name } catch { [version]'0.0' } } -Descending |
        ForEach-Object { Join-Path $_.FullName 'msedge.exe' }
    foreach ($c in @($candidates) + @($core)) { if ($c -and (Test-Path $c)) { return $c } }
    throw 'Microsoft Edge not found.'
}

# With `powershell -File` a list arrives as one string: accept commas and wildcards.
$Svg = @($Svg | ForEach-Object { $_ -split ',' } | Where-Object { $_ } |
    ForEach-Object { Get-ChildItem -Path $_.Trim() -File } | ForEach-Object FullName)
$edge = Find-Edge
$profileDir = Join-Path $env:TEMP 'sonance-edge-render'
New-Item -ItemType Directory -Force $OutDir | Out-Null
$outFull = (Resolve-Path $OutDir).Path

foreach ($file in $Svg) {
    $full = (Resolve-Path $file).Path
    [xml]$doc = Get-Content -Raw -Encoding UTF8 $full
    $w = [int]$doc.svg.width; $h = [int]$doc.svg.height
    if ($w -le 0 -or $h -le 0) { throw "$file needs integer width and height attributes." }
    $name = [IO.Path]::GetFileNameWithoutExtension($full)
    foreach ($s in $Scale) {
        $suffix = if ($s -eq 1) { '' } else { "@${s}x" }
        $png = Join-Path $outFull "$name$suffix.png"
        if (Test-Path $png) { Remove-Item $png -Force }
        $url = 'file:///' + ($full -replace '\\', '/')
        # Start-Process joins arguments with spaces, so quote every value that may contain one.
        # --allow-file-access-from-files lets the SVG load assets/fonts through @font-face; the virtual time
        # budget lets that font load finish before the screenshot (otherwise a fallback serif may be drawn).
        $edgeArgs = @('--headless=new', '--disable-gpu', '--hide-scrollbars', '--allow-file-access-from-files',
            '--virtual-time-budget=3000',
            "--user-data-dir=`"$profileDir`"",
            "--window-size=$w,$h", "--force-device-scale-factor=$s", "--screenshot=`"$png`"",
            "`"$($url -replace ' ', '%20')`"")
        if (-not $Opaque) { $edgeArgs = @('--default-background-color=00000000') + $edgeArgs }
        $p = Start-Process -FilePath $edge -ArgumentList $edgeArgs -Wait -PassThru -WindowStyle Hidden
        if ($p.ExitCode -ne 0 -or -not (Test-Path $png)) { throw "Edge failed on $file (exit $($p.ExitCode))." }
        Write-Output "$name$suffix.png  $($w * $s)x$($h * $s)"
    }
}
