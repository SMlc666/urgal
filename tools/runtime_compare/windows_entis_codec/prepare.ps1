param([Parameter(Mandatory)][string]$Root)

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

New-Item -ItemType Directory -Path $Root | Out-Null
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
