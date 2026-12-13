param([string]$Godot = 'Godot_v4.7.2-stable_win64_console.exe')

$ErrorActionPreference = 'Stop'
$Project = Split-Path -Parent $PSScriptRoot
$TestId = [guid]::NewGuid().ToString('N')

# Each invocation starts a fresh engine process. Only the two test processes
# share this randomly named save. An unfinished run cannot spoil a later run.
function Invoke-LimanRegression([string]$Phase, [string]$Resolution) {
    # In Windows PowerShell redirected native stderr is an ErrorRecord.
    # Keep the complete log, including the assertion summary, before failing.
    $ErrorActionPreference = 'Continue'
    $output = & $Godot --headless --path $Project --resolution $Resolution --max-fps 150 --quit-after 60000 --script res://tests/regression.gd -- $Phase $Resolution $TestId 2>&1
    $status = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $output = $output | ForEach-Object { $_.ToString() }
    $qa = Join-Path $Project 'build\qa\v0.6.0'
    [System.IO.Directory]::CreateDirectory($qa) | Out-Null
    $output | Set-Content -LiteralPath (Join-Path $qa "scene-$Phase.log") -Encoding UTF8
    $output | Write-Output
    if ($status -ne 0 -or $output -match 'ERROR:' -or $output -notcontains "PASS $Phase $Resolution") {
        throw "Regression failed ($Phase $Resolution), engine exit code $status"
    }
}

Invoke-LimanRegression write 360x640
Invoke-LimanRegression read 360x800
