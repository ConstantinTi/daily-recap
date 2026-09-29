# daily-recap

Automatically generate an Obsidian "what I did yesterday" note every morning,
synthesized from your **GitHub activity**, **Outlook calendar**, **email**, and
**Teams messages** — via a headless [Claude Code](https://claude.com/claude-code)
run scheduled by a systemd user timer.

Each morning at 08:00 the timer runs `claude -p` with a tightly scoped prompt and
tool allowlist. Claude gathers yesterday's activity from three sources and writes
a single, concise markdown note straight into your vault:

```
<vault>/Daily Notes/2026/2026-07/2026-07-21.md
```

## What a note looks like

```markdown
---
date: 2026-07-21
tags: [daily, recap, auto]
---
# 2026-07-21 — Daily Recap

## Summary
- Heavy PR/commit day on elastic-siem (billing rework, AD schedules, SOC 422 fix)
- Compose fix landed on healthcheck
- DAB jour fixe meeting; Elastic renewal email thread

## GitHub
- **elastic-siem** — #412 billing rework (merged), #418 AD schedules (open) …
- **healthcheck** — #77 fix docker-compose healthcheck (merged)

## Meetings
- 10:00–10:30 DAB jour fixe (organizer: …)

## Email
- Elastic renewal thread — replied with revised seat count …
```

## Weekly team meeting prep

On the morning of your team meeting (Friday by default), the script writes one
extra note: a condensed prep sheet for that meeting.

```
<vault>/Meeting Prep/2026/07 - Juli/2026-07-24 - Team Meeting Prep.md
```

It does **not** re-query GitHub, Outlook or Teams. It reads the daily notes from
the last 7 days that are already in your vault and distills them, so it is a
short, cheap second `claude -p` run with only `Read` and `Write` allowed.

The point is filtering rather than summarizing. The prompt tells it to lead with
what affects other people — decisions taken or needed, blockers, cross-team
dependencies, deadlines — to roll a week of small commits and config tweaks into
a single line or drop them, and to translate specialist jargon for listeners who
do not share your specialty. Set `TEAM_CONTEXT` in your config to describe the
mix of roles in the room; that is what the filtering keys off.

```markdown
---
date: 2026-07-24
week: 2026-07-18 to 2026-07-24
tags: [team-meeting, prep, weekly, auto]
---
# Team Meeting Prep — 2026-07-24

## Talking points
- Shipped the new Suricata-based detection to the SOC portal — reviewed and live.
- Chased a client data gap (no logs since the 15th): per-host config, not our
  pipeline — but it makes the case for ingestion-health visibility in the portal.

## Decisions & input needed
- Prioritize the ingestion-visibility feature? Needs scoping buy-in.

## Heads-up for the team
- "Impossible Travel" alerts now route to the client's security contact, not the
  affected user — relevant if you handle these.

## Also this week (low priority, mention only if asked)
- cabin: PR #17 merged (token/codegen wave 1).
```

The window is a rolling 7 days ending on the recapped day — Friday to Thursday
for a Friday meeting — so consecutive meetings leave no gap. Change the meeting
day with `WEEKLY_PREP_WEEKDAY`, or turn the whole thing off with
`WEEKLY_PREP_ENABLED="false"`.

## How it works

| Piece | Role |
|-------|------|
| `bin/obsidian-daily-recap.sh` | Builds the prompt, runs `claude -p` with a strict `--allowed-tools` list, logs the result. Target day defaults to *yesterday*; pass `YYYY-MM-DD` to backfill. On meeting days it then runs the prep pass over the week's notes. |
| `systemd/obsidian-daily-recap.timer` | Fires daily at 08:00 local time. `Persistent=true` catches runs missed while the machine was off. |
| `systemd/obsidian-daily-recap.service` | `oneshot` unit that runs the script (1500s timeout — a meeting day does two passes). |
| `daily-recap.conf` | Your personal settings (vault path, GitHub login, email). Not committed. |

**Data sources**
- **GitHub** — `gh search prs/issues/commits` scoped to the target day (works for any date, unlike the 2-week events feed), optionally enriched with the events API for recent days.
- **Calendar, email & Teams** — the Microsoft 365 MCP tools (`outlook_calendar_search`, `outlook_email_search`, `chat_message_search`, `read_resource`).

> **Teams note:** this covers Teams chat **messages** (`chat_message_search`), not
> phone/call-record logs — Teams call history (`/communications/callRecords`) is not
> exposed by the Microsoft 365 connector. Teams *meetings* generally appear in your
> calendar section already.

The tool allowlist is deliberately narrow — `Bash(gh:*)`, `Read`, `Write`, and the
read-only M365 tools — so an unattended run can't do anything beyond reading
your activity and writing the one note.

## Requirements

- [Claude Code](https://claude.com/claude-code) (`claude` on your `PATH`)
- [GitHub CLI](https://cli.github.com/) (`gh`) authenticated: `gh auth login`
- The **Microsoft 365** MCP server connected in Claude Code (for calendar/email)
- An Obsidian vault (any folder of markdown, really)
- Linux with systemd user services (`systemctl --user`)

## Install

```bash
git clone <this-repo> daily-recap
cd daily-recap
./install.sh
```

`install.sh` copies the script to `~/.local/bin`, installs the systemd units to
`~/.config/systemd/user`, seeds a config at `~/.config/daily-recap/daily-recap.conf`,
and enables the timer.

Then edit your config and test a run:

```bash
$EDITOR ~/.config/daily-recap/daily-recap.conf
obsidian-daily-recap.sh "$(date -d yesterday +%F)"   # one-off test
```

### Configuration

`~/.config/daily-recap/daily-recap.conf` (see `daily-recap.conf.example`):

| Key | Meaning |
|-----|---------|
| `VAULT` | Absolute path to your Obsidian vault |
| `GH_USER` | Your GitHub login |
| `EMAIL` | Your work email |
| `FULL_NAME` | Display name used in the prompt |
| `DAILY_NOTES_SUBDIR` | Folder inside the vault for daily notes (default `Daily Notes`) |
| `STATE_LOG` | Log file path |
| `RECAP_MODEL` | Claude model (default `sonnet`) |
| `WEEKLY_PREP_ENABLED` | Write the weekly meeting prep note (default `true`) |
| `WEEKLY_PREP_WEEKDAY` | ISO weekday of the meeting, 1=Mon … 7=Sun (default `5`, Friday) |
| `WEEKLY_PREP_SUBDIR` | Folder inside the vault for prep notes (default `Meeting Prep`) |
| `WEEKLY_PREP_DAYS` | Look-back window in days, ending on the recapped day (default `7`) |
| `WEEKLY_PREP_MODEL` | Model for the prep pass (defaults to `RECAP_MODEL`) |
| `TEAM_CONTEXT` | Who is in the meeting — drives what the prep note keeps vs. drops |

## Usage

```bash
# Recap yesterday (what the timer does)
obsidian-daily-recap.sh

# Backfill a specific day
obsidian-daily-recap.sh 2026-07-16

# Test the weekly prep: pass the day *before* your meeting day, e.g. a Thursday
obsidian-daily-recap.sh 2026-07-23

# When does it next run?
systemctl --user list-timers obsidian-daily-recap.timer

# Watch the log
tail -f ~/.local/state/obsidian-daily-recap.log

# Run it right now via systemd
systemctl --user start obsidian-daily-recap.service
```

### Token measurement (optional)

```bash
RECAP_OUTPUT_FORMAT=json RECAP_JSON_OUT=/tmp/recap.json \
  obsidian-daily-recap.sh 2026-07-16
```

## Uninstall

```bash
./uninstall.sh   # removes script + units; keeps your config and notes
```

## License

MIT — see [LICENSE](LICENSE).
