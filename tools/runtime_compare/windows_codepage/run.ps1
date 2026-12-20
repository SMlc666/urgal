$ErrorActionPreference = 'Stop'
$root = Join-Path $env:RUNNER_TEMP ('urgal-codepage-' + [Guid]::NewGuid())
$build = Join-Path $root 'build'
$plainDir = Join-Path $root 'plain'
$localDir = Join-Path $root 'ja-JP'

function Write-Receipt([string] $Mode, [string] $Exe) {
    $lines = @(& $Exe)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -ne 1 -or
        $lines[0] -cnotmatch '^acp=[0-9]{1,5} dbcs=[01] cpinfo=[01] max_char_size=[0-9]{1,2} lead82=[01] leade0=[01] fixture=[01] gdi_available=[01] gdi_match=[01]$') {
        throw 'Unexpected Win32 code-page canary receipt'
    }
    Write-Output ('HY_WINDOWS_CODEPAGE mode=' + $Mode + ' ' + $lines[0])
}

try {
    cmake -S "$PSScriptRoot" -B "$build" -A Win32
    if ($LASTEXITCODE -ne 0) { throw 'Could not configure the Win32 code-page canary' }
    cmake --build "$build" --config Release --target codepage_probe
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the Win32 code-page canary' }
    New-Item -ItemType Directory -Path $plainDir, $localDir | Out-Null
    $source = Join-Path $build 'Release/codepage_probe.exe'
    $plain = Join-Path $plainDir 'codepage_probe.exe'
    $local = Join-Path $localDir 'codepage_probe.exe'
    Copy-Item -LiteralPath $source -Destination $plain
    Copy-Item -LiteralPath $source -Destination $local
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $plain).Hash -cne
        (Get-FileHash -Algorithm SHA256 -LiteralPath $local).Hash) {
        throw 'Code-page canary control executables do not match'
    }
    # Distinct paths keep the loader's per-executable manifest cache out of the comparison.
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'ja-JP.manifest') -Destination ($local + '.manifest')
    $clock = @(& $plain '--first-l-clock')
    $clockExit = $LASTEXITCODE
    if ($clock.Count -ne 1 -or $clock[0] -cnotmatch '^legacy_kernel32=[01] precise_read=(verified|module_unavailable|symbol_unavailable|reading_unavailable)$') {
        throw 'Unexpected x86 realtime API canary receipt'
    }
    Write-Output ('HY_WINDOWS_CLOCK_X86 ' + $clock[0])
    if ($clockExit -ne 0) { throw 'The x86 realtime API canary could not read uptime' }
    $savedClockProbe = $env:URGAL_TEST_X86_CLOCK_PROBE
    try {
        $env:URGAL_TEST_X86_CLOCK_PROBE = $plain
        & py -3.12 -B -m unittest discover -s (Split-Path $PSScriptRoot) -p 'test_windows_game_input.py' -k CrossBitnessClockContract -q
        if ($LASTEXITCODE -ne 0) { throw 'x86/x64 clock calibration contract failed' }
    } finally {
        $env:URGAL_TEST_X86_CLOCK_PROBE = $savedClockProbe
    }
    Write-Receipt 'plain' $plain
    Write-Receipt 'ja-JP' $local
} finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
