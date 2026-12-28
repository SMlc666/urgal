param([Parameter(Mandatory)][string]$Root, [switch]$PrepareHostedRuntime, [switch]$CheckSharedSave, [switch]$NativeBridgeOnly)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
function Get-PinnedSource($Url, $Revision, $Directory) {
  git init --quiet "$Directory"
  # The codec's source overlays require the upstream LF bytes.
  git -C "$Directory" config core.autocrlf false
  git -C "$Directory" fetch --quiet --depth=1 "$Url" "$Revision"
  if ((git -C "$Directory" rev-parse FETCH_HEAD) -cne $Revision) {
    throw 'Unexpected source revision'
  }
  git -C "$Directory" checkout --quiet --detach FETCH_HEAD
}

function Install-HostedNativeBridge {
  $nativeBuild = Join-Path $Root 'urgal-native'
  $nativeBin = Join-Path (Resolve-Path '.').Path 'native/bin/windows'
  $nativeTarget = Join-Path $nativeBin 'urgal_native.dll'
  if (Test-Path -LiteralPath $nativeTarget) { throw 'Urgal native save bridge target must be absent before preparation' }
  cmake -S native -B "$nativeBuild" -A x64 -DURGAL_CODEC_USE_HIGHWAY=OFF -DBUILD_TESTING=OFF
  cmake --build "$nativeBuild" --config Release --target urgal_native --parallel 4
  New-Item -ItemType Directory -Path $nativeBin -Force | Out-Null
  $builtNative = Join-Path $nativeBuild 'Release/urgal_native.dll'
  Copy-Item -LiteralPath $builtNative -Destination $nativeTarget
  if ((Get-FileHash -Algorithm SHA256 -LiteralPath $nativeTarget).Hash -cne
      (Get-FileHash -Algorithm SHA256 -LiteralPath $builtNative).Hash) {
    throw 'Installed Urgal native bridge differs from the product build'
  }
}
if ($NativeBridgeOnly -and (!$PrepareHostedRuntime -or $CheckSharedSave)) {
  throw 'Bridge-only preparation is only for the existing lightweight hosted title route'
}
New-Item -ItemType Directory -Path $Root | Out-Null
if ($NativeBridgeOnly) {
  Install-HostedNativeBridge
  return
}
$arc = Join-Path $root 'arc_unpacker'
$cpp = Join-Path $root 'godot-cpp'
$build = Join-Path $root 'build'
Get-PinnedSource 'https://github.com/vn-tools/arc_unpacker.git' '456834ecf2e5686813802c37efd829310485c57d' $arc
Get-PinnedSource 'https://github.com/godotengine/godot-cpp.git' '507ed9d840c01a3c5b2a39af8bb4000bfac30bf5' $cpp
$codec = (Resolve-Path 'apps/entis/godot_port/tools/codec').Path
cmake -S "$codec" -B "$build" -A x64 "-DAU_SOURCE_DIR=$arc" "-DGODOTCPP_SOURCE_DIR=$cpp" `
  "-DGODOTCPP_BUILD_PROFILE=$codec/godot-bindings.json" -DGODOTCPP_USE_STATIC_CPP=OFF `
  -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL -DYZK_CODEC_USE_HIGHWAY=OFF
cmake --build "$build" --config Release --target yzk_codec --parallel 4

$zip = Join-Path $root 'godot.zip'
$godotRoot = Join-Path $root 'godot'
curl.exe --silent --fail --location --max-redirs 4 --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 150 --max-filesize 83764371 --output "$zip" 'https://github.com/godotengine/godot-builds/releases/download/4.7-stable/Godot_v4.7-stable_win64.exe.zip'
if ((Get-Item -LiteralPath "$zip").Length -ne 83764371 -or
    (Get-FileHash -Algorithm SHA256 -LiteralPath "$zip").Hash -cne '02A5312236F4E0209C78BCB2F52135B1963E6B8888C873C9CEE81459E60BCD71') {
  throw 'Unexpected Godot archive'
}
Expand-Archive -LiteralPath "$zip" -DestinationPath "$godotRoot"
$godot = Join-Path $godotRoot 'Godot_v4.7-stable_win64_console.exe'

# Only tracked source and generated fixtures; no game, secrets, or artifacts.
$source = Join-Path $root 'source.zip'
$archiveInputs = & py -3 -B tools/prepare_entis.py --archive-inputs
git archive --format=zip "--output=$source" HEAD -- @archiveInputs
# Use the same Windows archive API as the pinned Godot ZIP. Git's GNU tar
# can parse an absolute drive letter as a remote archive host.
Expand-Archive -LiteralPath "$source" -DestinationPath "$root"
$prepare = Join-Path $root 'tools/prepare_entis.py'
& py -3 -B "$prepare"
& py -3 -B "$prepare" --check
$project = Join-Path $root 'apps/entis/godot_port'
$bin = Join-Path $project 'tools/bin/windows'
New-Item -ItemType Directory -Path "$bin" -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $build 'Release/yzk_codec.dll') -Destination "$bin"
Add-Content -LiteralPath (Join-Path $project 'tools/yzk_codec.gdextension') -Value @(
  'windows.debug.x86_64 = "res://tools/bin/windows/yzk_codec.dll"'
  'windows.release.x86_64 = "res://tools/bin/windows/yzk_codec.dll"'
)
$editorResult = & "$godot" --headless --path "$project" --editor --import 2>&1
$editorResult | Write-Output
$scriptError = 'SCRIPT ERROR|Parse Error|Failed to load script'
if ($editorResult -match $scriptError) {
  throw 'Standalone Entis editor import failed'
}
$result = & "$godot" --headless --path "$project" --script res://tests/native_codec_smoke.gd 2>&1
$result | Write-Output
if ($result -match $scriptError -or $result -cnotcontains 'PASS generated ERI, MIO, MEI frame and filter contracts, async open/playback and packed PCM') {
  throw 'The generated native decoder contract did not finish'
}

