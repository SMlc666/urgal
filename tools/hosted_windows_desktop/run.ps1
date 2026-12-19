param([switch] $SelfcheckOnly, [switch] $KeyOnly, [switch] $WgcKey, [switch] $WgcChild, [string] $BuildPinnedHy)

$ErrorActionPreference = 'Stop'
$code = 2
$controls = 'not_verified'
$scratch = $null
$library = $null

function Write-WgcBuildDiagnostics($log) {
    # Select only primary compiler errors, not source locations, template
    # traces, or arbitrary tool lines. Redact a path and everything after it
    # before printing a bounded single-line message from the generated build.
    $diagnostic = '(?:^|:\s*)(?:fatal\s+)?error\s+((?:CS?|LNK)\d{4}):\s*(.*)$'
    $seen = @{}
    $printed = 0
    foreach ($line in (Get-Content -LiteralPath $log -TotalCount 256)) {
        if ($line -notmatch $diagnostic) { continue }
        $errorCode = $Matches[1]
        $detail = $Matches[2] -replace '(?:[A-Za-z]:)?[\\/].*$', ' [path omitted]'
        $detail = ($detail -replace '[^ -~]', ' ' -replace '\s+', ' ').Trim()
        if ($detail.Length -gt 200) { $detail = $detail.Substring(0, 200) }
        $entry = $errorCode + ': ' + $detail
        if ($seen.ContainsKey($entry)) { continue }
        $seen[$entry] = $true
        [Console]::WriteLine('WINDOWS_WGC_BUILD_DIAGNOSTIC=' + $entry)
        if ((++$printed) -ge 4) { break }
    }
}

function Build-WgcHelper($directory) {
    if (-not [Environment]::Is64BitProcess) {
        throw 'x64 PowerShell is required for the WGC helper'
    }
    $finder = Join-Path "${env:ProgramFiles(x86)}" 'Microsoft Visual Studio\Installer\vswhere.exe'
    $location = & $finder -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $location) { throw 'an installed Visual C++ toolchain is required' }
    $developer = Join-Path $location 'Common7\Tools\Launch-VsDevShell.ps1'
    & $developer -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
    $sdk = Join-Path (Join-Path $env:WindowsSdkDir 'Include') $env:WindowsSDKVersion
    $projection = Join-Path $sdk 'cppwinrt'
    if (-not (Test-Path -LiteralPath (Join-Path $projection 'winrt\Windows.Graphics.Capture.h'))) {
        throw 'Windows SDK C++/WinRT headers are required'
    }
    $inputFile = Join-Path $PSScriptRoot 'desktop_canary_wgc.cpp'
    $dll = Join-Path $directory 'urgal_wgc_canary.dll'
    Push-Location $directory
    try {
        # C++20 uses standard coroutines rather than MSVC's removed experimental headers.
        # Link the SDK's WinRT umbrella and the OLE error/string ABI explicitly.
        # No installed dependency, and no writes to the checkout.
        & cl.exe /nologo /LD /std:c++20 /EHsc /W4 /permissive- /O2 /D_WIN32_WINNT=0x0A00 "/I$projection" $inputFile /link "/OUT:$dll" d3d11.lib windowsapp.lib oleaut32.lib user32.lib dwmapi.lib bcrypt.lib *> compiler.log
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $dll)) {
            # Stable error codes and bounded primary errors from this generated build.
            $codes = @(Select-String -Path compiler.log -Pattern '\b(?:CS?|LNK)[0-9]{4}\b' -AllMatches |
                ForEach-Object { $_.Matches.Value } | Select-Object -Unique -First 8)
            if ($codes.Count -gt 0) { [Console]::WriteLine('WINDOWS_WGC_BUILD_CODES=' + ($codes -join ',')) }
            Write-WgcBuildDiagnostics 'compiler.log'
            throw 'WGC helper compilation failed'
        }
        return $dll
    } finally {
        Pop-Location
    }
}

