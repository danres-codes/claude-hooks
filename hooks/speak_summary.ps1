# Stop hook: speak Claude's final message aloud with the local Piper voice (piper\ folder),
# falling back to Windows SAPI (System.Speech). Part of claude-hooks: see the repo README.
# Off switch: summaries are skipped while .summaries_off exists in this folder (speak_toggle.sh).
# Reads hook JSON on stdin. Uses last_assistant_message, falling back to the transcript.
# Timing: a summary must be silent before Claude Code's idle notification ("<title> is awaiting
# instructions"), which fires 60 s after Stop. It speaks only the whole sentences that fit before
# SPEAK_DEADLINE_SEC (default 56) seconds after this script started, and playback is cut off there.
# Env: SPEAK_DEADLINE_SEC (default 56), SPEAK_MAX_CHARS (fixed cap instead of the time budget),
#      SPEAK_RATE (-10..10, default 1, SAPI fallback only), SPEAK_DRY_RUN=1 prints text only.
#      SPEAK_TEXT="..." speaks that text instead of reading hook JSON (used by notification.sh for
#      announcements); it does not stop or replace a summary that is already speaking.
# Only one voice speaks at a time (named mutex): a newer one waits until the current one ends.
$ErrorActionPreference = 'Stop'
$deadlineSec = if ($env:SPEAK_DEADLINE_SEC) { [double]$env:SPEAK_DEADLINE_SEC } else { 56 }
$charsPerSec = 19     # measured Piper speed at --length-scale 0.8
$startupSec  = 2      # time for Piper to load and write the audio
$started     = (Get-Process -Id $PID).StartTime
function SecondsLeft { $deadlineSec - ((Get-Date) - $started).TotalSeconds }
# One voice at a time across all hook processes. Returns the held mutex, or $null after $waitSec.
# A killed speaker leaves the mutex abandoned; the next waiter then owns it (AbandonedMutexException).
function Enter-SpeakLock([double]$waitSec) {
    $m = New-Object Threading.Mutex($false, 'Local\ClaudeHooksSpeak')
    try { if ($m.WaitOne([int](1000 * [Math]::Max(0, $waitSec)))) { return $m } }
    catch [Threading.AbandonedMutexException] { return $m }
    $null
}
$rate     = if ($env:SPEAK_RATE) { [int]$env:SPEAK_RATE } else { 1 }

$announce = [bool]$env:SPEAK_TEXT
# Summaries turned off with speak_toggle.sh (announcements still play)
if (-not $announce -and (Test-Path (Join-Path $PSScriptRoot '.summaries_off'))) { exit 0 }
if ($announce) {
    $text = $env:SPEAK_TEXT
    $payload = $null
} else {
    try {
        $raw = [Console]::In.ReadToEnd()
        $payload = $raw | ConvertFrom-Json
    } catch { exit 0 }

    # Skip when background tasks are still running (a pause, not the final summary)
    if ($payload.background_tasks -and @($payload.background_tasks).Count -gt 0) { exit 0 }

    $text = $payload.last_assistant_message
}
if (-not $text -and $payload -and $payload.transcript_path -and (Test-Path $payload.transcript_path)) {
    $lines = Get-Content $payload.transcript_path -Tail 200
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        try { $e = $lines[$i] | ConvertFrom-Json } catch { continue }
        if ($e.type -eq 'assistant' -and $e.message.content) {
            $t = ($e.message.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join ' '
            if ($t.Trim()) { $text = $t; break }
        }
    }
}
if (-not $text) { exit 0 }

# Make markdown speakable
$text = [regex]::Replace($text, '(?s)```.*?```', ' code omitted. ')
$text = [regex]::Replace($text, '`([^`]*)`', '$1')
$text = [regex]::Replace($text, '\[([^\]]+)\]\([^)]*\)', '$1')
$text = [regex]::Replace($text, '(?m)^\s*#+\s*', '')
$text = [regex]::Replace($text, '(?m)^\s*[-*+]\s+', '')
$text = [regex]::Replace($text, '(?m)^\s*\|.*\|\s*$', '')
$text = [regex]::Replace($text, 'https?://\S+', 'link')
$text = [regex]::Replace($text, '[A-Za-z]:\\[^\s]+', 'file path')

