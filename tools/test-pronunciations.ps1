# Speaks every entry of ~/.claude/hooks/pronunciations.txt through the real hook (speak_summary.ps1,
# Piper voice, rules applied) and asks whether it sounded right. Answers go to results.txt.
#
# Usage:  powershell -ExecutionPolicy Bypass -File test-pronunciations.ps1 [-Words "foo","bar"] [-Restart] [-Retest]
#   -Words    test only these words/phrases instead of the whole list
#   -Retest   replay only the items marked BAD in results.txt (their old answers are replaced)
#   -Restart  start over (by default, items already in results.txt are skipped so you can resume)
#
# Keys:  y = sounds right   n = wrong (you can type how it should sound)   r = replay
#        o = play the original without fixes   s = skip   q = quit (progress is saved)
param([string[]]$Words, [switch]$Restart, [switch]$Retest)

$hooks   = Join-Path $env:USERPROFILE '.claude\hooks'
$speaker = Join-Path $hooks 'speak_summary.ps1'
$list    = Join-Path $hooks 'pronunciations.txt'
$results = Join-Path $PSScriptRoot 'results.txt'

# Sample phrases for the regex rules (re: lines have no single word to test)
$regexSamples = @(
    '3 PM', '3pm', '3 p.m.', '10am', '10:00 AM', '3:05pm', 'at 10:00', '5 ms', '2 KB', '10 MB', '2GB', '1 TB',
    '1.5x faster', 'v1.2.3', 'a -> b', 'a => b', 'a → b', '~5 minutes', 'issue #3', 'FY27'
)

if ($Words) {
    $items = $Words
} else {
    $items = $regexSamples + @(
        foreach ($line in [IO.File]::ReadAllLines($list, [Text.Encoding]::UTF8)) {
            $l = $line.Trim()
            if (-not $l -or $l.StartsWith('#') -or $l.StartsWith('re:')) { continue }
            $i = $l.IndexOf(' => ')
            if ($i -lt 1) { continue }
            $l.Substring(0, $i).Trim() -replace '^i:', ''
        }
    )
}

if ($Restart -and (Test-Path $results)) { Remove-Item $results }
if ($Retest) {
    # Take the BAD rows out of results.txt and test just those words again
    $all = [IO.File]::ReadAllLines($results, [Text.Encoding]::UTF8)
    $bad = @($all | Where-Object { $_.StartsWith("BAD`t") })
    if (-not $bad) { Write-Host 'Nothing marked BAD in results.txt.'; exit 0 }
    $items = @($bad | ForEach-Object { $_.Split("`t")[1] })
    [IO.File]::WriteAllLines($results, [string[]]@($all | Where-Object { -not $_.StartsWith("BAD`t") }), [Text.Encoding]::UTF8)
}
if (-not (Test-Path $results)) {
    [IO.File]::WriteAllText($results, "# status`tword`tspoken as`tyour note`ttime`r`n", [Text.Encoding]::UTF8)
}
$done = @{}
foreach ($l in [IO.File]::ReadAllLines($results, [Text.Encoding]::UTF8)) {
    if ($l -and -not $l.StartsWith('#')) { $done[$l.Split("`t")[1]] = $true }
}

function Invoke-Speak([string]$text, [switch]$DryRun, [switch]$NoRules) {
    $env:SPEAK_TEXT = $text
    $env:SPEAK_DRY_RUN = if ($DryRun) { '1' } else { $null }
    $env:SPEAK_NO_RULES = if ($NoRules) { '1' } else { $null }
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $speaker
    $env:SPEAK_TEXT = $null; $env:SPEAK_DRY_RUN = $null; $env:SPEAK_NO_RULES = $null
    ($out -join ' ').Trim()
}

$todo = @($items | Select-Object -Unique | Where-Object { -not $done.ContainsKey($_) })
Write-Host "$($todo.Count) to test ($($done.Count) already in results.txt). Keys: y n r o s q`n"
$n = 0
foreach ($word in $todo) {
    $n++
    $spoken = Invoke-Speak $word -DryRun
    Write-Host ("[{0}/{1}] {2}" -f $n, $todo.Count, $word) -ForegroundColor Cyan -NoNewline
    Write-Host ("   -> {0}" -f $spoken) -ForegroundColor DarkGray
    Invoke-Speak $word | Out-Null
    while ($true) {
        $k = (Read-Host '  Sounded right?  y=yes  n=no  r=replay  o=hear original (no fix)  s=skip  q=quit').Trim().ToLower()
        switch ($k) {
            'r' { Invoke-Speak $word | Out-Null; continue }
            'o' { Write-Host '  (original, no fixes)' -ForegroundColor DarkGray; Invoke-Speak $word -NoRules | Out-Null; continue }
            'q' { Write-Host "Saved to $results"; exit 0 }
        }
        if ($k -in 'y', 'n', 's') { break }
    }
    $status = @{ y = 'ok'; n = 'BAD'; s = 'skip' }[$k]
    $note = if ($k -eq 'n') { Read-Host '  How should it sound? (optional)' } else { '' }
    $row = "{0}`t{1}`t{2}`t{3}`t{4}`r`n" -f $status, $word, $spoken, $note, (Get-Date -Format 'yyyy-MM-dd HH:mm')
    [IO.File]::AppendAllText($results, $row, [Text.Encoding]::UTF8)
}
Write-Host "`nDone. Results in $results"
