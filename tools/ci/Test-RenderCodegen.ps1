#Requires -Version 5.1
<#
.SYNOPSIS
  Release codegen check for the audio render path (ADR 0020 C2, ADR 0023, docs/design/render-path.md).

.DESCRIPTION
  Disassembles the app binary (otool -tV), starts at the render entry points and follows every direct
  call (bl / b) inside the binary. Fails when a forbidden runtime symbol (retain/release, allocation,
  exclusivity checks, swift_once, Objective-C messaging, locks, dispatch) is reachable, when an indirect
  call (blr) is reachable outside the allow-list, or when the walk is vacuous (no entry point found, too
  few functions visited).

  Entry points:
    - `_sonance_render_entry` (fixed name via @_silgen_name in src/SonanceAudio/Sources/RenderState.swift);
    - in binary mode, also every function whose demangled name matches -ClosurePattern (the
      AVAudioSourceNode block body in AudioGraph.build).
  The Objective-C block thunk around the closure is walked separately: it retains/releases the closure
  context once per callback (accepted in ADR 0023); any other forbidden call there fails the check.

  Self-test: -DisassemblyFile runs on a saved otool listing (tools/ci/fixtures/) without demangling.

.EXAMPLE
  pwsh tools/ci/Test-RenderCodegen.ps1 -Binary "$RUNNER_TEMP/dd/Build/Products/Release-iphoneos/Sonance.app/Sonance"
.EXAMPLE
  pwsh tools/ci/Test-RenderCodegen.ps1 -DisassemblyFile tools/ci/fixtures/codegen-clean.txt