# Pronunciation fixes from pronunciations.txt (format described in that file).
# Runs before ~ and > are stripped, since rules such as "->" and "~5" need them.
# $sapiText skips [[ phoneme ]] rules, which only Piper understands.
function Get-PronunciationRules {
    $file = Join-Path $PSScriptRoot 'pronunciations.txt'
    if (-not (Test-Path $file)) { return }
    foreach ($line in [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $i = $l.IndexOf(' => ')
        if ($i -lt 1) { continue }
        $pat = $l.Substring(0, $i).Trim()
        $to  = $l.Substring($i + 4).Trim()
        $opt = [Text.RegularExpressions.RegexOptions]::None
        if ($pat.StartsWith('re:')) {
            $pat = $pat.Substring(3)
        } else {
            if ($pat.StartsWith('i:')) { $pat = $pat.Substring(2); $opt = [Text.RegularExpressions.RegexOptions]::IgnoreCase }
            $pat = '(?<!\w)' + [regex]::Escape($pat) + '(?!\w)'
            $to  = $to.Replace('$', '$$')
        }
        try {
            [pscustomobject]@{ Regex = New-Object Text.RegularExpressions.Regex($pat, $opt); To = $to; Phonemes = $to.Contains('[[') }
        } catch {}   # skip a rule with a bad regex
    }
}
function Convert-Pronunciation($t, $rules, [bool]$phonemes) {
    foreach ($r in $rules) { if ($phonemes -or -not $r.Phonemes) { $t = $r.Regex.Replace($t, $r.To) } }
    $t
}
function Limit-Text($t, $maxChars) {
    $t = [regex]::Replace($t, '[*_>~]+', '')
    $t = [regex]::Replace($t, '\s+', ' ').Trim()
    if ($t.Length -gt $maxChars) {
        $cut = $t.Substring(0, $maxChars)
        $dot = $cut.LastIndexOf('. ')
        $t = if ($dot -gt 100) { $cut.Substring(0, $dot + 1) } else { $cut }
    }
    $t
}
$rules = if ($env:SPEAK_NO_RULES) { @() } else { @(Get-PronunciationRules) }   # SPEAK_NO_RULES=1: hear the raw text
$sapiText = Convert-Pronunciation $text $rules $false
$text     = Convert-Pronunciation $text $rules $true

# Length: fixed cap if SPEAK_MAX_CHARS is set; announcements are short; summaries fit the time left
if ($env:SPEAK_MAX_CHARS) { $maxChars = [int]$env:SPEAK_MAX_CHARS }
elseif ($announce)        { $maxChars = 600 }
else                      { $maxChars = [int][Math]::Max(0, ((SecondsLeft) - $startupSec) * $charsPerSec) }
$text     = Limit-Text $text $maxChars
$sapiText = Limit-Text $sapiText $maxChars
if (-not $text) { exit 0 }

if ($env:SPEAK_DRY_RUN) { Write-Output $text; exit 0 }

# Newest summary wins: stop any earlier run (and its piper child) before speaking.
# Short announcements (SPEAK_TEXT) skip this so they never cut off a summary.
$tmp = [IO.Path]::GetTempPath()
$pidFile = Join-Path $tmp 'claude_speak.pid'
if (-not $announce -and (Test-Path $pidFile)) {
    try {
        $old = (Get-Content $pidFile -Raw).Trim().Split(',')
        $p = Get-Process -Id ([int]$old[0]) -ErrorAction Stop
        # Guard against PID reuse: only kill if the start time matches what we recorded
        if ($p.StartTime.Ticks -eq [int64]$old[1]) { & taskkill /PID $p.Id /T /F 2>$null | Out-Null }
    } catch {}
}
if (-not $announce) {
    $me = Get-Process -Id $PID
    Set-Content $pidFile -Value ('{0},{1}' -f $PID, $me.StartTime.Ticks) -NoNewline
}
# Remove wavs left behind by killed runs
Get-ChildItem $tmp -Filter 'claude_speak_*' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-5) } |
    Remove-Item -ErrorAction SilentlyContinue

# Preferred: local Piper neural voice (en_US-hfc_female-medium, 1.25x speed). Fallback: Windows SAPI.
$piperDir = Join-Path $PSScriptRoot 'piper'
$py    = Join-Path $piperDir '.venv\Scripts\python.exe'
$model = Join-Path $piperDir 'en_US-hfc_female-medium.onnx'
if ((Test-Path $py) -and (Test-Path $model)) {
    $wav = Join-Path ([IO.Path]::GetTempPath()) ("claude_speak_{0}.wav" -f [guid]::NewGuid().ToString('N'))
    $txt = [IO.Path]::ChangeExtension($wav, '.txt')
    try {
        # Text goes in as a UTF-8 file: piping from Windows PowerShell would turn [[ IPA ]] into '?'
        [IO.File]::WriteAllText($txt, $text, (New-Object Text.UTF8Encoding $false))
        & $py -m piper -m $model --length-scale 0.8 -i $txt -f $wav 2>$null
        if ((Test-Path $wav) -and (Get-Item $wav).Length -gt 1000) {
            $player = New-Object Media.SoundPlayer $wav
            $lock = Enter-SpeakLock $(if ($announce) { 30 } else { SecondsLeft })
            if (-not $lock -and -not $announce) { exit 0 }   # deadline passed while another voice spoke
            if ($announce) {
                $player.PlaySync()
            } else {
                # Play until the audio ends or the deadline passes, whichever is first
                $fs = [IO.File]::OpenRead($wav); $hdr = New-Object byte[] 44; [void]$fs.Read($hdr, 0, 44); $fs.Close()
                $audioSec = ((Get-Item $wav).Length - 44) / [BitConverter]::ToInt32($hdr, 28)
                $waitSec  = [Math]::Max(0, [Math]::Min($audioSec + 0.2, (SecondsLeft)))
                $player.Play()
                Start-Sleep -Milliseconds ([int](1000 * $waitSec))
                $player.Stop()
            }
            exit 0
        }
    } catch {
    } finally {
        Remove-Item $wav, $txt -ErrorAction SilentlyContinue
    }
}

$lock = Enter-SpeakLock $(if ($announce) { 30 } else { SecondsLeft })
if (-not $lock -and -not $announce) { exit 0 }
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$s.Rate = $rate
if ($announce) {
    $s.Speak($sapiText)
} else {
    $prompt = $s.SpeakAsync($sapiText)
    while (-not $prompt.IsCompleted -and (SecondsLeft) -gt 0) { Start-Sleep -Milliseconds 100 }
    $s.SpeakAsyncCancelAll()
}
