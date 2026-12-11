# Standalone repo for the Claude Code audio hooks: plan

Date: 2026-12-11

## Decisions
- Repo: this folder (`claude-hooks`), git init, pushed to GitHub `danres-codes/claude-hooks` (public).
- License: MIT.
- No custom sound files: every event is spoken by the Piper voice (Windows SAPI voice as fallback).

## Layout
```
README.md, LICENSE, .gitignore
install.ps1      copy hooks to ~/.claude/hooks, merge settings/hooks.json into ~/.claude/settings.json
                 (backup, no duplicates, re-runnable), optional Piper setup (uv sync + voice download)
uninstall.ps1    remove our hook entries and files, keep other settings
settings/hooks.json
hooks/           notification.sh, speak_summary.ps1, speak_summary.sh, speak_toggle.sh,
                 pronunciations.txt, piper/{pyproject.toml, uv.lock, voice .onnx.json}
tools/test-pronunciations.ps1
docs/
```

## Changes
- notification.sh: speak a phrase per event instead of playing sound files.
  - Stop: no extra phrase when spoken summaries are on (the summary is the signal);
    "<title> is done" / "Task complete" when summaries are off; "Background tasks still running" on a pause.
  - awaiting_instructions: "<title> is awaiting instructions" (unchanged).
  - errors, subagent finished, tests passed/failed, build succeeded/failed: short phrases.
  - Phrases configurable at the top of the script.
- speak_summary.ps1: a named mutex so two voices never talk over each other (summaries still keep their 56 s deadline).
- Privacy: remove user paths/names from docs and comments; stop.log / subagent_stop.log (full message payloads)
  only when CLAUDE_HOOKS_DEBUG=1; logs, results.txt, .venv, *.onnx, flags git-ignored.
- test-pronunciations.ps1: use the repo's hooks folder when run from the repo, else ~/.claude/hooks.

## Verification
1. Install into a temporary HOME; check files and merged settings; run twice (no duplicates).
2. Dry runs for each event phrase and the summary.
3. Scan the repo for personal data (name, email, paths) before the first commit.
4. Commit, create the public GitHub repo, push.
