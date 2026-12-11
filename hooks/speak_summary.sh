#!/bin/bash
# Speak Claude's final message (Stop hook) or SPEAK_TEXT="..." (announcements from notification.sh).
# Thin wrapper: the real work (cleanup, pronunciation fixes, Piper voice, cancel-previous) lives in the
# Windows-side speak_summary.ps1, so Piper is installed once, on Windows, and WSL uses it through interop.
# Hook JSON arrives on stdin and is passed through.

case "$OSTYPE" in
    msys*|cygwin*)
        PS1_WIN=$(cygpath -w "$HOME/.claude/hooks/speak_summary.ps1")
        exec powershell -NoProfile -ExecutionPolicy Bypass -File "$PS1_WIN"
        ;;
    linux*)
        if command -v powershell.exe >/dev/null 2>&1; then
            # WSL: Windows profile folder, e.g. C:\Users\<you> (stdin from /dev/null so cmd.exe does not
            # eat the hook JSON; run from /mnt/c to avoid UNC cwd warnings)
            WINHOME=$(cd /mnt/c 2>/dev/null && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null </dev/null | tr -d '\r')
            [ -n "$WINHOME" ] || exit 0
            # powershell.exe fails silently when started from the WSL (UNC) cwd, so run from the C: drive
            cd /mnt/c || exit 0
            # Pass SPEAK_TEXT (announcements) through to Windows
            [ -n "$SPEAK_TEXT" ] && export WSLENV="${WSLENV:+$WSLENV:}SPEAK_TEXT"
            powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$WINHOME\\.claude\\hooks\\speak_summary.ps1"
        elif [ -n "$SPEAK_TEXT" ]; then
            # Plain Linux: announcements only, with whatever speech tool is installed
            if command -v spd-say >/dev/null 2>&1; then spd-say -w "$SPEAK_TEXT"
            elif command -v espeak-ng >/dev/null 2>&1; then espeak-ng "$SPEAK_TEXT"
            fi
        fi
        ;;
    darwin*)
        # macOS: announcements only, with the built-in voice
        [ -n "$SPEAK_TEXT" ] && say "$SPEAK_TEXT"
        ;;
esac
