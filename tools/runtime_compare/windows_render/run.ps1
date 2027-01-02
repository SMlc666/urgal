# A one-time unmodified vendor package evaluation on an ephemeral CI VM.
# Does not change kernel signing, trust stores, or service startup types.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
function Require-Native([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "windows-render:$Step exit=$LASTEXITCODE" }
}
if ($env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'disposable Actions runner required' }
$work = Join-Path $env:RUNNER_TEMP ('urgal-render-' + [Guid]::NewGuid())
$null = New-Item -ItemType Directory $work
try {
    $zip = Join-Path $work 'vendor.zip'
    $pkg = Join-Path $work 'vendor'
    $build = Join-Path $work 'build'
    $url = 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip'
    Write-Output 'WINDOWS_RENDER_PHASE=verify_vendor'
    & curl.exe --silent --show-error --fail --location --max-redirs 2 --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 90 --max-filesize 2500000 --output "$zip" "$url"
    Require-Native 'download'
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -cne 'BC44E8974191A5A2427D6C979E2DAB08DBB09925F3F435DFA2F0BA3E45B6EB90') {
        throw 'windows-render: vendor archive mismatch'
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $pkg
    $cat = Join-Path $pkg 'vbaudio_cable64_win10.cat'
    $driver = Join-Path $pkg 'vbaudio_cable64_win10.sys'
    $inf = Join-Path $pkg 'vbMmeCable64_win10.inf'
    $signed = Get-AuthenticodeSignature -FilePath $cat
    if ($signed.Status -ne 'Valid' -or $null -eq $signed.SignerCertificate -or
        $signed.SignerCertificate.Subject -notmatch '(?:^|,\s*)CN=Microsoft Windows Hardware Compatibility Publisher(?:,|$)') {
        throw 'windows-render: vendor catalog not trusted by stock Windows'
    }
    $sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $signTool = Get-ChildItem -LiteralPath $sdkBin -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
        Sort-Object { [version]$_.Name } -Descending |
        ForEach-Object { Join-Path $_.FullName 'x64\signtool.exe' } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
        Select-Object -First 1
    if (-not $signTool) { throw 'windows-render: SDK SignTool unavailable' }
    & $signTool verify /kp /c "$cat" "$driver"
    Require-Native 'kernel_catalog_membership'
    Write-Output 'WINDOWS_RENDER_PHASE=build_registrar'
    cmake -S "$PSScriptRoot" -B "$build" -A x64
    Require-Native 'configure'
    cmake --build "$build" --config Release --target register_cable
    Require-Native 'build'
    Add-Type -Path (Join-Path $PSScriptRoot 'verify_default_render.cs')
    if ([UrgalRenderEndpoint]::BothDefaultRolesAreCable()) {
        throw 'windows-render: cable already present; no clean install witness'
    }
    foreach ($service in @('AudioEndpointBuilder', 'Audiosrv')) {
        if ((Get-Service -Name $service).Status -ne 'Running') {
            Start-Service -Name $service
        }
    }
    Write-Output 'WINDOWS_RENDER_PHASE=register_device'
    & (Join-Path $build 'Release/register_cable.exe') "$inf"
    Require-Native 'register'
    # Endpoint Builder may still enumerate a transient incomplete or duplicate
    # vendor pair. Neither is accepted; only the original exact pair may select.
    $settlingStates = @('cable_inactive', 'no_render_endpoints', 'no_cable_match', 'unexpected_vendor_endpoint_pair')
    $selection = 'pending'
    $counts = ''
    foreach ($phase in @('initial', 'services_refreshed')) {
        $previous = ''
        foreach ($n in 1..24) {
            $selection = [UrgalRenderEndpoint]::SelectOneActiveCable([ref]$counts)
            # C# supplies only a bounded status and aggregate endpoint counts,
            # not device identifiers. Record changed observations once per phase.
            $observation = "$selection $counts"
            if ($observation -cne $previous) {
                Write-Output "WINDOWS_RENDER_OBSERVATION=$selection phase=$phase sample=$n $counts"
                $previous = $observation
            }
            if ($selection -notin $settlingStates) { break }
            Start-Sleep -Milliseconds 500
        }
        Write-Output "WINDOWS_RENDER_SELECTION=$selection phase=$phase $counts"
        if ($phase -ne 'initial' -or $selection -notin $settlingStates) { break }

        # Refresh enumeration once only, and only after the exact signed media
        # devnode is present and reports no PnP problem.
        $devices = @(Get-PnpDevice -PresentOnly -Class MEDIA -ErrorAction SilentlyContinue |
            Where-Object {
                $ids = Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_HardwareIds' -ErrorAction SilentlyContinue
                $null -ne $ids -and @($ids.Data) -contains 'VBAudioVACWDM'
            })
        if ($devices.Count -ne 1) { break }
        $problem = Get-PnpDeviceProperty -InstanceId $devices[0].InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction SilentlyContinue
        if ($null -eq $problem -or ($problem.Data -isnot [uint32] -and $problem.Data -isnot [int32])) { break }
        Write-Output ('WINDOWS_RENDER_PNP_PROBLEM={0}' -f $problem.Data)
        if ($problem.Data -ne 0) { break }
        Stop-Service -Name Audiosrv
        Restart-Service -Name AudioEndpointBuilder
        Start-Service -Name Audiosrv
    }
    if ($selection -notin @('selected', 'already_default')) {
        throw 'windows-render: no verified active default cable'
    }
    $ready = 0
    foreach ($n in 1..12) {
        if ([UrgalRenderEndpoint]::BothDefaultRolesAreCable()) { $ready++ } else { $ready = 0 }
        if ($ready -ge 2) { break }
        Start-Sleep -Milliseconds 500
    }
    if ($ready -lt 2) { throw 'windows-render: default roles did not settle' }
    Write-Output 'WINDOWS_RENDER_ENDPOINT=PASS roles=console,multimedia device=vendor_cable'
    $wow = Join-Path $env:SystemRoot 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
    $probe = Join-Path $PSScriptRoot '../../hosted_windows_directsound/run.ps1'
    $out = & $wow -NoLogo -NoProfile -NonInteractive -File $probe
    Require-Native 'directsound_probe'
    $out | Write-Output
    $receipt = ($out -join ' ')
    if ($receipt -notmatch '\bfirst_checked_failure=all_probed_gates_passed\b') {
        throw 'windows-render: DirectSound gates did not complete'
    }
    foreach ($gate in @('directsound_create', 'cooperative_priority', 'primary_3d_buffer',
                        'primary_get_format', 'primary_get_caps', 'listener_query',
                        'default_render_console', 'default_render_multimedia')) {
        if ($receipt -notmatch ("\b" + $gate + "=0x00000000\b")) {
            throw "windows-render: DirectSound gate failed: $gate"
        }
    }
    Write-Output 'WINDOWS_RENDER_DIRECTSOUND=PASS scope=asset_free'
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
