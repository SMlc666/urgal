[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Scratch)
$ErrorActionPreference = 'Stop'
$workspace = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Scratch = [System.IO.Path]::GetFullPath($Scratch)
if ($Scratch -eq $workspace -or $Scratch.StartsWith("$workspace\", [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Godot install root must be outside the checkout.'
}
New-Item -ItemType Directory -Force -Path $Scratch | Out-Null
$godotZip = Join-Path $Scratch 'godot.zip'
$godotRoot = Join-Path $Scratch 'godot'
if (Test-Path -LiteralPath $godotRoot) { throw 'Godot install destination must be fresh.' }
# Identical official Godot 4.7 release member and verified pin as the
# normal Windows native runtime lanes; never game data.
& curl.exe --silent --fail --location --max-redirs 4 --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 150 --max-filesize 83764371 --output "$godotZip" 'https://github.com/godotengine/godot-builds/releases/download/4.7-stable/Godot_v4.7-stable_win64.exe.zip'
if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $godotZip).Length -ne 83764371 -or
    (Get-FileHash -Algorithm SHA256 -LiteralPath $godotZip).Hash -cne '02A5312236F4E0209C78BCB2F52135B1963E6B8888C873C9CEE81459E60BCD71') {
    throw 'Unexpected official Godot archive'
}
Expand-Archive -LiteralPath $godotZip -DestinationPath $godotRoot
$godot = Join-Path $godotRoot 'Godot_v4.7-stable_win64_console.exe'
$version = & $godot --version
if ($LASTEXITCODE -ne 0 -or $version -notmatch '^4\.7\.stable\.official') {
    throw "Unexpected Godot runtime: $version"
}
Write-Host $version
# Return only the console executable path to the caller.
Write-Output $godot
