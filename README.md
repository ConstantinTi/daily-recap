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

## How it works

| Piece | Role |
|-------|------|
| `bin/obsidian-daily-recap.sh` | Builds the prompt, runs `claude -p` with a strict `--allowed-tools` list, logs the result. Target day defaults to *yesterday*; pass `YYYY-MM-DD` to backfill. |
| `systemd/obsidian-daily-recap.timer` | Fires daily at 08:00 local time. `Persistent=true` catches runs missed while the machine was off. |
| `systemd/obsidian-daily-recap.service` | `oneshot` unit that runs the script (900s timeout). |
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

## Usage

```bash
# Recap yesterday (what the timer does)
obsidian-daily-recap.sh

# Backfill a specific day
obsidian-daily-recap.sh 2026-07-16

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
