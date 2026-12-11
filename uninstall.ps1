# Removes claude-hooks: its entries in settings.json (backup first) and its files in ~/.claude/hooks.
#   powershell -ExecutionPolicy Bypass -File uninstall.ps1 [-ClaudeDir <path>]
# Other hooks and settings are left alone. pronunciations.txt is kept, since you may have edited it.
param([string]$ClaudeDir = (Join-Path $env:USERPROFILE '.claude'))
$ErrorActionPreference = 'Stop'
Remove-TypeData System.Array -ErrorAction SilentlyContinue

$hooksDir = Join-Path $ClaudeDir 'hooks'
$settings = Join-Path $ClaudeDir 'settings.json'
. (Join-Path $PSScriptRoot 'settings\hook-settings.ps1')

if (Test-Path $settings) {
    $backup = "$settings.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item $settings $backup
    $cfg = Remove-OurHooks (Get-Content $settings -Raw -Encoding UTF8 | ConvertFrom-Json)
    [IO.File]::WriteAllText($settings, ($cfg | ConvertTo-Json -Depth 32), (New-Object Text.UTF8Encoding $false))
    Write-Host "Removed hook entries from $settings (backup: $backup)"
}

$files = 'notification.sh', 'speak_summary.sh', 'speak_toggle.sh', 'speak_summary.ps1', 'pronunciations.default.txt',
         'hook_calls.log', 'stop.log', 'subagent_stop.log', '.last_subagent_complete', '.summaries_off', 'piper'
foreach ($f in $files) {
    $p = Join-Path $hooksDir $f
    if (Test-Path $p) { Remove-Item $p -Recurse -Force }
}
Write-Host "Removed claude-hooks files from $hooksDir (kept pronunciations.txt)."
