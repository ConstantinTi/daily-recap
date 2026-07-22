#!/usr/bin/env bash
#
# obsidian-daily-recap.sh
# Generates an Obsidian "what I did yesterday" note from GitHub activity,
# Outlook calendar events, email, and Teams messages — via a headless
# `claude -p` run.
#
# Scheduled by the systemd user timer `obsidian-daily-recap.timer` (08:00 daily).
# Logs to $STATE_LOG (default ~/.local/state/obsidian-daily-recap.log).
#
# Configuration is read from (first found wins):
#   $DAILY_RECAP_CONF
#   $XDG_CONFIG_HOME/daily-recap/daily-recap.conf
#   ~/.config/daily-recap/daily-recap.conf
# See daily-recap.conf.example for the available settings.

set -uo pipefail

export HOME="${HOME:-/home/$(id -un)}"
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
cd "$HOME" || exit 1

# --- Load configuration -------------------------------------------------------
CONF="${DAILY_RECAP_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/daily-recap/daily-recap.conf}"
if [ -f "$CONF" ]; then
  # shellcheck disable=SC1090
  . "$CONF"
else
  echo "ERROR: config not found at $CONF" >&2
  echo "Copy daily-recap.conf.example there and fill it in." >&2
  exit 1
fi

: "${VAULT:?VAULT must be set in $CONF}"
: "${GH_USER:?GH_USER must be set in $CONF}"
: "${EMAIL:?EMAIL must be set in $CONF}"
FULL_NAME="${FULL_NAME:-$GH_USER}"
DAILY_NOTES_SUBDIR="${DAILY_NOTES_SUBDIR:-Daily Notes}"
STATE_LOG="${STATE_LOG:-$HOME/.local/state/obsidian-daily-recap.log}"
RECAP_MODEL="${RECAP_MODEL:-sonnet}"

# --- Target: YESTERDAY, in local time -----------------------------------------
# Allow an override for testing:  obsidian-daily-recap.sh 2026-07-19
if [ "${1:-}" != "" ]; then
  DAY="$1"
else
  DAY=$(date -d "yesterday" +%F)
fi
YEAR=$(date -d "$DAY" +%Y)
MONTH=$(date -d "$DAY" +%Y-%m)
DIR="$VAULT/$DAILY_NOTES_SUBDIR/$YEAR/$MONTH"
FILE="$DIR/$DAY.md"
mkdir -p "$DIR"

LOG="$STATE_LOG"
mkdir -p "$(dirname "$LOG")"

read -r -d '' PROMPT <<EOF
You are generating a personal daily activity recap for ${FULL_NAME}
(GitHub login: ${GH_USER}, email: ${EMAIL}) and saving
it as an Obsidian markdown note. This runs unattended — be autonomous, do not
ask questions, and never stop to request confirmation.

TARGET DAY: ${DAY} (this is the day to recap — treat all "yesterday"/"today"
references relative to this date). Timezone is your local system timezone.

Gather what ${FULL_NAME} did on ${DAY} from three sources. If any source errors or
returns nothing, note that briefly in the relevant section and continue — never
abort the whole run.

1. GITHUB — what ${FULL_NAME} worked on ${DAY}
   Use the GitHub Search API (works for ANY date, unlike the events feed which
   only covers ~2 weeks). Run these and merge the results; all are scoped to
   ${DAY}. Use --json for reliable parsing:
     gh search prs    --involves=${GH_USER} --updated=${DAY}..${DAY} --limit 50 --json number,title,repository,state,url
     gh search prs    --author=${GH_USER}   --created=${DAY}..${DAY} --limit 50 --json number,title,repository,state,url
     gh search issues --involves=${GH_USER} --updated=${DAY}..${DAY} --limit 50 --json number,title,repository,state,url
     gh search commits --author=${GH_USER}  --author-date=${DAY}..${DAY} --limit 50 --json repository,sha,commit
   OPTIONAL enrichment (recent days only): gh api "/users/${GH_USER}/events?per_page=100"
   and keep events dated ${DAY} — this adds push commit messages and comments that
   search does not surface. Older days return nothing here; that is expected.
   Summarize grouped by repository: the tickets (issues/PRs) worked on with
   number + title + state, and commits with their messages. If everything returns
   empty, the day simply had no GitHub activity — say so briefly.

2. MEETINGS (Outlook calendar)
   Use the Microsoft 365 calendar search tool to list calendar events on ${DAY}.
   Summarize each: title, start-end time, and organizer/attendees if notable.

3. EMAIL (Outlook)
   Use the Microsoft 365 email search tool to find mail sent AND received on
   ${DAY} that reflects work done (prioritize Sent Items and substantive
   threads). Summarize the key correspondence in a few bullets — do NOT dump
   every message or newsletters/automated noise. Use read_resource on a message
   URI only if you need its content to summarize a notable thread.

4. TEAMS (Microsoft Teams messages)
   Use the Microsoft 365 Teams chat message search tool (chat_message_search)
   with afterDateTime and beforeDateTime bracketing ${DAY} to find Teams
   activity on that day across 1:1, group, and meeting chats. Note: this covers
   chat MESSAGES, not phone/call-record logs (Teams call history is not exposed
   by this connector). Call get_me if you need to distinguish your own messages
   from others'. Summarize the substantive conversations in a few bullets —
   which people/topics, and any decisions or action items. Skip trivial
   pleasantries and automated notifications. If nothing substantive, say so.

OUTPUT
Write a single Obsidian note to EXACTLY this path (use the Write tool):
  ${FILE}
Use this structure:

---
date: ${DAY}
tags: [daily, recap, auto]
---
# ${DAY} — Daily Recap

## Summary
<3-5 bullet high-level "what I accomplished" overview synthesizing all sources>

## GitHub
<grouped by repo; bullets>

## Meetings
<bullets; or "No calendar events." >

## Email
<bullets of notable correspondence; or "Nothing notable.">

## Teams
<bullets of notable Teams conversations; or "Nothing notable.">

Keep it concise and scannable. Write the file and then stop. Your final message
should just confirm the file was written.
EOF

{
  echo "=================================================================="
  echo "===== $(date '+%F %T %Z') : generating recap for ${DAY}"
  echo "===== target: ${FILE}"
  CLAUDE_ARGS=( -p "$PROMPT" --model "$RECAP_MODEL" )
  # Optional measurement mode: RECAP_OUTPUT_FORMAT=json captures token usage.
  if [ "${RECAP_OUTPUT_FORMAT:-}" != "" ]; then
    CLAUDE_ARGS+=( --output-format "$RECAP_OUTPUT_FORMAT" )
  fi
  CLAUDE_ARGS+=( --allowed-tools
      "Bash(gh:*)" "Read" "Write"
      "mcp__claude_ai_Microsoft_365__outlook_calendar_search"
      "mcp__claude_ai_Microsoft_365__outlook_email_search"
      "mcp__claude_ai_Microsoft_365__chat_message_search"
      "mcp__claude_ai_Microsoft_365__read_resource"
      "mcp__claude_ai_Microsoft_365__get_me" )
  if [ "${RECAP_JSON_OUT:-}" != "" ]; then
    claude "${CLAUDE_ARGS[@]}" > "$RECAP_JSON_OUT"
  else
    claude "${CLAUDE_ARGS[@]}"
  fi
  rc=$?
  echo ""
  echo "===== claude exit code: ${rc}"
  if [ -f "$FILE" ]; then
    echo "===== note written OK ($(wc -l < "$FILE") lines)"
  else
    echo "===== WARNING: note file was NOT created"
  fi
} >>"$LOG" 2>&1
