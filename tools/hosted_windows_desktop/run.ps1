param([switch] $SelfcheckOnly)

$ErrorActionPreference = 'Stop'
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
