# Piper pronunciation list — plan

Date: 2026-12-10

## Problem
The Piper voice (en_US-hfc_female-medium) used by the Stop-hook spoken summaries mispronounces some words:
- "PM" sounds like "PEM": espeak gives the right phonemes (`pˌiːʲˈɛm`) but the voice slurs the reduced first letter.
- Bare "AM" is read as the word "am"; "CLI" as "kly"; tech acronyms/brands (AWS, SQL, ...) are inconsistent.

## Research findings
- Piper (espeak-ng phonemizer) has no user lexicon for English voices. The `rules` phonemizer's lexicon only applies to rules-type voices.
- piper-tts 1.9 supports inline raw phonemes: `[[ piː ˈɛm ]]` (`piper_tts/voice.py`, `_PHONEME_BLOCK_PATTERN`).
- Community practice (Home Assistant + Piper) is text pre-processing: replace words before synthesis.

## Plan
1. `~/.claude/hooks/pronunciations.txt`: user-editable list, one rule per line:
   - `word => replacement`: whole-word, case-sensitive match.
   - `i:word => replacement`: case-insensitive.
   - `re:<regex> => replacement`: .NET regex (may use `$1` groups).
   - Replacement is a respelling (`AWS => A W S`) or raw phonemes (`[[ ... ]]`).
   - `#` comments, blank lines ignored. Rules apply top to bottom.
2. `speak_summary.ps1`: apply the list after markdown cleanup, before length trimming and Piper.
   Rules with `[[ ]]` are skipped when falling back to Windows SAPI.
   Text goes to Piper as UTF-8 (needed for IPA in `[[ ]]`).
3. Seed the list with common English trouble words, IT/tech terms and brands
   (AWS => "A W S", SQL => "sequel", PM/AM after times, CLI, ...), checked against Piper's phonemizer output.
4. Test: `SPEAK_TEXT="..." bash ~/.claude/hooks/speak_summary.sh` speaks a phrase with the list applied.