# The ordinary hosted Windows Entis player uses the same real native
# replacement as Hy. Build and install that product dependency before any
# private game staging; never overwrite an unrelated local DLL.
$workspace = (Resolve-Path '.').Path
if ($PrepareHostedRuntime -or $CheckSharedSave) {
  Install-HostedNativeBridge
}
# Only the existing asset-free Platform Probes job runs the generated
# file-lease fixtures; actual private hosted preparation just installs DLLs.
if ($CheckSharedSave) {
  $missing = & "$godot" --headless --audio-driver Dummy --path "$project" --script res://tests/save_result_contract_smoke.gd -- --windows-missing-save-helper 2>&1
  $missing | Write-Output
  if ($missing -match $scriptError -or $missing -cnotcontains 'PASS standalone Windows missing save bridge refuses without changing old primary or backup') {
    throw 'Standalone developer-only Windows save refusal failed'
  }
  & py -3 -B tools/prepare_entis_player.py --windows-codec (Join-Path $build 'Release/yzk_codec.dll')
  & py -3 -B tools/prepare_entis_player.py --windows-codec (Join-Path $build 'Release/yzk_codec.dll') --check
  $env:YOSUGA_GAME_DIR = ''
  $env:APPDATA = Join-Path $Root 'shared-save-data'
  $env:LOCALAPPDATA = Join-Path $Root 'shared-save-cache'
  New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA -Force | Out-Null
  $import = & "$godot" --headless --audio-driver Dummy --path "$workspace" --editor --import --quit 2>&1
  $import | Write-Output
  if ($import -match $scriptError) { throw 'Hosted Entis save project import failed' }

  function Invoke-SharedSave([string]$Mode, [string]$Directory) {
    $previousPolicy = $PSNativeCommandUseErrorActionPreference
    $PSNativeCommandUseErrorActionPreference = $false
    try {
      $receipt = & "$godot" --headless --audio-driver Dummy --path "$workspace" --script res://tests/test_entis_shared_save_commit.gd -- $Mode "$Directory" 2>&1
      $code = $LASTEXITCODE
      $receipt | ForEach-Object { Write-Output ([string]$_) }
      if ($code -ne 0 -or $receipt -match 'SCRIPT ERROR|Parse Error|Failed to load script|Error loading GDExtension' -or
          -not ($receipt | Where-Object { $_.ToString() -ceq "PASS entis_shared_save_commit: $Mode" })) {
        throw "Ordinary Entis shared save test failed: $Mode"
      }
    } finally { $PSNativeCommandUseErrorActionPreference = $previousPolicy }
  }
  foreach ($mode in @('legacy_locked_source', 'shared_locked_source')) {
    $fixture = Join-Path $Root $mode
    New-Item -ItemType Directory -Path $fixture | Out-Null
    $sourceFile = Join-Path $fixture 'prepared.tmp'
    [System.IO.File]::WriteAllBytes($sourceFile, [byte[]](4, 8, 15, 16, 23, 42))
    [System.IO.File]::WriteAllBytes((Join-Path $fixture 'current.sav'), [byte[]](5, 7, 11, 19))
    # Lock the source, not the destination, to distinguish remove-then-move
    # from a real one-operation replacement. Both files are disposable.
    $lease = [System.IO.File]::Open($sourceFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try { Invoke-SharedSave $mode $fixture } finally { $lease.Dispose() }
    if ($mode -ceq 'shared_locked_source') { Invoke-SharedSave 'shared_released_source' $fixture }
  }

  $saveFixture = Join-Path $Root 'shared-save-fixture'
  Invoke-SharedSave 'seed' $saveFixture
  $profiles = @(Get-ChildItem -LiteralPath (Join-Path $saveFixture 'saves') -Directory)
  if ($profiles.Count -ne 1) { throw 'Expected one generated hosted installation profile' }
  $profile = $profiles[0].FullName
  foreach ($mode in @('backup_locked', 'primary_locked')) {
    $suffix = if ($mode -ceq 'backup_locked') { '.bak' } else { '' }
    $jsonLease = [System.IO.File]::Open((Join-Path $profile ("fixture.json" + $suffix)), [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
      $nativeLease = [System.IO.File]::Open((Join-Path $profile ("config.dat" + $suffix)), [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
      try { Invoke-SharedSave $mode $saveFixture } finally { $nativeLease.Dispose() }
    } finally { $jsonLease.Dispose() }
    Invoke-SharedSave ($mode.Replace('backup_locked','recover_backup').Replace('primary_locked','recover_primary')) $saveFixture
  }
  Write-Output 'WINDOWS_ENTIS_SHARED_SAVES=PASS HOSTED_JSON=PASS COTOMI_REDO=PASS LOCKED_REPLACEMENT=PRESERVED ORIGINAL_DATA=NOT_RUN'
}
