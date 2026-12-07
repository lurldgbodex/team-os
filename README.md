# Team OS

One install gives every engineer the same Claude Code toolkit: shared subagents, an end-to-end ticket workflow, guardrails that block dangerous actions, a status line, and a curated knowledge bundle. It ships as a Claude Code **plugin** from this git repo, so every merge reaches every machine on the next `git pull`.

> Proof of concept. The structure mirrors a production-grade team toolkit; the content (rules, knowledge, agents) is a starter you replace with your team's own.

## What you get

| Piece | Name | What it does |
|---|---|---|
| Subagent | `team-os:librarian` | Reads the shared knowledge and your personal notes before anyone digs through code (Haiku) |
| Subagent | `team-os:coder` | Writes scoped code following team standards (Sonnet) |
| Subagent | `team-os:reviewer` | Read-only code reviewer: correctness, security, tests, scope (Sonnet) |
| Skill | `/team-os:create-ticket <description>` | Rough idea → GitHub issue with acceptance criteria, created after you approve |
| Skill | `/team-os:implement-ticket 42` | Issue → plan → code → tests → draft PR that closes it → self-review |
| Skill | `/team-os:review-pr 57` | PR + linked issue → findings by severity → optional posted review |
| Skill | `/team-os:address-review [PR]` | Unresolved review threads on your PR → proposed fix, answer or disagree → approved fixes, one commit each → drafted replies; nothing pushed or posted unasked |
| Skill | `/team-os:setup` | Post-install check and one-minute tour. Safe to re-run |
| Skill | `/team-os:onboard-repo [path]` | Reads a repo and drafts a knowledge page and index row for your approval; saves to your personal notes |
| Skill | `/team-os:contribute <note>` | Cleans one of your personal notes, refuses if it holds a secret, and opens a draft PR that adds it to the shared knowledge |
| Skill | `/team-os:triage-incident <symptom \| run URL \| issue>` | Failing CI run, stack trace or bug report → evidence, local reproduction, likely cause with confidence → optional ticket. Changes no code |
| Skill | `/team-os:write-adr <issue \| decision>` | Writes the design doc or ADR a repo requires before code, in the repo's own location and template, with edge cases to test. Commits it only after you approve; never pushes |
| Skill | `/team-os:release-notes [from] [to]` | Drafts release notes from commits: grouped by type, breaking changes first, PR and issue links, suggested semver bump. Writes `CHANGELOG.md` or a draft GitHub release only after you approve; never tags or publishes |
| Skill | `/team-os:routines [name]` | Lists the read-only routines (PR digest, stale PRs, knowledge freshness) and schedules one with `/schedule` (cloud) or a session-only schedule after you confirm the routine, time and method |
| Skill | `/team-os:stats [weeks]` | Guard blocks by rule and week from your local audit log, plus your PRs that close an issue |
| Hook | session start | Prints `Team OS · <version>`, warns when your checkout is behind and suggests `/team-os:onboard-repo` when no knowledge page lists the repo you are in |
| Hook | guard | Blocks force pushes, piped installers, `.env` reads, local deploys, prod DB access, recursive `rm` of `/` or home, `kubectl`/`helm` on prod contexts. Each block is logged locally to `~/.claude/team-os/audit.jsonl` (no command text) |
| Hook | stop check | Asks Claude once to run the tests, or say why not, when it edited code and ran no test command afterwards. Add ``Test command: `make verify` `` to a repo's `CLAUDE.md` or `AGENTS.md` if its test command is not a built-in one (for example `pytest`) |
| Hook | format | Runs the repo's own formatter on each file Claude edits: `gofmt` (with `go.mod`), `dart format` (with `pubspec.yaml`) or the repo's local Prettier (with a Prettier config). Never blocks an edit. Opt out with a `.team-os-no-format` file or ``Format on edit: off`` in the repo's `CLAUDE.md` or `AGENTS.md` |
| Hook | prompt scan | Blocks a prompt that contains a pasted secret (a private key header, an AWS key id, a `ghp_` style GitHub token, a Slack token or webhook URL, or `password=`/`secret=` with a literal value, which includes `aws_secret_access_key=`) before it reaches Claude. Asks `gitleaks` too when installed and the built-in checks found nothing (it runs from `/`, so a repo `.gitleaks.toml` is not used; a relative `GITLEAKS_CONFIG` is resolved against the session folder). Code-like values (`$VAR`, calls such as `sha256(x)` or `$o->get(`, `a.b`, `<...>`, paths, placeholders; `db[name]` and a letter-digit chain like `a.B1c` still block) and values made only of letters, `-`, `_` and `.` are skipped. Add `[allow-secret]` to the prompt for a false alarm |
| Status line | | Model · context % · optional 5h/7d usage · version. Yellow at 70%, red at 90% |
| Policy | `plugins/team-os/policy/` | One small file per rule, merged into your own Claude settings, reversible |
| Routines | `plugins/team-os/routines/` | One Markdown prompt per routine; each only reports and never posts or changes anything |
| Knowledge | `plugins/team-os/knowledge/` | Shared facts, `index.md` first |
| Personal folder | `~/.claude/team-os/personal/` | Private notes, own git repo, secret-scan hook, never pushed here |

