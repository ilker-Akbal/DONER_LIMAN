param(
    [string]$Godot = "Godot_v4.7.2-stable_win64_console.exe",
    [switch]$Probe
)
# Run sequentially, with other GPU tests and the emulator stopped. Each process
# receives a disposable, signed schema-3 profile independent of user://liman.cfg.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$fixtureRoot = Join-Path $root 'build\qa\v0.5.0\perf'
if ($Probe) { $fixtureRoot = Join-Path $fixtureRoot 'probe' }
New-Item -Path $fixtureRoot -ItemType Directory -Force | Out-Null
$scriptPath = Join-Path $PSScriptRoot 'compare.gd'
$utf = [Text.UTF8Encoding]::new($false)
$cache = @{}
$records = [System.Collections.Generic.List[object]]::new()

function New-LimanBenchmarkProfile([string]$Path, [bool]$Sound) {
    $body = "[save]`n`nschema=3`n`n[preferences]`n`nsound=" + $Sound.ToString().ToLowerInvariant() +
        "`nfast=false`nlanguage=`"tr`"`nvolume=75`nreduced=false`nlarge=false`ncontrast=false`n`n[completed]`n`n"
    foreach ($id in 1..108) { $body += "$id=99`n" }
    $body += "`n[repairs]`n`n1=3`n2=6`n3=9`n4=12`n5=12`n6=15`n7=15`n8=18`n"
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $digest = ([BitConverter]::ToString($hash.ComputeHash($utf.GetBytes($body)))).Replace('-', '').ToLowerInvariant() }
    finally { $hash.Dispose() }
    $header = ";D" + [char]0xf6 + "ner Liman SHA256 $digest`n"
    [IO.File]::WriteAllText($Path,$header + $body,$utf)
}

function Invoke-LimanComparison([string]$Version, [string]$Series, [int]$Run) {
    $name = "$Version-$Series-$Run"
    $pack = Join-Path $root "build\v$Version\windows\DonerLiman.pck"
    $fixture = Join-Path $fixtureRoot ("perf-profile-" + [Guid]::NewGuid().ToString('N') + ".cfg")
    $dest = Join-Path $fixtureRoot "$name.json"
    $log = Join-Path $fixtureRoot "$name.log"
    $order = $records.Count+1
    if (-not $cache.ContainsKey($Version)) { $cache[$Version] = (Get-FileHash -LiteralPath $pack -Algorithm SHA256).Hash.ToLowerInvariant() }
    New-LimanBenchmarkProfile $fixture ($Series -eq "sound")
    try {
        $argsList = @("--main-pack",$pack,"--script",$scriptPath,"--resolution","360x800","--rendering-method","gl_compatibility",
            "--max-fps","60","--disable-vsync","--language","tr","--quit-after","5000","--log-file",$log,
            "--",$fixture,$dest,"$Run",$Series,"$order",$cache[$Version])
        & $Godot @argsList
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $dest)) {throw "No valid result for $name"}
        $result = Get-Content -LiteralPath $dest -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $result.passed -or $result.app -ne $Version -or $result.pck_sha256 -ne $cache[$Version] -or
            (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR|ERROR:' -Quiet)) {throw "Failed run $name"}
        $gl = (Select-String -LiteralPath $log -Pattern 'OpenGL API' | Select-Object -First 1).Line
        if (-not $gl) { throw "Missing GPU driver evidence in $log" }
        $display = $result.display | ConvertTo-Json -Compress
        if ($records.Count -gt 0 -and ($gl -ne $records[0].driver -or $display -ne $records[0].display)) {
            throw "Different presentation environment in $name"
        }
        if ($Series -eq "sound" -and $result.display.audio -eq 'Dummy') { throw "No active audio driver in the sound-on run" }
        $trace = $result.actions | ForEach-Object { $_.action + "=" + $_.state }
        if ($records.Count -gt 0 -and ($trace -join '|') -ne $records[0].trace) {throw "Move or state mismatch in $name"}
        $stats = [ordered]@{}
        foreach ($s in @("dense_108","transitions","repair_9","complete_port")) { $stats[$s] = $result.frames.$s.summary }
        $records.Add([ordered]@{
            file = "$name.json"; app = $Version; series = $Series; repeat = $Run; launch_order = $order;
            pck_sha256 = $cache[$Version]; display = $display; driver = $gl; trace = ($trace -join '|');
            first_menu_post_draw_us = $result.startup.first_menu_post_draw_us;
            scenarios = $stats; overall = $result.overall; slices = $result.instrumented_slices; input = $result.dispatch_to
            observed = $result.observed; audio = $result.audio
        })
        Write-Output ("{0}: first menu {1} us, level 108 p95 {2} us" -f $name,$result.startup.first_menu_post_draw_us,$stats.dense_108.p95_us)
    }
    finally {
        foreach ($suffix in @("",".tmp",".bak")) {
            if (Test-Path -LiteralPath ($fixture+$suffix)) { Remove-Item -LiteralPath ($fixture+$suffix) }
        }
    }
}

if ($Probe) {
    Invoke-LimanComparison '0.4.0' 'probe' 0
    return
}
# Swap first/second within matched pairs to vary launch order.
foreach ($iteration in 1..3) {
    $orderList = if ($iteration -eq 2) { @('0.5.0','0.4.0') } else { @('0.4.0','0.5.0') }
    foreach ($appVersion in $orderList) {
        Invoke-LimanComparison $appVersion 'sound' $iteration
    }
}
$resultSet = [ordered]@{
    method = "Three matched rounds, same external Godot runner, packed release resources. Normal time scale. Engine frame_post_draw intervals in microseconds include pacing. No physical presentation measurement."
    startup = "first_menu_post_draw_us from engine monotonic epoch; not process launch to screen. First of each series and subsequent launches retained separately."
    cache = "No forced cache clear. OS, driver and engine shader caches may predate the batch. Each run is a new process with identical isolated starting progress. Package hash read before first run of each version."
    setup = "108 synthetic scores, 8 purchased repairs. Turkish. First 12 level 108 moves by synthetic touch, ninth purchase by touch, full port and programmatic scene transitions. No time acceleration. Optional 0.5.0 hint measured after common cases."
    settings = ($records[0].display | ConvertFrom-Json)
    design_p95_target_us = 20000
    harness_sha256 = (Get-FileHash -LiteralPath $scriptPath).Hash.ToLowerInvariant()
    runs = $records
}
[IO.File]::WriteAllText((Join-Path $fixtureRoot 'comparison.json'), ($resultSet | ConvertTo-Json -Depth 12), $utf)
