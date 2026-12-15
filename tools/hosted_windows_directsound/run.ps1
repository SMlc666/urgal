param([switch]$SelfCheckOnly)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
try {
    if ([IntPtr]::Size -ne 4) { throw 'expected_wow64' }
    Add-Type -Path (Join-Path $PSScriptRoot 'directsound_startup.cs') -ErrorAction Stop
    if (-not [UrgalDirectSoundStartup]::SelfCheck()) { throw 'selfcheck_failed' }
    Write-Output 'WINDOWS_DIRECTSOUND_PREFLIGHT_SELFTEST=PASS scope=asset_free ORIGINAL_PAIR=NOT_RUN'
    if (-not $SelfCheckOnly) {
        $receipt = [UrgalDirectSoundStartup]::Execute()
        Write-Output ('WINDOWS_DIRECTSOUND_PREFLIGHT=RECEIPT scope=asset_free system=wow64_x86 ' + $receipt + ' ORIGINAL_PAIR=NOT_RUN')
    }
    exit 0
}
catch {
    # no exception path can publish a local path, arbitrary HRESULT string or host detail
    Write-Output 'WINDOWS_DIRECTSOUND_PREFLIGHT=HARNESS_UNVERIFIED scope=asset_free ORIGINAL_PAIR=NOT_RUN'
    exit 2
}
