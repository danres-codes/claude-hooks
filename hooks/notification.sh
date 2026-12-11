#!/bin/bash
# Claude Code audio hooks: speaks a short phrase for each hook event.
# Speech goes through speak_summary.sh / speak_summary.ps1 (Piper voice, Windows SAPI fallback).
# Runs in Windows Git Bash and in WSL (speech is routed to Windows). Uses only bash/grep/sed.
#
# Usage: notification.sh <type>   (hook JSON arrives on stdin)
#   task_complete          Stop: silent while spoken summaries are on (the summary is the signal),
#                          otherwise "<title> is done"; "Background tasks still running" on a pause
#   awaiting_instructions  Notification / PermissionRequest: "<title> is awaiting instructions"
#   error_occurred         StopFailure / PermissionDenied
#   subagent_complete      SubagentStop: only for real subagents (transcript file exists)
#   bash_success           PostToolUse(Bash): "Tests passed" / "Build succeeded" for test/build commands
#   bash_failure           PostToolUseFailure(Bash): "Tests failed" / "Build failed"
# Env: NOTIFY_DRY_RUN=1      log the decision without speaking
#      CLAUDE_HOOKS_DEBUG=1  also keep raw Stop/SubagentStop payloads in stop.log / subagent_stop.log

# ---- Phrases: edit to taste. {title} is the chat title (your /rename, else the automatic title) ----
SAY_DONE="{title} is done"
SAY_DONE_NO_TITLE="Task complete"
SAY_PAUSED="Background tasks still running"
SAY_AWAITING="{title} is awaiting instructions"
SAY_AWAITING_NO_TITLE="Awaiting instructions"
SAY_ERROR="Something went wrong"
SAY_SUBAGENT="Subagent finished"
SAY_TESTS_PASSED="Tests passed"
SAY_TESTS_FAILED="Tests failed"
SAY_BUILD_OK="Build succeeded"
SAY_BUILD_FAILED="Build failed"

NOTIFICATION_TYPE=${1:-task_complete}
HOOKS_DIR="$HOME/.claude/hooks"
CALL_LOG="$HOOKS_DIR/hook_calls.log"
SUBAGENT_MARK="$HOOKS_DIR/.last_subagent_complete"
PAYLOAD=$(cat | tr -d '\r\n')

# First string value for a JSON key, e.g. json_str command
json_str() {
    printf '%s' "$PAYLOAD" \
        | grep -o '"'"$1"'"[[:space:]]*:[[:space:]]*"\([^"\\]\|\\.\)*"' \
        | head -n 1 \
        | sed 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//; s/"$//'
}

# Keep a log file from growing without limit
trim_log() {
    if [ -f "$1" ] && [ "$(wc -l < "$1")" -gt 1000 ]; then
        tail -n 500 "$1" > "$1.tmp" && mv "$1.tmp" "$1"
    fi
}

# Raw payloads contain message text, so they are only kept when debugging
debug_log() {
    [ -n "$CLAUDE_HOOKS_DEBUG" ] || return 0
    echo "$(date '+%F %T') $PAYLOAD" >> "$HOOKS_DIR/$1"
    trim_log "$HOOKS_DIR/$1"
}

# One log line per call: time, type, event, tool/notification type, decision
log_call() {
    local detail
    detail="$(json_str tool_name)$(json_str notification_type)"
    printf '%s %s %s %s -> %s\n' "$(date '+%F %T')" "$NOTIFICATION_TYPE" \
        "$(json_str hook_event_name)" "$detail" "$1" >> "$CALL_LOG"
    trim_log "$CALL_LOG"
}

# Windows path (C:\...) or ~ to a path this shell can test
to_posix() {
    local p="${1/#\~/$HOME}"
    if [[ "$p" =~ ^[A-Za-z]: ]]; then
        if command -v cygpath &> /dev/null; then p=$(cygpath -u "$p")
        elif command -v wslpath &> /dev/null; then p=$(wslpath -u "$p")
        fi
    fi
    printf '%s' "$p"
}

# Classify a shell command as test, build, or other
CMD_START='(^|[;&|(]+[[:space:]]*|(uv|poetry|pipenv|hatch|pdm) run[[:space:]]+|npx[[:space:]]+)'
CMD_END='([[:space:]]|$|[;&|)])'
TEST_RE="${CMD_START}(pytest|py\.test|python3? -m (pytest|unittest)|(npm|pnpm|yarn|bun) (run )?test|jest|vitest|go test|cargo test|dotnet test|mvnw? test|gradlew? test|tox|nox)${CMD_END}"
BUILD_RE="${CMD_START}((npm|pnpm|yarn|bun) run build|uv build|python3? -m build|cargo build|go build|docker (compose )?build|docker-compose build|dotnet build|mvnw? (package|install|compile)|gradlew? (build|assemble)|tsc)${CMD_END}"
classify_cmd() {
    local cmd
    cmd=$(json_str command)
    if printf '%s' "$cmd" | grep -Eq "$TEST_RE"; then echo test
    elif printf '%s' "$cmd" | grep -Eq "$BUILD_RE"; then echo build
    else echo other
    fi
}

