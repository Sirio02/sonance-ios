#Requires -Version 5.1
<#
.SYNOPSIS
  Installs the television's app on a Fire TV Stick over the home network (ADR 0070).

.DESCRIPTION
  Needs adb (Android platform-tools) in the PATH and "ADB debugging" on in the stick's developer options.
  The address is a parameter and is written nowhere. The old app is removed first: every CI build is signed
  with a debug key of its own, and Android refuses an update signed by another key.

.EXAMPLE
  powershell -NoProfile -File tools/tv/Install-TV.ps1 -Address <stick address> -Apk <path of the APK>
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Address,
    [Parameter(Mandatory = $true)][string]$Apk
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$package = 'io.github.sirio02.sonance.tv'

if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
    throw 'adb non trovato: serve la cartella platform-tools di Android nel PATH.'
}
if (-not (Test-Path -LiteralPath $Apk -PathType Leaf)) { throw 'APK non trovato: controlla il percorso.' }
$apkPath = (Resolve-Path -LiteralPath $Apk).ProviderPath
if ($Address -notmatch '^[A-Za-z0-9.-]+(:\d+)?$') { throw 'Indirizzo non valido.' }
if ($Address -notmatch ':\d+$') { $Address = "${Address}:5555" }

Write-Output 'Collegamento alla stick... (la prima volta conferma sul televisore "Consenti debug USB")'
# adb connect ends with code 0 even when it fails: the state of the device is what counts.
& adb connect $Address | Out-Null
$state = ''
for ($try = 0; $try -lt 20; $try++) {
    $line = @(& adb devices) | Where-Object { $_ -like "$Address*" } | Select-Object -First 1
    if ($line) { $state = ($line -split '\s+')[1] }
    if ($state -eq 'device') { break }
    Start-Sleep -Seconds 2
    if ($state -ne 'unauthorized') { & adb connect $Address | Out-Null }
}
if ($state -eq 'unauthorized') { throw 'La stick non ha autorizzato questo PC: conferma sul televisore e riprova.' }
if ($state -ne 'device') { throw 'Stick non raggiungibile: controlla indirizzo, rete e "Debug ADB" nelle opzioni sviluppatore.' }

Write-Output 'Tolgo la versione precedente (se non c''e'', va bene lo stesso)...'
& adb -s $Address uninstall $package | Out-Null

Write-Output 'Installazione...'
& adb -s $Address install $apkPath
if ($LASTEXITCODE -ne 0) { throw 'Installazione non riuscita: leggi il messaggio di adb qui sopra.' }

& adb -s $Address shell am start -n "$package/.MainActivity" | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'App installata ma non avviata: aprila dal televisore.' }

Write-Output ''
Write-Output 'Sonance TV e'' aperta. Sul televisore guarda:'
Write-Output '  1. "In attesa del telefono", con indirizzo, porta e "Annuncio attivo".'
Write-Output '  2. Il disco a sinistra e "Quadri/s": deve stare vicino a 60.'
Write-Output '  3. Con il telefono collegato: "Riserva" vicina a 150 ms e "Vuoti" fermo a 0.'
Write-Output '  4. "Tolti" e "Aggiunti" possono salire piano: e'' la correzione dei due orologi.'
