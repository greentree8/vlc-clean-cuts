# Clean Cuts installer for Windows.
#   Right-click > "Run with PowerShell", or:  powershell -ExecutionPolicy Bypass -File install.ps1 [-Uninstall]
param([switch]$Uninstall)
$ErrorActionPreference = "Stop"
$here  = Split-Path -Parent $MyInvocation.MyCommand.Path
$vlc   = Join-Path $env:APPDATA "vlc"
$lua   = Join-Path $vlc "lua"
$rc    = Join-Path $vlc "vlcrc"
$entry = "luaintf{intf=cleancuts_intf}"
$versionMatch = [regex]::Match((Get-Content -LiteralPath (Join-Path $here "lua\modules\cleancuts.lua") -Raw), '(?m)^M\.VERSION\s*=\s*"([^"]+)"')
$version = $versionMatch.Groups[1].Value
$files = @("modules\cleancuts.lua", "intf\cleancuts_intf.lua", "extensions\cleancuts.lua")

if (Get-Process vlc -ErrorAction SilentlyContinue) {
  Write-Host "Please quit VLC first (it rewrites its settings when it closes), then run this again."
  exit 1
}

function Get-RcLines { if (Test-Path $rc) { Get-Content -LiteralPath $rc -Encoding UTF8 } else { @() } }
function Set-RcLines($lines) { [IO.File]::WriteAllLines($rc, [string[]]$lines, (New-Object Text.UTF8Encoding $false)) }

if ($Uninstall) {
  foreach ($f in $files) { Remove-Item -LiteralPath (Join-Path $lua $f) -ErrorAction SilentlyContinue }
  $lines = Get-RcLines | ForEach-Object {
    if ($_ -like "extraintf=*") {
      $parts = $_.Substring(10).Split(":") | Where-Object { $_ -and $_ -ne $entry }
      "extraintf=" + ($parts -join ":")
    } else { $_ }
  }
  if (Test-Path $rc) { Set-RcLines $lines }
  Write-Host "Clean Cuts removed. (Your filters and settings are kept in $vlc\cleancuts.)"
  exit 0
}

Write-Host "Installing Clean Cuts into: $lua"
foreach ($f in $files) {
  $dest = Join-Path $lua $f
  New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
  Copy-Item -LiteralPath (Join-Path $here "lua\$f") -Destination $dest -Force
}

New-Item -ItemType Directory -Force -Path $vlc | Out-Null
$lines = @(Get-RcLines)
if ((Test-Path $rc) -and -not (Test-Path "$rc.cleancuts-backup")) { Copy-Item -LiteralPath $rc -Destination "$rc.cleancuts-backup" }
if ($lines -match "intf=cleancuts_intf") {
  Write-Host "Background script already enabled."
} else {
  $done = $false
  $lines = $lines | ForEach-Object {
    if (-not $done -and $_ -match "^extraintf=(.+)$") { $done = $true; "extraintf=$($Matches[1]):$entry" }
    elseif (-not $done -and $_ -match "^#?extraintf=$") { $done = $true; "extraintf=$entry" }
    else { $_ }
  }
  if (-not $done) { $lines = @($lines) + @("", "[core]", "extraintf=$entry") }
  Set-RcLines $lines
  Write-Host "Enabled the background script in $rc"
}
Write-Host ""
Write-Host "Done! Start VLC, play a video, then open View > Clean Cuts."
Write-Host "Installed Clean Cuts v$version."
