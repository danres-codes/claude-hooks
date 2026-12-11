# claude-hooks

Spoken notifications for [Claude Code](https://claude.com/claude-code) on Windows. Claude tells you, out loud,
when it finishes, when it needs your input, and when tests or builds pass or fail. It can also read a short
summary of its last reply.

Speech uses a local neural voice ([Piper](https://github.com/OHF-Voice/piper1-gpl), `en_US-hfc_female-medium`),
falling back to the built-in Windows voice. Everything runs offline and hooks run asynchronously, so they never slow Claude down.

## What you hear

| Claude Code event | You hear |
|---|---|
| Claude finishes (`Stop`) | A spoken summary of its last message. With summaries off: "*&lt;chat title&gt;* is done" |
| Claude pauses with background tasks running | "Background tasks still running" |
| Claude waits for you (`Notification`, `PermissionRequest`) | "*&lt;chat title&gt;* is awaiting instructions" |
| Error (`StopFailure`, `PermissionDenied`) | "Something went wrong" |
| A subagent finishes (`SubagentStop`) | "Subagent finished" |
| A test or build command succeeds or fails (`PostToolUse` / `PostToolUseFailure` on Bash) | "Tests passed", "Tests failed", "Build succeeded", "Build failed" |

Other shell commands stay silent. The chat title is your `/rename` name, or else Claude's automatic title.
Only one voice speaks at a time; a newer summary replaces an older one.
To change the phrases, edit the `SAY_*` lines at the top of `~/.claude/hooks/notification.sh`.

## Requirements

- Windows 10/11 with Windows PowerShell 5.1
- [Git for Windows](https://git-scm.com/download/win) (Claude Code runs hooks with Git Bash)
- [uv](https://docs.astral.sh/uv/) for the Piper voice (optional; without it the Windows voice is used)

## Install

```powershell
git clone https://github.com/danres-codes/claude-hooks.git
cd claude-hooks
powershell -ExecutionPolicy Bypass -File install.ps1
```

The installer:
- copies `hooks\` to `%USERPROFILE%\.claude\hooks\`
- adds the hooks from `settings\hooks.json` to `%USERPROFILE%\.claude\settings.json`, after backing it up
- sets up Piper (`uv sync`) and downloads the voice model (about 63 MB)

It's safe to run again to update. Your other hooks and settings aren't touched, and an edited
`pronunciations.txt` is kept. Use `-SkipPiper` to install without the Piper voice. Start a new Claude Code
session afterwards.

To uninstall, run `powershell -ExecutionPolicy Bypass -File uninstall.ps1`.

## Spoken summaries

When Claude stops, `speak_summary.ps1` reads its last message aloud, with markdown, code blocks, links and file paths removed.

```bash
~/.claude/hooks/speak_toggle.sh off      # turn off (also stops a summary that is speaking)
~/.claude/hooks/speak_toggle.sh on
~/.claude/hooks/speak_toggle.sh status
~/.claude/hooks/speak_toggle.sh          # switch to the other state
```

Claude Code's idle notification fires about 60 s after Claude stops. So a summary speaks only the whole sentences
that finish within 56 s (`SPEAK_DEADLINE_SEC`), and playback is cut off at that point.

## Pronunciation fixes

Piper mispronounces some words, especially acronyms ("PM" sounds like "pem", and "CLI" sounds like "kly").
`~/.claude/hooks/pronunciations.txt` rewrites text before it's spoken. It ships with about 150 rules for times, units,
tech terms (AWS, SQL as "sequel", CI/CD, kubectl, ...), acronym plurals and brand names. Each rule was checked by ear.

```text
AWS => Eh W S                                  whole word, case-sensitive
i:readme => read me                            whole word, case-insensitive
re:\bFY\s?(\d{4})\b => fiscal year $1          .NET regular expression
GUI => [[ ˈɡuːi ]]                             raw Piper phonemes (skipped by the Windows voice)
```

Rules apply top to bottom. Tips: spell out letters with spaces ("C L I"), write a lone letter A as "Eh" (otherwise
it's read as the word "a"), and write acronym plurals as "L L M's".

To check words by ear, `tools\test-pronunciations.ps1` speaks each entry and asks whether it sounded right. It saves your answers to
`tools\results.txt`. Run it with `-Words "kubectl","3 PM"` to check specific words, or with `-Retest` to replay only the ones you marked wrong.

## WSL

Claude Code sessions in WSL can share the Windows voice. Copy `hooks/*.sh` to `~/.claude/hooks/` in WSL, and add
the same hooks to the WSL `~/.claude/settings.json` without the `case "$(uname -s)" ...` wrapper. The scripts call
the Windows `speak_summary.ps1` through interop, so Piper only needs to be installed on Windows.
The wrapper in the Windows settings keeps those hooks from running a second time when a WSL session also loads the Windows settings file.

## Configuration

| Environment variable | Default | Effect |
|---|---|---|
| `SPEAK_DEADLINE_SEC` | 56 | Seconds after Stop by which a summary must be silent |
| `SPEAK_MAX_CHARS` | (time budget) | Fixed character limit for summaries |
| `SPEAK_RATE` | 1 | Windows voice speed (-10 to 10) |
| `SPEAK_TEXT` | | Speak this text instead of the hook message |
| `SPEAK_DRY_RUN=1` | | Print the text that would be spoken, without speaking it |
| `SPEAK_NO_RULES=1` | | Skip the pronunciation fixes |
| `NOTIFY_DRY_RUN=1` | | Log the event decision without speaking |
| `CLAUDE_HOOKS_DEBUG=1` | | Also save the raw Stop/SubagentStop hook data to `stop.log` / `subagent_stop.log` (this includes Claude's messages) |

`~/.claude/hooks/hook_calls.log` records one line per event: the time, the event and what was said. All logs are trimmed automatically.

## Troubleshooting

```bash
# Speak a test phrase
SPEAK_TEXT="Testing Claude hooks" bash ~/.claude/hooks/speak_summary.sh
# Run the exact command a hook would run
echo '{"hook_event_name":"Notification"}' | bash -c 'case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) bash ~/.claude/hooks/notification.sh awaiting_instructions ;; esac'
tail -5 ~/.claude/hooks/hook_calls.log
```

- **No voice, but the log shows "say: ..."**: check that `~/.claude/hooks/piper/.venv/Scripts/python.exe` and the `.onnx` model exist (re-run the installer). Without them, the Windows voice is used.
- **"Awaiting instructions" doesn't come right after Claude stops**: this is expected. Claude Code sends that notification only about 60 s after it stops, and only if you seem to be away.
- **Hook errors**: they appear in session transcripts as `hook_non_blocking_error`. Don't use `git-bash.exe` or `C:\...` paths in hook commands. Use `bash ~/.claude/hooks/...`.

## License

[MIT](LICENSE). Piper and its voices have their own licenses. See the
[voice's model card](https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/hfc_female/medium).