#>
[CmdletBinding(DefaultParameterSetName = 'Binary')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Binary')][string]$Binary,
    [Parameter(Mandatory, ParameterSetName = 'Listing')][string]$DisassemblyFile,
    [string[]]$EntrySymbol = @('_sonance_render_entry'),
    [string]$ClosurePattern = '^(partial apply forwarder for )?closure #\d+ .* in SonanceAudio\.AudioGraph\.build\(sampleRate: ',
    # The Objective-C block thunk around the render closure retains and releases the closure context once
    # per callback (compiler-generated; ADR 0023 accepts it: uncontended atomic, no lock, no allocation).
    # Any other forbidden call in the thunk fails the check.
    # At most one of each, and only in the thunk function itself.
    [string[]]$ThunkAllowed = @('_swift_retain', '_swift_release'),
    # The only calls that may leave the binary from the render path (ADR 0023). Anything else fails, even
    # when it is not on the forbidden list: an unknown runtime or stdlib entry point is not trusted.
    [string[]]$AllowedExternal = @('_mach_absolute_time', '_memcpy', '_memmove', '_memset', '_bzero'),
    [string]$ThunkPattern = '^(reabstraction )?thunk .*AudioTimeStamp.*AudioBufferList',
    # Demangled-name regexes of functions allowed to make indirect calls (each entry needs a comment
    # in ADR 0023 explaining why the target is real-time safe).
    [string[]]$AllowIndirectIn = @(),
    [int]$MinFunctions = 2
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Forbidden callees (ADR 0020 C2 and audio.md "Forbidden on the render path"), matched on the symbol
# name without the leading underscore, case-insensitive.
$forbidden = [regex]::new(
    '^(swift_\S*(retain|release)\S*|swift_allocObject|swift_allocBox|swift_allocError|swift_slowAlloc|' +
    'swift_\S*dealloc\S*|swift_beginAccess|swift_once|swift_dynamicCast\S*|swift_getGenericMetadata|' +
    'swift_getWitnessTable|swift_getTypeByMangledName\S*|swift_task_\S*|swift_willThrow|' +
    'objc_msgSend\S*|objc_retain\S*|objc_release\S*|objc_autorelease\S*|objc_alloc\S*|objc_opt_\S*|' +
    'objc_storeStrong|objc_loadWeak\S*|_Block_copy|_Block_release|swift_weak\S*|swift_unknownObjectWeak\S*|' +
    '_Znwm|_Znam|_ZdlPv|_ZdaPv|' +
    'malloc\S*|calloc|realloc|free|posix_memalign|pthread_mutex_\S*|pthread_rwlock_\S*|' +
    'os_unfair_lock_\S*|dispatch_\S*|os_log\S*|_os_log\S*|usleep|nanosleep|sleep)$',
    'IgnoreCase')

$instrRx = [regex]::new('^([0-9a-fA-F]{8,16})\s+(\S+)\s*(.*)$')
$stubRx = [regex]::new('symbol stub for:\s*(\S+)')

# ---- 1. Disassembly --------------------------------------------------------------------------------
if ($PSCmdlet.ParameterSetName -eq 'Binary') {
    if (-not (Test-Path -LiteralPath $Binary)) { throw "Binary not found: $Binary" }
    $listing = Join-Path ([IO.Path]::GetTempPath()) "sonance-otool-$PID.txt"
    & otool -tV $Binary > $listing
    if ($LASTEXITCODE -ne 0) { throw "otool failed ($LASTEXITCODE)" }
} else {
    $listing = $DisassemblyFile
}

# ---- 2. Split into functions -----------------------------------------------------------------------
$functions = [System.Collections.Generic.Dictionary[string, object]]::new()
$starts = [System.Collections.Generic.List[object]]::new()   # (address, name), in file order
$current = $null
foreach ($line in [IO.File]::ReadLines((Resolve-Path -LiteralPath $listing))) {
    if ($line.Length -eq 0) { continue }
    $m = $instrRx.Match($line)
    if ($m.Success -and $null -ne $current) {
        $addr = [Convert]::ToUInt64($m.Groups[1].Value, 16)
        if ($current.Instructions.Count -eq 0) { $starts.Add([pscustomobject]@{ Address = $addr; Name = $current.Name }) }
        $current.Instructions.Add([pscustomobject]@{ Address = $addr; Op = $m.Groups[2].Value; Args = $m.Groups[3].Value })
        continue
    }
    if ($line.EndsWith(':') -and -not $m.Success) {
        $name = $line.Substring(0, $line.Length - 1)
        $current = [pscustomobject]@{ Name = $name; Instructions = [System.Collections.Generic.List[object]]::new() }
        $functions[$name] = $current
    }
}
$starts = @($starts | Sort-Object Address)
$startAddrs = [uint64[]]@($starts | ForEach-Object Address)

function Find-FunctionAt([uint64]$address) {
    $i = [Array]::BinarySearch($startAddrs, $address)
    if ($i -lt 0) { $i = (-bnot $i) - 1 }
    if ($i -lt 0) { return $null }
    return $starts[$i].Name
}

# ---- 3. Demangling (binary mode) and entry points --------------------------------------------------
$demangled = @{}
if ($PSCmdlet.ParameterSetName -eq 'Binary') {
    $names = [string[]]@($functions.Keys)
    $out = [string[]]@($names | & xcrun swift-demangle)
    if ($LASTEXITCODE -ne 0 -or $out.Count -ne $names.Count) { throw 'swift-demangle failed or changed the line count' }
    for ($i = 0; $i -lt $names.Count; $i++) { $demangled[$names[$i]] = $out[$i] }
}
function Get-Display([string]$name) { if ($demangled.ContainsKey($name)) { $demangled[$name] } else { $name } }

$entries = [System.Collections.Generic.List[string]]::new()
foreach ($e in $EntrySymbol) { if ($functions.ContainsKey($e)) { $entries.Add($e) } }
$thunks = [System.Collections.Generic.List[string]]::new()
foreach ($kv in $demangled.GetEnumerator()) {
    if ($kv.Value -match $ClosurePattern) { $entries.Add($kv.Key) }
    elseif ($kv.Value -match $ThunkPattern) { $thunks.Add($kv.Key) }
}

# ---- 4. Walk ---------------------------------------------------------------------------------------
$condRx = [regex]::new('^(b\.\w+|cbz|cbnz|tbz|tbnz)$')
$indirectRx = [regex]::new('^(blr|br)(aa|ab|aaz|abz)?$')
$lastOperandRx = [regex]::new('(0x[0-9a-fA-F]+|[_$A-Za-z][^\s,;]*)\s*(;.*)?$')

function Get-Context($list, [int]$k) {
    # The three instructions before $k (register loads show which field is involved).
    $parts = @(for ($j = [Math]::Max(0, $k - 3); $j -lt $k; $j++) { "$($list[$j].Op) $($list[$j].Args)".Trim() })
    return ('0x{0:x}: {1}' -f $list[$k].Address, ($parts -join ' | '))
}

function Invoke-Walk([string[]]$roots) {
    $parent = @{}
    $queue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($r in $roots) { if (-not $parent.ContainsKey($r)) { $parent[$r] = $null; $queue.Enqueue($r) } }
    $calls = [System.Collections.Generic.List[object]]::new()       # calls that leave the binary
    $indirect = [System.Collections.Generic.List[object]]::new()
    $unresolved = [System.Collections.Generic.List[object]]::new()
    while ($queue.Count -gt 0) {
        $fn = $queue.Dequeue()
        $list = $functions[$fn].Instructions
        for ($k = 0; $k -lt $list.Count; $k++) {
            $ins = $list[$k]
            $op = $ins.Op
            if ($indirectRx.IsMatch($op)) {
                # `br` after an `adr` in the previous four instructions is a switch jump table (same function).
                $jumpTable = $false
                if ($op -like 'br*') {
                    for ($j = [Math]::Max(0, $k - 4); $j -lt $k; $j++) { if ($list[$j].Op -eq 'adr') { $jumpTable = $true } }
                }
                if (-not $jumpTable) { $indirect.Add([pscustomobject]@{ Function = $fn; Op = $op; Context = (Get-Context $list $k) }) }
                continue
            }
            $isCall = $op -eq 'bl' -or $op -eq 'b'
            if (-not $isCall -and -not $condRx.IsMatch($op)) { continue }
            $target = $null
            $stub = $stubRx.Match($ins.Args)
            if ($stub.Success) {
                $target = $stub.Groups[1].Value
            } else {
                $operand = $lastOperandRx.Match(($ins.Args -split '\s*;')[0].Trim())
                if (-not $operand.Success) { $unresolved.Add([pscustomobject]@{ Function = $fn; Context = (Get-Context $list $k) }); continue }
                $arg = $operand.Groups[1].Value
                if ($arg -match '^0x([0-9a-fA-F]+)$') {
                    $owner = Find-FunctionAt ([Convert]::ToUInt64($Matches[1], 16))
                    if ($null -eq $owner) { $unresolved.Add([pscustomobject]@{ Function = $fn; Context = (Get-Context $list $k) }); continue }
                    if ($owner -eq $fn) { continue }   # branch inside the same function
                    $target = $owner
                } else {
                    $target = $arg
                }
            }
            if ($functions.ContainsKey($target)) {
                if (-not $parent.ContainsKey($target)) { $parent[$target] = $fn; $queue.Enqueue($target) }
                continue
            }
            $calls.Add([pscustomobject]@{ Function = $fn; Symbol = $target; Context = (Get-Context $list $k) })
        }
    }
    $external = [System.Collections.Generic.SortedSet[string]]::new()
    foreach ($c in $calls) { $null = $external.Add($c.Symbol) }
    return [pscustomobject]@{
        Parent = $parent; Calls = $calls; Indirect = $indirect; External = $external; Unresolved = $unresolved
    }
}

function Get-Chain($walk, $fn) {
    # Untyped on purpose: a [string] variable turns $null into '' and the loop would never end.
    $chain = [System.Collections.Generic.List[string]]::new()
    while (-not [string]::IsNullOrEmpty($fn)) { $chain.Insert(0, (Get-Display $fn)); $fn = $walk.Parent[$fn] }
    return ($chain -join '  ->  ')
}

$failures = [System.Collections.Generic.List[string]]::new()
function Test-Walk($walk, [string]$label, [string[]]$extraAllowed, [string]$exemptFunction) {
    foreach ($c in $walk.Calls) {
        $where = "$(Get-Chain $walk $c.Function)`n    after: $($c.Context)"
        if ($c.Function -eq $exemptFunction -and $extraAllowed -contains $c.Symbol) { continue }
        if ($forbidden.IsMatch($c.Symbol.TrimStart('_'))) { $failures.Add("${label}: forbidden call $($c.Symbol) in: $where") }
        elseif ($AllowedExternal -notcontains $c.Symbol) { $failures.Add("${label}: call outside the allow-list $($c.Symbol) in: $where") }
    }
    foreach ($x in $walk.Indirect) {
        if ($x.Function -eq $exemptFunction) { continue }
        $display = Get-Display $x.Function
        $allowed = $false
        foreach ($p in $AllowIndirectIn) { if ($display -match $p) { $allowed = $true } }
        if (-not $allowed) { $failures.Add("${label}: indirect call ($($x.Op)) in: $(Get-Chain $walk $x.Function)`n    after: $($x.Context)") }
    }
    foreach ($u in $walk.Unresolved) { $failures.Add("${label}: branch target outside every function in: $(Get-Chain $walk $u.Function)`n    after: $($u.Context)") }
}

$closures = @($entries | Where-Object { $EntrySymbol -notcontains $_ })
if ($entries.Count -eq 0) { $failures.Add('No render entry point found (check @_silgen_name and -ClosurePattern).') }
if ($PSCmdlet.ParameterSetName -eq 'Binary') {
    # The closure and the thunk must both be found, or part of the callback would go unchecked.
    if ($closures.Count -eq 0) { $failures.Add('The render closure was not found (-ClosurePattern matches nothing).') }
    if ($thunks.Count -eq 0) { $failures.Add('The block thunk was not found (-ThunkPattern matches nothing).') }
}
$walk = Invoke-Walk $entries
if ($entries.Count -gt 0 -and $walk.Parent.Count -lt $MinFunctions) {
    $failures.Add("Walk visited $($walk.Parent.Count) function(s), fewer than ${MinFunctions}: the check would be vacuous.")
}
Test-Walk $walk 'Render path' @() ''

# The thunk: in the thunk function itself, at most one swift_retain and one swift_release (the closure
# context) and one indirect call (the closure, walked above as an entry). Everything it reaches gets the
# full policy.
$thunkSummary = [System.Collections.Generic.List[string]]::new()
foreach ($t in $thunks) {
    $tw = Invoke-Walk @($t)
    Test-Walk $tw 'Block thunk' $ThunkAllowed $t
    foreach ($sym in $ThunkAllowed) {
        $n = @($tw.Calls | Where-Object { $_.Function -eq $t -and $_.Symbol -eq $sym }).Count
        $thunkSummary.Add("$sym x$n")
        if ($n -gt 1) { $failures.Add("Block thunk: $sym called $n times (at most 1 accepted, ADR 0023) in $(Get-Display $t)") }
    }
    $ind = @($tw.Indirect | Where-Object { $_.Function -eq $t }).Count
    $thunkSummary.Add("indirect x$ind")
    if ($ind -gt 1) { $failures.Add("Block thunk: $ind indirect calls (at most 1, the closure) in $(Get-Display $t)") }
}

# ---- 5. Report -------------------------------------------------------------------------------------
$report = [System.Text.StringBuilder]::new()
$null = $report.AppendLine('### Render codegen check (ADR 0020 C2)')
$null = $report.AppendLine('')
$null = $report.AppendLine("Entry points: $($entries.Count), functions reached: $($walk.Parent.Count), " +
    "closures: $($closures.Count), thunks: $($thunks.Count), external calls: $($walk.External.Count), " +
    "indirect calls: $($walk.Indirect.Count), unresolved: $($walk.Unresolved.Count)")
$null = $report.AppendLine('')
$null = $report.AppendLine('Reached functions:')
foreach ($fn in ($walk.Parent.Keys | ForEach-Object { Get-Display $_ } | Sort-Object)) { $null = $report.AppendLine("- ``$fn``") }
$null = $report.AppendLine('')
$null = $report.AppendLine("External calls (allow-list: $($AllowedExternal -join ', ')):")
foreach ($s in $walk.External) { $null = $report.AppendLine("- ``$s``") }
foreach ($t in $thunks) {
    $null = $report.AppendLine('')
    $null = $report.AppendLine("Block thunk ``$(Get-Display $t)``: $($thunkSummary -join ', ') (one retain/release of the closure context accepted, ADR 0023)")
}
$related = @($demangled.GetEnumerator() | Where-Object { $_.Value -match 'AudioGraph\.build' } | ForEach-Object Value | Sort-Object)
if ($related.Count -gt 0) {
    $null = $report.AppendLine('')
    $null = $report.AppendLine("Functions named after AudioGraph.build (closure pattern check): $($related.Count)")
    foreach ($r in $related) { $null = $report.AppendLine("- ``$r``") }
}
$null = $report.AppendLine('')
if ($failures.Count -eq 0) {
    $null = $report.AppendLine('**Result: PASS** - no forbidden symbol reachable from the render entry.')
} else {
    $null = $report.AppendLine("**Result: FAIL** - $($failures.Count) problem(s):")
    foreach ($f in $failures) { $null = $report.AppendLine("- $f") }
}

$text = $report.ToString()
Write-Output $text
if ($env:GITHUB_STEP_SUMMARY) { Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $text }
if ($PSCmdlet.ParameterSetName -eq 'Binary') { Remove-Item -LiteralPath $listing -ErrorAction SilentlyContinue }
if ($failures.Count -gt 0) { exit 1 }
exit 0