# Newest chat title from the session transcript: your /rename (customTitle) wins over aiTitle
chat_title() {
    local t f v
    t=$(to_posix "$(json_str transcript_path | sed 's/\\\\/\\/g')")
    [ -f "$t" ] || return 0
    for f in customTitle aiTitle; do
        v=$(grep -o '"'"$f"'"[[:space:]]*:[[:space:]]*"\([^"\\]\|\\.\)*"' "$t" | tail -n 1 \
            | sed 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\"/"/g; s/\\\\/\\/g')
        if [ -n "$v" ]; then printf '%s' "$v"; return 0; fi
    done
}

# Fill {title} into a phrase, or use the no-title phrase
with_title() {
    local title
    title=$(chat_title)
    if [ -n "$title" ]; then printf '%s' "${1//\{title\}/"$title"}"; else printf '%s' "$2"; fi
}

# Are spoken summaries on? The off flag lives in the Windows hooks folder (see speak_toggle.sh).
summaries_on() {
    local dir="$HOOKS_DIR" winhome
    if [[ "$OSTYPE" == linux* ]] && command -v powershell.exe &> /dev/null; then
        winhome=$(cd /mnt/c 2>/dev/null && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null </dev/null | tr -d '\r')
        [ -n "$winhome" ] && dir="$(wslpath -u "$winhome")/.claude/hooks"
    fi
    [ ! -e "$dir/.summaries_off" ]
}

SAY=""
case "$NOTIFICATION_TYPE" in
    task_complete)
        debug_log stop.log
        # Stop also fires while background tasks are still running: that's a pause, not done
        if printf '%s' "$PAYLOAD" | grep -q '"background_tasks"[[:space:]]*:[[:space:]]*\[[[:space:]]*[^][:space:]]'; then
            SAY="$SAY_PAUSED"
            # Race: a subagent that just finished can still be listed as running.
            # If a subagent finished in the last 5 s, treat this Stop as done.
            LAST=$(cat "$SUBAGENT_MARK" 2>/dev/null || echo 0)
            if [ $(( $(date +%s) - ${LAST:-0} )) -le 5 ]; then SAY=""; fi
        fi
        if [ -z "$SAY" ]; then
            if summaries_on; then log_call "silent (spoken summary covers it)"; exit 0; fi
            SAY=$(with_title "$SAY_DONE" "$SAY_DONE_NO_TITLE")
        fi
        ;;
    subagent_complete)
        debug_log subagent_stop.log
        # SubagentStop also fires for Claude Code's internal agents.
        # Only speak for real subagents (Agent tool), which write a transcript file.
        AGENT_TRANSCRIPT=$(to_posix "$(json_str agent_transcript_path | sed 's/\\\\/\\/g')")
        if [ -z "$AGENT_TRANSCRIPT" ] || [ ! -f "$AGENT_TRANSCRIPT" ]; then
            log_call "skipped (internal agent)"; exit 0
        fi
        # SubagentStop fires a second time for the same agent with stop_hook_active true
        if printf '%s' "$PAYLOAD" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
            log_call "skipped (repeat)"; exit 0
        fi
        date +%s > "$SUBAGENT_MARK"
        SAY="$SAY_SUBAGENT"
        ;;
    awaiting_instructions)
        SAY=$(with_title "$SAY_AWAITING" "$SAY_AWAITING_NO_TITLE")
        ;;
    error_occurred)
        SAY="$SAY_ERROR"
        ;;
    bash_success)
        case "$(classify_cmd)" in
            test)  SAY="$SAY_TESTS_PASSED" ;;
            build) SAY="$SAY_BUILD_OK" ;;
            *)     exit 0 ;;   # ordinary command: stay quiet, don't log
        esac
        ;;
    bash_failure)
        case "$(classify_cmd)" in
            test)  SAY="$SAY_TESTS_FAILED" ;;
            build) SAY="$SAY_BUILD_FAILED" ;;
            *)     exit 0 ;;
        esac
        ;;
    *)
        log_call "unknown type"; exit 0
        ;;
esac

log_call "say: $SAY"
[ -n "$NOTIFY_DRY_RUN" ] && exit 0
[ -n "$SAY" ] || exit 0

SPEAK_TEXT="$SAY" bash "$HOOKS_DIR/speak_summary.sh" < /dev/null