if ($BuildPinnedHy) {
    # Existing protected profile uses a fresh scratch under its own run directory.
    if ($SelfcheckOnly -or $KeyOnly -or $WgcKey -or $WgcChild -or
        $env:GITHUB_WORKFLOW_REF -cne 'SMlc666/urgal/.github/workflows/native-runtime-profile.yml@refs/heads/main' -or
        $env:GITHUB_ACTOR -cne 'SMlc666' -or $env:GITHUB_TRIGGERING_ACTOR -cne 'SMlc666' -or
        $env:HY_PASSIVE_FIXED_CROPS -cne 'true' -or !(Test-Path -LiteralPath $BuildPinnedHy -PathType Container)) { exit 2 }
    try { Build-WgcHelper $BuildPinnedHy | Out-Null; exit 0 }
    catch { exit 2 }
}
$wgc = $WgcKey.IsPresent -or $WgcChild.IsPresent
$label = if ($WgcChild.IsPresent) { 'WINDOWS_DESKTOP_WGC_CHILD_CANARY' } elseif ($WgcKey.IsPresent) { 'WINDOWS_DESKTOP_WGC_KEY_CANARY' } elseif ($KeyOnly.IsPresent) { 'WINDOWS_DESKTOP_KEY_CANARY' } else { 'WINDOWS_DESKTOP_CANARY' }
try {
    if (([int]$WgcKey.IsPresent + [int]$WgcChild.IsPresent + [int]$KeyOnly.IsPresent) -gt 1) { throw 'select only one input mode' }
    $source = Join-Path $PSScriptRoot 'desktop_canary.cs'
    if ($wgc -and !$SelfcheckOnly.IsPresent) {
        $scratch = Join-Path ([IO.Path]::GetTempPath()) ('urgal-wgc-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($scratch)
        try {
            $library = Build-WgcHelper $scratch
            if ($WgcChild.IsPresent) {
                # This freshly compiled C# fixture shares only the basename, not the pinned image.
                $child = Join-Path $scratch 'SR.exe'
                $csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
                $compileLog = Join-Path $scratch 'fixture-compiler.log'
                & $csc /nologo /platform:x64 /target:exe /langversion:5 /warnaserror "/out:$child" /r:System.Drawing.dll /r:System.Windows.Forms.dll $source *> $compileLog
                if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $child)) {
                    Write-WgcBuildDiagnostics $compileLog
                    throw 'fixture compilation failed'
                }
            }
        } catch {
            [Console]::WriteLine("$label=compiler_unavailable controls_rejected=not_verified scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
            exit 2
        }
    }
    if ($WgcChild.IsPresent -and !$SelfcheckOnly.IsPresent) {
        $result = & $child --coordinate
        if ($LASTEXITCODE -ne 0 -or $result -isnot [string]) { throw 'fixture coordinator unavailable' }
    } else {
        Add-Type -Path $source -ReferencedAssemblies @('System.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll')
        $result = if ($wgc) { [UrgalDesktopCanary]::RunWgc($SelfcheckOnly.IsPresent, $library) } else {
            [UrgalDesktopCanary]::Run($SelfcheckOnly.IsPresent, $KeyOnly.IsPresent)
        }
    }
    switch ($result.ToString()) {
        'SelfcheckPassed' { $status = 'selfcheck_passed'; $code = 0 }
        'Verified' {
            $status = if ($wgc) { 'source_frame_and_input_verified' } else { 'screen_and_input_verified' }
            $controls = if ($WgcChild.IsPresent) { 'wrong_child_title,shifted_client_crop,stale_source_stamp,shifted_fixed_score_staff_crops,foreign_stock_image,generated_stock_scalar' } elseif ($wgc) { 'missing_input,stale_source_stamp,wrong_client_extent' } else { 'missing_input,stale_capture' }
            $code = 0
        }
        'NotInteractive' { $status = 'not_interactive' }
        'WindowUnverified' { $status = 'window_unverified' }
        'BaselineUnverified' { $status = 'baseline_unverified' }
        'InputGuardRejected' { $status = 'input_guard_rejected' }
        'InputInjectionFailed' { $status = 'input_injection_failed' }
        'InputUnreceived' { $status = 'input_unreceived' }
        'AfterUnverified' { $status = 'after_unverified' }
        'ControlProofFailed' { $status = 'control_proof_failed' }
        'CaptureUnavailable' { $status = 'capture_unavailable' }
        'CaptureClockUnverified' { $status = 'capture_clock_unverified' }
        'ChildCaptureOwnershipLost' { $status = 'after_ownership_lost' }
        'ChildCaptureReadRefused' { $status = 'after_native_read_refused' }
        'ChildCaptureNoFrame' { $status = 'after_no_frame' }
        'ChildCapturePaintUnverified' { $status = 'after_paint_unverified' }
        'ChildCaptureSourceStale' { $status = 'after_source_stale' }
        'ChildCaptureReadOrderUnverified' { $status = 'after_read_order_unverified' }
        'ChildCaptureFixedCropsUnverified' { $status = 'after_fixed_crops_unverified' }
        default { $status = 'internal_error' }
    }
} catch {
    # No raw errors, window identifiers, process information, or media.
    $status = 'internal_error'
} finally {
    if ($scratch) { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
}
[Console]::WriteLine("$label=$status controls_rejected=$controls scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
exit $code
