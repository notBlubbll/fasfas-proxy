# Deploys this checkout into the OpenCode plugin folder and reloads the proxy in
# place, with no service restart.
#
#   powershell -File scripts\deploy.ps1
#
# 1. refuses to copy anything if index.js or the panel does not parse
# 2. copies both parts into ONE plugin dir (fasfas-proxy): the proxy and the
#    GUI bundle live side by side, like prism after its split-layout merge
# 3. asks the running proxy to swap in the new code (POST /admin/reload)
# 4. waits until a different copy answers /status, and reports it
#
# A proxy older than the hot-reload endpoint has to be restarted once with
# `opencode service restart`; after that this script is all that is needed.
# The desktop app finds gui-experimental.cjs in any plugin dir, so the separate
# fasfas-usage dir is removed here (a service restart makes it stick).
param(
  [string]$PluginDir = "$env:USERPROFILE\.config\opencode\plugins",
  [string]$Url = "http://127.0.0.1:17331"
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot

foreach ($file in @("$repo\index.js", "$repo\gui-experimental.cjs")) {
  node --check $file
  if ($LASTEXITCODE -ne 0) { throw "$file does not parse; nothing was deployed" }
}

$proxyDir = Join-Path $PluginDir "fasfas-proxy"
New-Item -ItemType Directory -Force -Path $proxyDir | Out-Null
Copy-Item "$repo\index.js" (Join-Path $proxyDir "index.js") -Force
Copy-Item "$repo\gui-experimental.cjs" $proxyDir -Force
# package.json points Desktop at gui/plugin.toml (the plugin.toml format the
# Desktop app loads as the package's ./gui-experimental part).
Copy-Item "$repo\package.json" $proxyDir -Force
# GUI part: plain CommonJS modules beside plugin.toml.
$guiDst = Join-Path $proxyDir "gui"
if (Test-Path $guiDst) { Remove-Item $guiDst -Recurse -Force }
Copy-Item "$repo\gui" $guiDst -Recurse -Force
# One plugin dir for both parts; the split fasfas-usage dir is obsolete.
Remove-Item (Join-Path $PluginDir "fasfas-usage") -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "copied proxy, panel and gui/ into $proxyDir"

try {
  $before = (Invoke-RestMethod -Uri "$Url/status" -TimeoutSec 5).instance
} catch {
  Write-Host "proxy is not answering at $Url; files are in place and will load on the next start"
  exit 0
}
if (-not $before) {
  Write-Host "the running proxy predates hot reload. Run 'opencode service restart' once; later deploys need no restart."
  exit 0
}

try {
  Invoke-RestMethod -Method Post -Uri "$Url/admin/reload" -Headers @{ "x-fasfas-admin" = "1" } -TimeoutSec 5 | Out-Null
} catch {
  Write-Host "reload request failed: $($_.Exception.Message)"
  exit 1
}

$after = $null
for ($i = 0; $i -lt 40; $i++) {
  Start-Sleep -Milliseconds 250
  try { $after = (Invoke-RestMethod -Uri "$Url/status" -TimeoutSec 3).instance } catch { $after = $null }
  if ($after -and $after -ne $before) { break }
}

if ($after -and $after -ne $before) {
  Write-Host "reloaded: $before -> $after"
} else {
  Write-Host "no new copy answered within 10s; the old code is still serving (check .fasfas-proxy.log for 'hot reload aborted')"
  exit 1
}