## Requirements

- Claude Code (current version) and a Claude seat (log in with `claude`)
- `git`, the GitHub CLI `gh` (logged in), and `jq` (the installer installs `jq` when it can)
- `gitleaks` is optional: it lets the personal folder block commits that contain secrets
- Windows: use Git Bash or WSL for now (a PowerShell installer is on the roadmap)
- **Keep the cloned folder.** It is the plugin marketplace on your machine. `git pull` there is how new versions arrive

## Install

```bash
git clone <this-repo-url> team-os
cd team-os
./install.sh
```

Then exit Claude Code, start it again, and run `/team-os:setup`.

Manual fallback, if the installer cannot call the `claude` CLI: inside Claude Code run `/plugin marketplace add <path-to-this-folder>` then `/plugin install team-os@teamdata`.

Non-interactive: `./install.sh --yes`. Keep your own status line: `./install.sh --status-line keep`.

### Enforced mode

`./install.sh --enforced` also writes the rules and plugin enablement to managed settings that engineers cannot override. It needs admin rights, so it asks for `sudo` for that one step. `./uninstall.sh` removes it. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## After installing

- Ask anything about a project. The `librarian` reads the shared knowledge first.
- `/team-os:create-ticket add FX rate caching` drafts a GitHub issue and creates it once you approve.
- `/team-os:implement-ticket 42` takes issue #42 to a draft pull request that closes it.
- `/team-os:review-pr 57` reviews pull request #57 and can post the findings as a review.
- `/team-os:address-review 57` works through the review comments on your PR #57: fixes what you approve, one commit per comment, and drafts replies.
- `/team-os:onboard-repo` drafts a knowledge page for a repo, from what is actually in it.
- `/team-os:contribute <note>` proposes one of your personal notes to the shared knowledge as a draft pull request.
- `/team-os:triage-incident <CI run URL>` works out why something broke, reproduces it locally and offers to file a ticket, without changing code.
- `/team-os:write-adr 42` drafts the design doc or ADR the repo requires, shows it, and commits it only after you approve.
- `/team-os:release-notes` drafts the changelog since the last tag, suggests the next version, and writes it only after you approve.
- `/team-os:routines` lists the read-only routines and schedules one, such as a weekday PR digest, after you confirm the time and method.
- `/team-os:stats` shows how often the guard blocked something and how many of your PRs close an issue.
- Try asking Claude to read `.env`: the guard blocks it and says why.
- Tickets are GitHub Issues by default. The GitHub connector is optional (connect it at claude.ai/settings/connectors, then run `/mcp`); without it the skills use the `gh` CLI. To use Jira instead, set `TRACKER=jira` (and `JIRA_PROJECT=KEY`) in `~/.claude/team-os/config.env`, or put a `Tracker: jira` line in a repo's `CLAUDE.md`; the skills then use the Atlassian connector. `/team-os:stats` counts only PRs that close a GitHub issue.

## Updating

```bash
./update.sh        # macOS / Linux
```

A plain `git pull` in this folder does the same: the installer adds a `post-merge` hook that refreshes the plugin and rules, so a new rule reaches you without re-running the installer. New Claude Code sessions pick up the new version. The version is the checkout's git commit; the `version` in `plugin.json` does not decide updates (see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)).

## Uninstall

```bash
./uninstall.sh
```

Takes out the plugin, marketplace, rules, hook and status line (restoring yours if you had one). Your personal notes are kept.

## Contributing

- Add or change a rule: one small file under `plugins/team-os/policy/` (JSON with `why` and `owner`, or one Markdown file per behaviour rule).
- Add knowledge: a file in `plugins/team-os/knowledge/` (project pages start with `repos: [owner/repo]` frontmatter) plus one row in `index.md`.
- Before opening a PR: `bin/test.sh` (hygiene check + bats tests). CI (`.github/workflows/ci.yml`) runs the same checks plus shellcheck on every pull request and push to main.
- Architecture and design decisions: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
- Walking the team through it: [docs/DEMO.md](docs/DEMO.md).

## Repo layout

```
install.sh / uninstall.sh / update.sh   thin entry points
.claude-plugin/marketplace.json         the "teamdata" marketplace: one plugin, team-os
plugins/team-os/
  .claude-plugin/plugin.json            plugin manifest
  agents/                               librarian, coder, reviewer
  skills/                               create-ticket, implement-ticket, review-pr, address-review, setup, stats, onboard-repo, contribute, triage-incident, write-adr, release-notes, routines
  hooks/                                hooks.json, session-start.sh, guard.sh, statusline.sh
  routines/                             read-only routine prompts: pr-digest, stale-prs, knowledge-freshness
  knowledge/                            shared knowledge bundle (index.md first)
  policy/                               rules/*.json and behaviour/*.md, one file per rule
bin/                                    lib.sh, apply-policy.sh, refresh.sh, hygiene.sh, test.sh
tests/                                  bats tests for every script
docs/                                   ARCHITECTURE.md, DEMO.md
```
