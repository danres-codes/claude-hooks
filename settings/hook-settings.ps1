# Shared by install.ps1 and uninstall.ps1: finds and removes claude-hooks entries in settings.json.
# An entry is ours when any of its commands runs one of our scripts from ~/.claude/hooks.
$script:OurScripts = 'notification\.sh|speak_summary\.(sh|ps1)'

function Test-OurEntry($entry) {
    foreach ($h in @($entry.hooks)) {
        if ($h.command -match "\.claude/hooks/($script:OurScripts)") { return $true }
    }
    $false
}

# Returns the settings object without our hook entries (and without events left empty)
function Remove-OurHooks($cfg) {
    if (-not $cfg.PSObject.Properties['hooks']) { return $cfg }
    foreach ($event in @($cfg.hooks.PSObject.Properties)) {
        $keep = @(@($event.Value) | Where-Object { -not (Test-OurEntry $_) })
        if ($keep.Count) { $cfg.hooks | Add-Member $event.Name $keep -Force }
        else { $cfg.hooks.PSObject.Properties.Remove($event.Name) }
    }
    if (-not @($cfg.hooks.PSObject.Properties).Count) { $cfg.PSObject.Properties.Remove('hooks') }
    $cfg
}
