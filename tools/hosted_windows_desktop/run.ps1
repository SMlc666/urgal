param([switch] $SelfcheckOnly, [switch] $WgcTitleGenerated, [string] $BuildProtectedTitleWgc,
      [switch] $DequeueGenerated)

$ErrorActionPreference = 'Stop'

if ($DequeueGenerated) {
    if ($WgcTitleGenerated -or $BuildProtectedTitleWgc -or
        $env:HY_OBSERVE_TITLE_WGC -ceq 'true' -or
        $env:GITHUB_WORKFLOW_REF -match '/\.github/workflows/native-runtime-profile\.yml@') { exit 2 }
    $code = 2
    $status = 'unverified'
    $control = 'not_verified'
    try {
        Add-Type -LiteralPath @("$PSScriptRoot\desktop_canary.cs", "$PSScriptRoot\mouse_dequeue_canary.cs") -ReferencedAssemblies @(
            'System.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll'
        )
        $result = [UrgalDesktopCanary]::RunDequeue($SelfcheckOnly.IsPresent)
        switch ($result.ToString()) {
            'SelfcheckPassed' { $status = 'policy_only'; $control = 'policy_only'; $code = 0 }
            'Verified' { $status = 'dequeue_and_dispatch_verified'; $control = 'same_thread_sent_rejected'; $code = 0 }
            'NotInteractive' { $status = 'not_interactive' }
            'WindowUnverified' { $status = 'window_unverified' }
            'InputGuardRejected' { $status = 'input_guard_rejected' }
            'InputInjectionFailed' { $status = 'input_submission_failed' }
            'InputUnreceived' { $status = 'input_unreceived' }
            'ControlProofFailed' { $status = 'control_proof_failed' }
        }
    } catch {
        # This label contains no exception, HWND, event metadata or window contents.
        $status = 'unverified'
    }
    [Console]::WriteLine("WINDOWS_MOUSE_DEQUEUE=$status control=$control scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
    exit $code
}

function Build-TitleWgc($directory, $defines) {
    $finder = Join-Path "${env:ProgramFiles(x86)}" 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs = & $finder -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw 'toolchain unavailable' }
    & (Join-Path $vs 'Common7\Tools\Launch-VsDevShell.ps1') -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
    $sdk = Join-Path (Join-Path (Join-Path $env:WindowsSdkDir 'Include') $env:WindowsSDKVersion) 'cppwinrt'
    Push-Location $directory
    try {
        & cl.exe /nologo /LD /std:c++20 /EHsc /W4 /permissive- /O2 /D_WIN32_WINNT=0x0A00 "/I$sdk" "/I$directory" @defines (Join-Path $PSScriptRoot 'owned_wgc_frames.cpp') /link /OUT:urgal_title_wgc.dll d3d11.lib windowsapp.lib oleaut32.lib user32.lib dwmapi.lib bcrypt.lib *> compiler.log
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath 'urgal_title_wgc.dll')) {
            $codes = @(Select-String -Path compiler.log -Pattern '\b(?:CS?|LNK)\d{4}\b' -AllMatches |
                ForEach-Object { $_.Matches.Value } | Select-Object -Unique -First 8)
            if ($codes.Count) { [Console]::WriteLine('TITLE_WGC_BUILD_CODES=' + ($codes -join ',')) }
            throw 'native compile failed'
        }
    } finally { Pop-Location }
}

if ($WgcTitleGenerated -or $BuildProtectedTitleWgc) {
    if ($SelfcheckOnly -or ($WgcTitleGenerated -and $BuildProtectedTitleWgc)) { exit 2 }
    if ($BuildProtectedTitleWgc) {
        if ($env:GITHUB_WORKFLOW_REF -cne 'SMlc666/urgal/.github/workflows/native-runtime-profile.yml@refs/heads/main' -or
            $env:GITHUB_ACTOR -cne 'SMlc666' -or $env:GITHUB_TRIGGERING_ACTOR -cne 'SMlc666' -or
            $env:HY_OBSERVE_TITLE_WGC -cne 'true') { exit 2 }
        try { Build-TitleWgc $BuildProtectedTitleWgc @(); exit 0 } catch { exit 2 }
    }
    $scratch = Join-Path ([IO.Path]::GetTempPath()) ('urgal-wgc-title-' + [Guid]::NewGuid().ToString('N'))
    $code = 2
    try {
        New-Item -ItemType Directory -Path $scratch | Out-Null
        $exe = Join-Path $scratch 'SR.exe' # freshly built generated fixture, not the stock image
        $csc = Join-Path ([Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
        & $csc /nologo /platform:x64 /target:exe /langversion:5 /warnaserror "/out:$exe" /r:System.Drawing.dll /r:System.Windows.Forms.dll (Join-Path $PSScriptRoot 'desktop_canary.cs') *> $null
        if ($LASTEXITCODE -ne 0) { throw 'generated fixture compile failed' }
        $digest = (Get-FileHash -Algorithm SHA256 -LiteralPath $exe).Hash
        $terms = @([regex]::Matches($digest,'..') | ForEach-Object { '0x' + $_.Value })
        ('constexpr unsigned char pin[] = {' + ($terms -join ',') + '};') | Set-Content -Encoding ASCII -LiteralPath (Join-Path $scratch 'generated_title_pin.h')
        Build-TitleWgc $scratch @('/DURGAL_WGC_GENERATED')
        $env:URGAL_GENERATED_TITLE_EXE = $exe
        $env:URGAL_GENERATED_TITLE_DLL = Join-Path $scratch 'urgal_title_wgc.dll'
        Push-Location (Join-Path $PSScriptRoot '../runtime_compare')
        try {
            & py -3.12 -B -m unittest test_capture_hy_rhythm_natural.GeneratedTitleWgc
            $code = $LASTEXITCODE
        } finally { Pop-Location }
    } catch { [Console]::WriteLine('WINDOWS_TITLE_WGC=generated_preflight_unverified') }
    finally { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue }
    exit $code
}
$code = 2
$controls = 'not_verified'
try {
    Add-Type -Path "$PSScriptRoot\desktop_canary.cs" -ReferencedAssemblies @(
        'System.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll'
    )
    $result = [UrgalDesktopCanary]::Run($SelfcheckOnly.IsPresent)
    switch ($result.ToString()) {
        'SelfcheckPassed' { $status = 'selfcheck_passed'; $code = 0 }
        'Verified' { $status = 'screen_and_input_verified'; $controls = 'missing_input,stale_capture'; $code = 0 }
        'NotInteractive' { $status = 'not_interactive' }
        'WindowUnverified' { $status = 'window_unverified' }
        'BaselineUnverified' { $status = 'baseline_unverified' }
        'InputGuardRejected' { $status = 'input_guard_rejected' }
        'InputInjectionFailed' { $status = 'input_injection_failed' }
        'InputUnreceived' { $status = 'input_unreceived' }
        'AfterUnverified' { $status = 'after_unverified' }
        'ControlProofFailed' { $status = 'control_proof_failed' }
        default { $status = 'internal_error' }
    }
} catch {
    # No raw errors, window identifiers, process information, or media.
    $status = 'internal_error'
}
[Console]::WriteLine("WINDOWS_DESKTOP_CANARY=$status controls_rejected=$controls scope=synthetic_fixture ORIGINAL_PAIR=NOT_RUN")
exit $code
