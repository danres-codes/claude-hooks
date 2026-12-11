# Installs claude-hooks for Claude Code on Windows.
#   powershell -ExecutionPolicy Bypass -File install.ps1 [-SkipPiper] [-ClaudeDir <path>]
#
# - Copies hooks\ to <ClaudeDir>\hooks (scripts are updated; an existing pronunciations.txt is kept).
# - Adds the hooks from settings\hooks.json to <ClaudeDir>\settings.json (backup first). Safe to re-run:
#   earlier claude-hooks entries are replaced, other hooks and settings are left alone.
# - Sets up the Piper voice with uv (skip with -SkipPiper; speech then uses the Windows voice).
param(
    [switch]$SkipPiper,
    [string]$ClaudeDir = (Join-Path $env:USERPROFILE '.claude')
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell can serialize arrays as {"value":[...],"Count":n}; this restores plain arrays
Remove-TypeData System.Array -ErrorAction SilentlyContinue

$repo     = $PSScriptRoot
$hooksDir = Join-Path $ClaudeDir 'hooks'
$settings = Join-Path $ClaudeDir 'settings.json'
$utf8     = New-Object Text.UTF8Encoding $false
. (Join-Path $repo 'settings\hook-settings.ps1')

if (-not (Get-Command bash -ErrorAction SilentlyContinue)) {
    Write-Warning 'bash was not found. Claude Code on Windows runs hooks with Git Bash: install Git for Windows.'
}

# 1. Files
New-Item -ItemType Directory -Force (Join-Path $hooksDir 'piper') | Out-Null
foreach ($f in 'notification.sh', 'speak_summary.sh', 'speak_toggle.sh', 'speak_summary.ps1') {
    Copy-Item (Join-Path $repo "hooks\$f") $hooksDir -Force
}
foreach ($f in 'pyproject.toml', 'uv.lock', 'en_US-hfc_female-medium.onnx.json') {
    Copy-Item (Join-Path $repo "hooks\piper\$f") (Join-Path $hooksDir 'piper') -Force
}
$pron = Join-Path $hooksDir 'pronunciations.txt'
if (Test-Path $pron) {
    Copy-Item (Join-Path $repo 'hooks\pronunciations.txt') (Join-Path $hooksDir 'pronunciations.default.txt') -Force
    Write-Host 'Kept your pronunciations.txt (the repo version is saved as pronunciations.default.txt).'
} else {
    Copy-Item (Join-Path $repo 'hooks\pronunciations.txt') $pron
}
Write-Host "Copied hooks to $hooksDir"

# 2. Settings
$ours = (Get-Content (Join-Path $repo 'settings\hooks.json') -Raw -Encoding UTF8 | ConvertFrom-Json).hooks
if (Test-Path $settings) {
    $backup = "$settings.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item $settings $backup
    $cfg = Get-Content $settings -Raw -Encoding UTF8 | ConvertFrom-Json
    Write-Host "Backed up settings to $backup"
} else {
    $cfg = New-Object PSObject
}
$cfg = Remove-OurHooks $cfg
if (-not $cfg.PSObject.Properties['hooks']) { $cfg | Add-Member hooks (New-Object PSObject) }
foreach ($event in $ours.PSObject.Properties) {
    $existing = if ($cfg.hooks.PSObject.Properties[$event.Name]) { @($cfg.hooks.($event.Name)) } else { @() }
    $merged = @($existing) + @($event.Value)
    $cfg.hooks | Add-Member $event.Name $merged -Force
}
[IO.File]::WriteAllText($settings, ($cfg | ConvertTo-Json -Depth 32), $utf8)
Write-Host "Added hooks to $settings"

# 3. Piper voice
if ($SkipPiper) {
    Write-Host 'Skipped Piper: speech uses the Windows voice. Re-run without -SkipPiper to add it.'
} elseif (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
    Write-Warning 'uv was not found, so Piper was not set up (speech uses the Windows voice). Install uv (https://docs.astral.sh/uv/) and re-run.'
} else {
    Push-Location (Join-Path $hooksDir 'piper')
    try {
        & uv sync --quiet
        if (-not (Test-Path 'en_US-hfc_female-medium.onnx')) {
            Write-Host 'Downloading the Piper voice (about 63 MB)...'
            & uv run --quiet python -m piper.download_voices en_US-hfc_female-medium
        }
    } finally { Pop-Location }
    if (Test-Path (Join-Path $hooksDir 'piper\en_US-hfc_female-medium.onnx')) { Write-Host 'Piper voice ready.' }
    else { Write-Warning 'Piper voice download failed; speech uses the Windows voice.' }
}

Write-Host "`nDone. Start a new Claude Code session to load the hooks. Test:"
Write-Host '  bash -c ''SPEAK_TEXT="Claude hooks installed" ~/.claude/hooks/speak_summary.sh'''
