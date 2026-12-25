param([switch] $FirstLBufferedFixture, [switch] $CreatorDispatchFixture)

$ErrorActionPreference = 'Stop'
if ($FirstLBufferedFixture -and $CreatorDispatchFixture) { throw 'Select only one generated Win32 fixture' }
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
    $target = if ($FirstLBufferedFixture) { 'first_l_buffered_fixture' } elseif ($CreatorDispatchFixture) { 'owned_creator_dispatch_fixture' } else { 'codepage_probe' }
    cmake --build "$build" --config Release --target $target
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the selected Win32 canary' }
    if ($FirstLBufferedFixture) {
        $probe = Join-Path $build 'Release/first_l_buffered_fixture.exe'
        $line = @(& $probe)
        $code = $LASTEXITCODE
        if ($line.Count -ne 1 -or $line[0] -cnotmatch '^result=(both_observed|not_interactive|clock_unavailable|owner_unavailable|device_unavailable|baseline_unverified|pre_submit_refused|submit_zero|submit_partial|submission_unverified|ownership_or_message_refused|poll_refused|buffer_order_refused|directinput_pair_only|win32_pair_only|receipt_unobserved) old_clock=(within|refused|unobserved) di_vs_precise=(earlier|equal|later|unobserved) di_vs_winmm=(earlier|equal|later|unobserved) di_win32_time=(equal|different|unobserved) empty_winmm_span=(within|before_empty|beyond_span|half_wrap|unobserved) empty_tickcount_span=(within|before_empty|beyond_span|half_wrap|unobserved)$' -or
            ($code -eq 0) -ne $line[0].StartsWith('result=both_observed ') -or
            ($code -eq 0 -and $line[0] -cmatch ' empty_(winmm|tickcount)_span=unobserved(?: |$)') -or
            ($code -ne 0 -and $line[0] -cnotmatch ' empty_winmm_span=unobserved empty_tickcount_span=unobserved$')) {
            throw 'Unexpected generated buffered-input receipt'
        }
        Write-Output ('HY_WINDOWS_FIRST_L_BUFFERED ' + $line[0] + ' ORIGINAL_PAIR=NOT_RUN')
        if ($code -ne 0) { exit $code }

        # A separate generated process requests a 1ms WinMM period, seeks a
        # bounded early coarse-tick phase without input, and sends at most one
        # marked L pair. An unavailable phase is a genuine untested outcome.
        $PSNativeCommandUseErrorActionPreference = $false
        $phase = @(& $probe '--highres-phase')
        $phaseCode = $LASTEXITCODE
        $notRun = '^result=(timer_resolution_unavailable|phase_unavailable) old_clock=unobserved di_vs_precise=unobserved di_vs_winmm=unobserved di_win32_time=unobserved empty_winmm_span=unobserved empty_tickcount_span=unobserved$'
        if ($phaseCode -eq 2 -and $phase.Count -eq 1 -and $phase[0] -cmatch $notRun) {
            Write-Output ('HY_WINDOWS_FIRST_L_PHASE ' + $phase[0] + ' ORIGINAL_PAIR=NOT_RUN')
            exit 0
        }
        $measured = '^result=both_observed old_clock=(within|refused) di_vs_precise=(earlier|equal|later|unobserved) di_vs_winmm=(earlier|equal|later|unobserved) di_win32_time=(equal|different) empty_winmm_span=(within|before_empty|beyond_span|half_wrap) empty_tickcount_span=(within|before_empty|beyond_span|half_wrap)$'
        if ($phaseCode -ne 0 -or $phase.Count -ne 2 -or
            $phase[0] -cnotmatch '^phase=highres_requested coarse_bucket=(stable|changed) di_empty_coarse=(both_equal|not_both_equal)$' -or
            $phase[1] -cnotmatch $measured -or
            ($phase[0].EndsWith(' di_empty_coarse=both_equal') -and
             $phase[1] -cnotmatch ' empty_winmm_span=before_empty empty_tickcount_span=within$')) {
            throw 'Unexpected generated high-resolution phase receipt'
        }
        Write-Output ('HY_WINDOWS_FIRST_L_PHASE ' + $phase[0] + ' ' + $phase[1] + ' ORIGINAL_PAIR=NOT_RUN')
        exit 0
    }
    if ($CreatorDispatchFixture) {
        $PSNativeCommandUseErrorActionPreference = $false
        $line = @(& (Join-Path $build 'Release/owned_creator_dispatch_fixture.exe') 2>$null)
        $code = $LASTEXITCODE
        $grammar = '^ENTIS_CREATOR_DISPATCH=(?<result>queued_hook_observed|dispatch_only_sent_control_observed|fixture_requires_x86|fixture_setup_unverified|fixture_cleanup_unverified|fixture_delivery_or_scope_unverified|hook_unavailable|direct_control_unobserved|queued_hook_partial) ORIGINAL=NOT_RUN$'
        if ($line.Count -eq 1 -and $line[0] -cmatch $grammar) {
            $result = $Matches.result
            $measured = $result -cin @('queued_hook_observed', 'dispatch_only_sent_control_observed')
            if (($code -eq 0 -and $measured) -or ($code -eq 2 -and !$measured)) {
                Write-Output ('ENTIS_CREATOR_DISPATCH=' + $result + ' ORIGINAL=NOT_RUN')
                exit $code
            }
        }
        Write-Output 'ENTIS_CREATOR_DISPATCH=receipt_unverified ORIGINAL=NOT_RUN'
        exit 2
    }
    cmake --build "$build" --config Release --target owned_hwnd_fixture
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the generated Win32 HWND canary' }
    $window = @(& (Join-Path $build 'Release/owned_hwnd_fixture.exe'))
    if ($LASTEXITCODE -ne 0 -or $window.Count -ne 1 -or
        $window[0] -cnotmatch '^HWND_CANARY_PASS:[1-9][0-9]{0,2}$') {
        throw 'Generated Win32 HWND or procedure provenance canary did not qualify'
    }
    Write-Output ('ENTIS_WINDOWS_HWND ' + $window[0] + ' ORIGINAL=NOT_RUN')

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
