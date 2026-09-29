#!/usr/bin/env bash
#
# obsidian-daily-recap.sh
# Generates an Obsidian "what I did yesterday" note from GitHub activity,
# Outlook calendar events, email, and Teams messages — via a headless
# `claude -p` run.
#
# Once a week (by default on Friday mornings) it additionally writes a team
# meeting prep note that synthesizes the week's daily notes into talking points
# for a non-specialist audience.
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

# --- Weekly team meeting prep -------------------------------------------------
WEEKLY_PREP_ENABLED="${WEEKLY_PREP_ENABLED:-true}"
WEEKLY_PREP_WEEKDAY="${WEEKLY_PREP_WEEKDAY:-5}"      # ISO weekday of the meeting (1=Mon .. 7=Sun)
WEEKLY_PREP_SUBDIR="${WEEKLY_PREP_SUBDIR:-Meeting Prep}"
WEEKLY_PREP_DAYS="${WEEKLY_PREP_DAYS:-7}"            # size of the look-back window, ending on DAY
WEEKLY_PREP_MODEL="${WEEKLY_PREP_MODEL:-$RECAP_MODEL}"
TEAM_CONTEXT="${TEAM_CONTEXT:-The team is mixed and not all members work in the same specialty as ${FULL_NAME}.}"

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

LOG="$STATE_LOG"
mkdir -p "$(dirname "$LOG")"

# Bail out if the vault isn't there (e.g. an encrypted vault that is still
# locked) — otherwise mkdir would write plaintext notes into the bare mountpoint.
if [ ! -d "$VAULT/.obsidian" ]; then
  echo "$(date -Is) ERROR: vault not available at $VAULT — skipping $DAY" | tee -a "$LOG" >&2
  exit 1
fi
mkdir -p "$DIR"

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

# --- Weekly team meeting prep (default: Friday mornings) ----------------------
# The recap covers DAY (= yesterday), so the meeting happens on DAY + 1 day.
# Deriving the meeting day from DAY rather than from "today" keeps the manual
# override testable:  obsidian-daily-recap.sh 2026-09-17  behaves like a Friday run.
MEETING_DAY=$(date -d "$DAY +1 day" +%F)
MEETING_DOW=$(date -d "$MEETING_DAY" +%u)

if [ "$WEEKLY_PREP_ENABLED" = "true" ] && [ "$MEETING_DOW" = "$WEEKLY_PREP_WEEKDAY" ]; then
  WINDOW_START=$(date -d "$DAY -$((WEEKLY_PREP_DAYS - 1)) days" +%F)
  # Month folders like "09 - September"; names hardcoded so the unit's locale doesn't matter.
  MONTH_NAMES=(Januar Februar März April Mai Juni Juli August September Oktober November Dezember)
  PREP_MONTH_NUM=$(date -d "$MEETING_DAY" +%m)
  PREP_MONTH="$PREP_MONTH_NUM - ${MONTH_NAMES[10#$PREP_MONTH_NUM - 1]}"
  PREP_DIR="$VAULT/$WEEKLY_PREP_SUBDIR/$(date -d "$MEETING_DAY" +%Y)/$PREP_MONTH"
  PREP_FILE="$PREP_DIR/$MEETING_DAY - Team Meeting Prep.md"
  mkdir -p "$PREP_DIR"

  # Collect the daily notes covering the window; they are the source material.
  SOURCE_NOTES=""
  MISSING_DAYS=""
  for i in $(seq $((WEEKLY_PREP_DAYS - 1)) -1 0); do
    d=$(date -d "$DAY -$i days" +%F)
    n="$VAULT/$DAILY_NOTES_SUBDIR/$(date -d "$d" +%Y)/$(date -d "$d" +%Y-%m)/$d.md"
    if [ -f "$n" ]; then
      SOURCE_NOTES="${SOURCE_NOTES}  - $n"$'\n'
    else
      MISSING_DAYS="${MISSING_DAYS}${d} "
    fi
  done

  read -r -d '' PREP_PROMPT <<EOF
You are preparing ${FULL_NAME} for a team meeting on ${MEETING_DAY}, by
synthesizing the daily recap notes from ${WINDOW_START} to ${DAY} into talking
points. This runs unattended — be autonomous, do not ask questions, and never
stop to request confirmation.

