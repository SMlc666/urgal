$ErrorActionPreference = 'Stop'
$gitBin = 'C:\Program Files\Git\usr\bin'
$tar = Join-Path $gitBin 'tar.exe'
$gpg = Join-Path $gitBin 'gpg.exe'
if (!(Test-Path -LiteralPath $tar -PathType Leaf) -or !(Test-Path -LiteralPath $gpg -PathType Leaf)) {
  Write-Output 'HY_CACHE_TOOLS=UNAVAILABLE'
  exit 2
}
$tarVersion = & $tar --version
if ($LASTEXITCODE -ne 0 -or @($tarVersion)[0] -notmatch '^tar \(GNU tar\) ') { exit 2 }
$gpgVersion = & $gpg --version
if ($LASTEXITCODE -ne 0 -or @($gpgVersion)[0] -notmatch '^gpg \(GnuPG\) 2\.') { exit 2 }
$env:PATH = "$gitBin;$env:PATH"
if (!(Get-Command 'zstd.exe' -CommandType Application -ErrorAction SilentlyContinue)) { exit 2 }
$gitBin | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
Write-Output 'HY_CACHE_TOOLS=PASS'
