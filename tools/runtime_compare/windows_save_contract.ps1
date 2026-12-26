[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Scratch, [switch]$CheckSiglus,
    [switch]$PrepareStrictSiglus, [switch]$PrepareNormalSiglus)

$ErrorActionPreference = 'Stop'
if (($CheckSiglus -and ($PrepareStrictSiglus -or $PrepareNormalSiglus)) -or
    ($PrepareStrictSiglus -and $PrepareNormalSiglus)) { throw 'Choose one Windows Siglus mode.' }
$prepareSiglus = $PrepareStrictSiglus -or $PrepareNormalSiglus
$prepared = $false
$workspace = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$Scratch = [System.IO.Path]::GetFullPath($Scratch)
if ($Scratch -eq $workspace -or $Scratch.StartsWith("$workspace\", [StringComparison]::OrdinalIgnoreCase) -or
    (Test-Path -LiteralPath $Scratch)) {
    throw 'Windows save CI needs a fresh scratch directory outside the checkout.'
}
New-Item -ItemType Directory -Path $Scratch | Out-Null
$env:YOSUGA_GAME_DIR = ''
$env:URGAL_SR_DIR = ''
$env:KOGADO_SR_DIR = ''
$env:APPDATA = Join-Path $Scratch 'data'
$env:LOCALAPPDATA = Join-Path $Scratch 'cache'
New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA | Out-Null

function Require-Success([string]$Action) {
    if ($LASTEXITCODE -ne 0) { throw "$Action exited with code $LASTEXITCODE" }
}

Push-Location -LiteralPath $workspace
try {
    $godotZip = Join-Path $Scratch 'godot.zip'
    $godotRoot = Join-Path $Scratch 'godot'
    # Same Godot 4.7 release member and independently verified pin as the
    # Windows Entis lane. No private resources or secrets are used.
    & curl.exe --silent --fail --location --max-redirs 4 --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 150 --max-filesize 83764371 --output "$godotZip" 'https://github.com/godotengine/godot-builds/releases/download/4.7-stable/Godot_v4.7-stable_win64.exe.zip'
    Require-Success 'Download Godot'
    if ((Get-Item -LiteralPath $godotZip).Length -ne 83764371 -or
        (Get-FileHash -Algorithm SHA256 -LiteralPath $godotZip).Hash -cne '02A5312236F4E0209C78BCB2F52135B1963E6B8888C873C9CEE81459E60BCD71') {
        throw 'Unexpected official Godot archive'
    }
    Expand-Archive -LiteralPath $godotZip -DestinationPath $godotRoot
    $godot = Join-Path $godotRoot 'Godot_v4.7-stable_win64_console.exe'
    $version = & $godot --version
    Require-Success 'Read Godot version'
    if ($version -notmatch '^4\.7\.stable\.official') { throw "Unexpected Godot runtime: $version" }
    Write-Output $version

    & py -3 -B tools/prepare_entis_player.py
    Require-Success 'Prepare hosted Entis GDScript classes'
    $import = & $godot --headless --audio-driver Dummy --path $workspace --editor --import --quit 2>&1
    Require-Success 'Cold Godot import'
    $import | Write-Output
    if ($import -match 'SCRIPT ERROR:|Parse Error:|Failed to load script' -or
        -not (Test-Path -LiteralPath '.godot/global_script_class_cache.cfg')) {
        throw 'Godot parse or class cache failed'
    }

    $build = Join-Path $Scratch 'native'
    & cmake -S native -B $build -A x64 -DURGAL_CODEC_USE_HIGHWAY=OFF -DBUILD_TESTING=ON
    Require-Success 'Configure Windows native bridge'
    $targets = @('urgal_native')
    if (-not $prepareSiglus) { $targets += 'test_entis_codec' }
    & cmake --build $build --config Release --target @targets --parallel 4
    Require-Success 'Build Windows native bridge'

    $env:TEMP = $Scratch
    $env:TMP = $Scratch
    $bin = Join-Path $workspace 'native/bin/windows'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $build 'Release/urgal_native.dll') -Destination $bin

    function Build-SiglusCore([switch]$Strict) {
        $production = Join-Path $Scratch 'siglus-production-target'
        $flags = @()
        if ($Strict) { $flags = @('--features', 'configured-only-resources') }
        & cargo build --locked --release --no-default-features --lib --manifest-path native/cores/siglus/Cargo.toml --target-dir $production @flags
        Require-Success 'Build production Windows Siglus core'
        $core = Join-Path $production 'release/urgal_siglus_core.dll'
        Copy-Item -LiteralPath $core -Destination $bin
        & py -3.12 -B -c 'import ctypes, sys; assert hasattr(ctypes.CDLL(sys.argv[1]), "urgal_core_get_api")' (Join-Path $bin 'urgal_siglus_core.dll')
        Require-Success 'Check production core export'
    }

    if ($prepareSiglus) {
        # Reuse the same product build helper before private inputs exist.
        # The ordinary mode is exactly the default production build; configured-
        # only remains a separate explicit mode. Neither branch runs game data.
        Build-SiglusCore -Strict:$PrepareStrictSiglus
        $prepared = $true
        if ($PrepareStrictSiglus) {
            Write-Output 'WINDOWS_SIGLUS_CONFIGURED_CORE=PASS EXPORT=VERIFIED ORIGINAL_DATA=NOT_RUN'
        } else {
            Write-Output 'WINDOWS_SIGLUS_PRODUCT_CORE=PASS EXPORT=VERIFIED ORIGINAL_DATA=NOT_RUN'
        }
        return
    }

    $entisTest = Join-Path $build 'Release/test_entis_codec.exe'
    $readerReceipt = & $entisTest 2>&1
    Require-Success 'Read and seek on a split-width Windows fixture'
    $readerReceipt | Write-Output
    if (-not ($readerReceipt | Where-Object {
        $_.ToString() -ceq '[PASS] Local Reader sparse-file seek and bounded reads beyond 2 GiB'
    })) {
        throw 'The Windows volume did not produce the required sparse Reader receipt.'
    }
    function Run-Suite([string]$Script, [string]$PassPrefix, [string[]]$Tail=@()) {
        # Always print the child receipt, even when its exit code is nonzero.
        $PSNativeCommandUseErrorActionPreference = $false
        $receipt = & $godot --headless --audio-driver Dummy --path $workspace --script $Script @Tail 2>&1
        $code = $LASTEXITCODE
        $receipt | ForEach-Object { Write-Output ([string]$_) }
        if ($code -ne 0) { throw "Run $Script exited with code $code" }
        if ($receipt -match 'SCRIPT ERROR:|Parse Error:|Failed to load script|Error loading GDExtension' -or
            -not ($receipt | Where-Object { $_.ToString().StartsWith($PassPrefix, [StringComparison]::Ordinal) })) {
            throw "Windows Godot suite failed to emit $PassPrefix"
        }
    }

    Run-Suite 'res://tests/test_urgal_native_local_files.gd' 'PASS urgal_native_local_files:'
    $saveRoot = Join-Path $Scratch 'save'
    $dir = Join-Path $saveRoot 'locked'
    New-Item -ItemType Directory -Path $dir | Out-Null
    $target = Join-Path $dir 'record.sav'
    [byte[]]$before = 3, 17, 117, 243, 8, 21
    [System.IO.File]::WriteAllBytes($target, $before)
    $oldHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash
    # Preserve metadata and read/write sharing, but withhold Delete
    # sharing: the actual destination cannot be replaced during this lease.
    $held = [System.IO.File]::Open($target, [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        Run-Suite 'res://tests/kogado_hy/test_hy_srsys_flags.gd' '[PASS] locked profile replacement refused; original unchanged' @('--', 'protected-save', $saveRoot)
    } finally {
        $held.Dispose()
        if ((Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash -cne $oldHash) {
            throw 'Windows protected destination did not keep its original bytes'
        }
    }
    Run-Suite 'res://tests/kogado_hy/test_hy_srsys_flags.gd' '[PASS] same profile replaced after releasing the file lease' @('--', 'unprotected-save', $saveRoot)
    Run-Suite 'res://tests/kogado_hy/test_hy_srsys_flags.gd' '[PASS] SRSys: 64 independent bit roundtrips, native/wide intervals, failed replace'
    Run-Suite 'res://tests/test_hy_portable_save.gd' 'PASS hy_portable_save: cold resume and uniform native slot truncation rejection'
    Write-Output 'WINDOWS_HY_SAVES=PASS LOCKED_DESTINATION=PRESERVED REAL_REPLACEMENT=PASSED ORIGINAL_DATA=NOT_RUN'

    if ($CheckSiglus) {
        # Reuse the already imported project and compiled native host. The
        # generated fixture builder is separate from the production Rust DLL.
        $fixtures = Join-Path $Scratch 'siglus-fixtures-target'
        Build-SiglusCore
        & cargo build --locked --release --features test-fixtures --bin siglus_fixture_gen --manifest-path native/cores/siglus/Cargo.toml --target-dir $fixtures
        Require-Success 'Build separate generated Siglus fixture tool'
        & cargo test --locked --release --features test-fixtures --test native_clock_isolation --manifest-path native/cores/siglus/Cargo.toml --target-dir $fixtures
        Require-Success 'Verify independent native Siglus instance clocks'
        $game = Join-Path $Scratch 'siglus-generated-game'
        & (Join-Path $fixtures 'release/siglus_fixture_gen.exe') --engine siglus_explore_silent --out $game
        Require-Success 'Create silent authored rectangle/wait fixture'
        # Use the actual GUI executable, not the console wrapper which has
        # a different PID. Only the generated fixture is passed to it.
        $env:URGAL_WINDOWS_SIGLUS_GODOT = Join-Path $godotRoot 'Godot_v4.7-stable_win64.exe'
        $env:URGAL_WINDOWS_SIGLUS_FIXTURE = $game
        $env:URGAL_WINDOWS_SIGLUS_WORKSPACE = $workspace
        $env:URGAL_WINDOWS_SIGLUS_PRODUCT = 'true'
        $PSNativeCommandUseErrorActionPreference = $false
        $receipt = & py -3.12 -B -m unittest discover -s tools/runtime_compare -p test_windows_client_pixels.py 2>&1
        $code = $LASTEXITCODE
        $receipt | ForEach-Object { Write-Output ([string]$_) }
        if ($code -ne 0) { throw "Ordinary graphical Windows Siglus launch exited with code $code" }
        if (-not ($receipt | Where-Object { $_.ToString() -cmatch '^WINDOWS_SIGLUS_NORMAL=PASS CORE_EXPORT=VERIFIED LAUNCHER=RUNNING VIEWPORT_RECT=VISIBLE OPTICAL_RECT=(VISIBLE|NOT_OBSERVED) ORIGINAL_DATA=NOT_RUN$' })) {
            throw 'Ordinary graphical Windows Siglus launch did not emit its required receipt.'
        }
        if (-not ($receipt | Where-Object { $_.ToString() -ceq 'WINDOWS_SIGLUS_PRODUCT_PORT=PASS NORMAL=RUNNING FIXTURE_UNCHANGED=PASS ORIGINAL_DATA=NOT_RUN' })) {
            throw 'Ordinary production Windows port worker did not prove generated startup.'
        }
        Remove-Item Env:URGAL_WINDOWS_SIGLUS_PRODUCT
        # Independently keep the configured-only resource contract on the
        # same ordinary worker with authored silent fixtures.
        Build-SiglusCore -Strict
        $env:URGAL_WINDOWS_SIGLUS_STRICT = 'true'
        Push-Location -LiteralPath (Join-Path $workspace 'tools/runtime_compare')
        try {
            $receipt = & py -3.12 -B -m unittest test_windows_client_pixels.NormalWindowsSiglus.test_strict_port_on_generated_data 2>&1
            $code = $LASTEXITCODE
            $receipt | ForEach-Object { Write-Output ([string]$_) }
            if ($code -ne 0 -or -not ($receipt | Where-Object { $_.ToString() -ceq 'WINDOWS_SIGLUS_CONFIGURED_PORT=PASS NORMAL=RUNNING MALFORMED=REFUSED ORIGINAL_DATA=NOT_RUN' })) {
                throw 'Configured-only Windows port did not prove ordinary startup and refusal.'
            }
        } finally { Pop-Location }
    }
} finally {
    Pop-Location
    if (-not $prepared) { Remove-Item -LiteralPath $Scratch -Force -Recurse }
}