SOURCE MATERIAL — read these daily notes with the Read tool:
${SOURCE_NOTES}
${MISSING_DAYS:+No daily note exists for: ${MISSING_DAYS}— just skip those days silently; do not mention the gap in the note itself.}
Do NOT call any other tools and do NOT query GitHub, Outlook or Teams. The daily
notes are the only input. If none of them can be read, write the note anyway
with a short line saying there was no source material for the week.

AUDIENCE — this is the single most important thing to get right.
The note is ${FULL_NAME}'s speaking prep for the whole team, not a personal log.
${TEAM_CONTEXT}
So filter hard, for relevance to *other people*:
  - LEAD with work that affects the team: decisions taken or needed, things that
    change how others work, risks, blockers, cross-team dependencies,
    coordination with other people or departments, deadlines and milestones.
  - COMPRESS routine implementation detail. Small GitHub commits, refactors,
    config tweaks, dependency bumps and internal tooling churn are usually NOT
    team-meeting material on their own: roll a week of them up into one line
    naming the project and the outcome ("shipped X; Y is now in review"), or
    leave them out entirely. Never list individual commits.
    This explicitly includes engineering plumbing that only developers feel:
    CI pipelines, test suites and test counts, build and release tooling,
    linting, code coverage, repo or branch hygiene. A test suite going green or
    running in CI for the first time is NOT a heads-up for the team — at most it
    belongs in the low-priority section. The only exception is when such work
    visibly changes something for someone outside development (a release someone
    is waiting on, an outage it caused or prevented) — then say the effect, not
    the machinery.
  - TRANSLATE out of specialist jargon. Assume a listener who does not work in
    the same specialty: say what a thing is for and why it matters before what
    it is called. Spell out an acronym the first time.
  - DROP anything confidential-feeling, purely personal, or that is just noise
    (newsletters, automated notifications, pleasantries).
KEEP EACH BULLET SHORT. One sentence is the target, two is the maximum; if a
bullet needs a semicolon and three clauses, it is doing too much — cut it down or
split it. These are prompts to speak from, not the spoken words: give the hook
and the outcome and let ${FULL_NAME} fill in the detail out loud. Do not pad a
bullet with background that the room either already knows or will ask about.
There is no limit on the NUMBER of bullets — use as many as the week warrants —
but every one of them stays tight. It is fine, good even, for this note to be far
shorter than the daily notes it came from.

OUTPUT
Write a single Obsidian note to EXACTLY this path (use the Write tool):
  ${PREP_FILE}
Use this structure:

---
date: ${MEETING_DAY}
week: ${WINDOW_START} to ${DAY}
tags: [team-meeting, prep, weekly, auto]
---
# Team Meeting Prep — ${MEETING_DAY}

## Talking points
<the things worth saying out loud, most team-relevant first — as many bullets as
the week warrants. One short bullet each, phrased the way it would be opened in
the meeting. A brief sub-bullet of context only where it is genuinely needed.>

## Decisions & input needed
<anything where ${FULL_NAME} needs a decision, a go-ahead, or someone else's
input — with who it is needed from, if that is clear. Or "Nothing open.">

## Heads-up for the team
<things others should simply know: upcoming changes, deadlines, risks, absences,
anything that will land on someone else's plate. Or "Nothing.">

## Also this week (low priority, mention only if asked)
<the compressed routine work, 1-3 bullets max — the detail that is here so
${FULL_NAME} can answer a follow-up, not to be presented.>

Write the file and then stop. Your final message should just confirm the file
was written.
EOF

  {
    echo "------------------------------------------------------------------"
    echo "===== $(date '+%F %T %Z') : ${MEETING_DAY} is a meeting day — generating team meeting prep"
    echo "===== window: ${WINDOW_START}..${DAY}"
    echo "===== target: ${PREP_FILE}"
    [ "$MISSING_DAYS" != "" ] && echo "===== no daily note for: ${MISSING_DAYS}"
    claude -p "$PREP_PROMPT" --model "$WEEKLY_PREP_MODEL" --allowed-tools "Read" "Write"
    prc=$?
    echo ""
    echo "===== claude exit code: ${prc}"
    if [ -f "$PREP_FILE" ]; then
      echo "===== prep note written OK ($(wc -l < "$PREP_FILE") lines)"
    else
      echo "===== WARNING: prep note was NOT created"
    fi
  } >>"$LOG" 2>&1
fi
