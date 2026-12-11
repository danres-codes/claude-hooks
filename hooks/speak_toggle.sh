#!/bin/bash
# Turn spoken summaries on or off, for WSL and Windows at once. One shared copy: keep identical in both.
# Usage: speak_toggle.sh [on|off|status]   (no argument: switch to the other state)
# The flag file .summaries_off lives in the Windows hooks folder, where speak_summary.ps1 checks it.
# "<chat title> is awaiting instructions" announcements are not affected.

case "$OSTYPE" in
    msys*|cygwin*)
        WIN_HOOKS="$HOME/.claude/hooks"
        PS=powershell
        ;;
    linux*)
        command -v powershell.exe >/dev/null 2>&1 || { echo "Needs Windows (WSL interop)." >&2; exit 1; }
        WINHOME=$(cd /mnt/c && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null </dev/null | tr -d '\r')
        WIN_HOOKS="$(wslpath -u "$WINHOME")/.claude/hooks"
        PS=powershell.exe
        ;;
    *) echo "Unsupported system: $OSTYPE" >&2; exit 1 ;;
esac
FLAG="$WIN_HOOKS/.summaries_off"
[ -d "$WIN_HOOKS" ] || { echo "Hooks folder not found: $WIN_HOOKS" >&2; exit 1; }

# Stop a summary that is speaking right now (the PID file is written by speak_summary.ps1)
stop_current() {
    (cd /mnt/c 2>/dev/null; "$PS" -NoProfile -c '
        $f = Join-Path ([IO.Path]::GetTempPath()) "claude_speak.pid"
        if (Test-Path $f) {
            try {
                $o = (Get-Content $f -Raw).Trim().Split(",")
                $p = Get-Process -Id ([int]$o[0]) -ErrorAction Stop
                if ($p.StartTime.Ticks -eq [int64]$o[1]) { taskkill /PID $p.Id /T /F 2>$null | Out-Null; "Stopped the summary that was speaking." }
            } catch {}
        }' 2>/dev/null | tr -d '\r')
}

ACTION=${1:-toggle}
if [ "$ACTION" = toggle ]; then
    if [ -e "$FLAG" ]; then ACTION=on; else ACTION=off; fi
fi
case "$ACTION" in
    on)     rm -f "$FLAG" ;;
    off)    : > "$FLAG"; stop_current ;;
    status) ;;
    *) echo "Usage: $(basename "$0") [on|off|status]" >&2; exit 2 ;;
esac
if [ -e "$FLAG" ]; then echo "Spoken summaries: OFF"; else echo "Spoken summaries: ON"; fi
