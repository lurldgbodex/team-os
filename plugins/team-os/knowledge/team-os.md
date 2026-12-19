# How Team OS works

Team OS is a Claude Code plugin distributed from a git repository.

## Pieces

- **Marketplace** (`.claude-plugin/marketplace.json` at the repo root): lets Claude Code install the plugin from the cloned folder.
- **Plugin** (`plugins/team-os/`): agents, skills, hooks, policy and this knowledge bundle.
- **Agents**: `librarian` (reads knowledge, Haiku) `coder` (implements scoped changes, Sonnet) and `reviewer` (read-only code review, Sonnet).
- **Skills**: `/team-os:create-ticket` (idea to GitHub issue or Jira issue, with a design link for UI work), `/team-os:design-ui <description | issue>` (drafts a UI proposal in Claude Design from the repo's own tokens, rules and components; the canvas starts private), `/team-os:implement-ticket <issue | Jira key>` (issue to draft PR), `/team-os:review-pr <PR>` (code review), `/team-os:address-review [PR]` (work through review comments on your own PR), `/team-os:setup` (post-install check), `/team-os:stats [weeks]` (guard blocks and PRs that close an issue), `/team-os:onboard-repo [path]` (drafts a project knowledge page for a repo), `/team-os:contribute <note>` (proposes a personal note to the shared knowledge as a draft PR), `/team-os:triage-incident <symptom | run URL | issue>` (investigates a failure read-only: reproduction, cause, confidence, then an optional ticket), `/team-os:write-adr <issue | decision>` (writes the design doc or ADR a repo requires before code, committed only after approval), `/team-os:release-notes [from] [to]` (drafts release notes grouped by commit type with PR and issue links and a suggested version; writes a changelog or draft release only after approval) and `/team-os:routines [name]` (lists the routines and schedules one after you confirm the time and method).
- **Routines** (`plugins/team-os/routines/`): read-only prompts (`pr-digest`, `stale-prs`, `knowledge-freshness`) that report and never post or change anything. Run one by hand, or schedule it with `/team-os:routines` (`/schedule` for the cloud, a session schedule for this session only).
- **Hooks**: SessionStart prints the version, warns when behind and suggests `/team-os:onboard-repo` when no knowledge page lists the repo you are in (no network calls); PreToolUse blocks dangerous actions; Stop asks Claude once to run the tests, or say why not, when code was edited and no test command ran afterwards. A repo with an unusual test command can name it in its root `CLAUDE.md` or `AGENTS.md`, for example ``Test command: `make verify` ``. PostToolUse runs the repo's own formatter (`gofmt`, `dart format` or a local Prettier) on each file Claude edits; a repo opts out with a `.team-os-no-format` file or ``Format on edit: off`` in the same files. UserPromptSubmit blocks a prompt that contains a pasted secret (private key, token, `password=...`) before it reaches Claude (built-in checks first, `gitleaks` only if installed and they found nothing, run from `/` so a repo `.gitleaks.toml` is not used, a relative `GITLEAKS_CONFIG` is resolved against the session folder; unquoted `key: value` YAML is not matched; code-like values (calls, `$VAR`, `a.b`; `db[name]` and a letter-digit chain still block) and values of only letters, `-`, `_` and `.` are skipped, so generated passwords like `kXq-PmZr-TvBn-WcYd` are missed); `[allow-secret]` in the prompt skips the check for a false alarm.
- **Status line**: model, context %, optional usage, version.
- **Policy**: one small file per rule, merged into the engineer's own Claude settings, reversible.
- **Audit log**: `~/.claude/team-os/audit.jsonl`, one JSON line per guard block (time, rule, tool, repo, version; never the command or file). Stays on the machine; `/team-os:stats` summarises it.
- **Knowledge pages**: a project page starts with `repos: [owner/repo]` frontmatter so the librarian and session start can match it to a repo.
- **Personal folder**: `~/.claude/team-os/personal/`, private notes, never pushed to the shared repo.

## Updates

`git pull` in the Team OS folder runs a post-merge hook that refreshes the marketplace and plugin, and re-applies policy. New Claude Code sessions use the new version. The version is the checkout's git commit; the `version` in `plugin.json` does not decide updates (see docs/ARCHITECTURE.md in the Team OS repo).

## Removing it

`./uninstall.sh` reverts everything Team OS changed. The personal notes folder is kept.

Last verified: 2026-12-03 by @lurldgbodex
