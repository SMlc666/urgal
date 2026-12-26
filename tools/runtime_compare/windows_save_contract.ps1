[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Scratch, [switch]$CheckSiglus)

$ErrorActionPreference = 'Stop'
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
    & cmake --build $build --config Release --target urgal_native test_entis_codec --parallel 4
    Require-Success 'Build Windows native bridge'

    $env:TEMP = $Scratch
    $env:TMP = $Scratch
    $entisTest = Join-Path $build 'Release/test_entis_codec.exe'
    $readerReceipt = & $entisTest 2>&1
    Require-Success 'Read and seek on a split-width Windows fixture'
    $readerReceipt | Write-Output
    if (-not ($readerReceipt | Where-Object {
        $_.ToString() -ceq '[PASS] Local Reader sparse-file seek and bounded reads beyond 2 GiB'
    })) {
        throw 'The Windows volume did not produce the required sparse Reader receipt.'
    }
    $bin = Join-Path $workspace 'native/bin/windows'
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $build 'Release/urgal_native.dll') -Destination $bin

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
        $production = Join-Path $Scratch 'siglus-production-target'
        $fixtures = Join-Path $Scratch 'siglus-fixtures-target'
        & cargo build --locked --release --no-default-features --lib --manifest-path native/cores/siglus/Cargo.toml --target-dir $production
        Require-Success 'Build production Windows Siglus core'
        $core = Join-Path $production 'release/urgal_siglus_core.dll'
        Copy-Item -LiteralPath $core -Destination $bin
        & cargo build --locked --release --features test-fixtures --bin siglus_fixture_gen --manifest-path native/cores/siglus/Cargo.toml --target-dir $fixtures
        Require-Success 'Build separate generated Siglus fixture tool'
        $game = Join-Path $Scratch 'siglus-generated-game'
        & (Join-Path $fixtures 'release/siglus_fixture_gen.exe') --engine siglus_explore_silent --out $game
        Require-Success 'Create silent authored rectangle/wait fixture'
        # Use the actual GUI executable, not the console wrapper which has
        # a different PID. Only the generated fixture is passed to it.
        $env:URGAL_WINDOWS_SIGLUS_GODOT = Join-Path $godotRoot 'Godot_v4.7-stable_win64.exe'
        $env:URGAL_WINDOWS_SIGLUS_FIXTURE = $game
        $env:URGAL_WINDOWS_SIGLUS_WORKSPACE = $workspace
        $PSNativeCommandUseErrorActionPreference = $false
        $receipt = & py -3.12 -B -m unittest discover -s tools/runtime_compare -p test_windows_client_pixels.py 2>&1
        $code = $LASTEXITCODE
        $receipt | ForEach-Object { Write-Output ([string]$_) }
        if ($code -ne 0) { throw "Ordinary graphical Windows Siglus launch exited with code $code" }
        if (-not ($receipt | Where-Object { $_.ToString() -cmatch '^WINDOWS_SIGLUS_NORMAL=PASS CORE_EXPORT=VERIFIED LAUNCHER=RUNNING VIEWPORT_RECT=VISIBLE OPTICAL_RECT=(VISIBLE|NOT_OBSERVED) ORIGINAL_DATA=NOT_RUN$' })) {
            throw 'Ordinary graphical Windows Siglus launch did not emit its required receipt.'
        }
    }
} finally {
    Pop-Location
    Remove-Item -LiteralPath $Scratch -Force -Recurse
}
