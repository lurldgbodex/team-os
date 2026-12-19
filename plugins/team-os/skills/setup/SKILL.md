---
name: setup
description: Post-install check for Team OS. Verifies prerequisites, connectors, rules and the guard hook, then gives a one-minute tour. Safe to re-run.
---

# Team OS setup check

Run these checks and report a short pass/fail list. Fix nothing without asking.

1. **Version**: run `git -C "${CLAUDE_PLUGIN_ROOT}/../.." rev-parse --short HEAD` and report it.
2. **Tools**: check `git`, `gh` (and `gh auth status`), and `jq` are installed.
3. **Connectors**: run `claude mcp list` and report whether GitHub is connected. If it is missing, tell the engineer to open claude.ai/settings/connectors, connect it, then run `/mcp`. The connector is optional: without it the skills fall back to the `gh` CLI. Resolve the tracker: a `Tracker:` line in the repo's `CLAUDE.md` or `AGENTS.md` wins, else `TRACKER=` from `~/.claude/team-os/config.env` (read with `sed -n 's/^TRACKER=//p'`, never source it), else `github`. Outside a repo, skip the repo line. In GitHub mode (the default) do not report Atlassian (Jira) as a problem; the team tracks work in GitHub Issues. In Jira mode report the Atlassian connector status from `claude mcp list` (connected, needs authentication or missing; if not connected, tell the engineer to connect it at claude.ai/settings/connectors, then run `/mcp`) and whether `JIRA_PROJECT` and `JIRA_SITE` are set, from config.env or, inside a repo, its instructions, or "not set".
4. **Rules**: read `~/.claude/settings.json` and confirm the Team OS deny/ask rules are present (`jq '.permissions.deny' ~/.claude/settings.json`). These are only the rules from `${CLAUDE_PLUGIN_ROOT}/policy/rules/*.json`; compare against those files. The hard blocks (force pushes, piped installers, production databases, local deploys, secret files, destructive rm, production clusters) live in the guard hook, not here, so do not report them as missing from settings. Step 6 checks them. Also report the mode: **Enforced** if `managed-settings.d/50-team-os.json` exists in the managed settings directory (`/etc/claude-code` on Linux/WSL, `/Library/Application Support/ClaudeCode` on macOS), and list its rules with `jq '.permissions'` on that file; otherwise **standard**. Managed files are ignored when MDM or claude.ai console policy is also present. Also check attribution. Standard mode: `jq '.attribution' ~/.claude/settings.json` should show `commit` and `pr` both `""`. A different value is the engineer's own choice and kept on purpose, so it is not a failure; it is a failure only if the key is missing or `null`. Enforced mode: run `jq '.attribution'` on the managed `managed-settings.d/50-team-os.json`; anything other than both `""` is a failure, because that value overrides the engineer's own. Report the value you find.
5. **Personal folder**: confirm `~/.claude/team-os/personal/` exists and is a git repo.
6. **Guard hook**: confirm the hard blocks are active.
   - The plugin is enabled: `jq '(.enabledPlugins // {}) | with_entries(select(.key | startswith("team-os@")))' ~/.claude/settings.json` shows a `team-os@…` key set to `true`. An empty `{}` or `false` means it is not enabled here. The plugin can also be enabled in a project's settings, so if it is not enabled here, run this from the project root before reporting a failure. It skips files that do not exist: `for f in .claude/settings.json .claude/settings.local.json; do [ -f "$f" ] && jq -c --arg f "$f" '(.enabledPlugins // {}) | with_entries(select(.key | startswith("team-os@"))) | {($f): .}' "$f"; done; true`. The plugin is enabled if any file shows a `team-os@…` key set to `true`.
   - The hook is registered: `jq -r '.hooks.PreToolUse[] | "\(.matcher) \(.hooks[].command)"' "${CLAUDE_PLUGIN_ROOT}/hooks/hooks.json"` lists `guard.sh` for `Bash|Read|Edit|Write|Grep`, and `test -x "${CLAUDE_PLUGIN_ROOT}/hooks/guard.sh"` passes.
   - The hook blocks: `printf '%s' '{"tool_name":"Read","tool_input":{"file_path":"/tmp/id_rsa"}}' | "${CLAUDE_PLUGIN_ROOT}/hooks/guard.sh" | jq -r '.hookSpecificOutput.permissionDecision // "allowed"'` prints `deny`.
   - Run exactly that test. Do not test with force-push, `curl | sh` or `.env` text in the command: the live guard blocks the test command itself.

   If any check above is not as described (other output, empty output or an error), report the guard hook as **FAILED** and name which check failed: plugin not enabled, hook not registered, `guard.sh` not executable, or no `deny`. Do not fix anything without asking.

Then give the one-minute tour:

- Ask any question about our projects. The `librarian` reads the shared knowledge first.
- `/team-os:create-ticket <description>` drafts a GitHub issue and creates it once you approve.
- `/team-os:design-ui <description or issue>` drafts a UI proposal in Claude Design from the repo's own design tokens and components, and returns the link. `create-ticket` uses it for UI work. The canvas starts private, so share it before sending the link to teammates.
- `/team-os:implement-ticket 42` takes issue #42 to a draft PR that closes it.
- Tickets can live in Jira instead: set `TRACKER=jira` in `~/.claude/team-os/config.env` (the three ticket skills then use the Atlassian connector).
- `/team-os:review-pr 57` reviews pull request #57 and can post the findings as a review.
- `/team-os:address-review 57` works through the review comments on your PR #57: lists them with a proposed action, fixes what you approve one commit per comment, and drafts replies. Nothing is pushed or posted until you say so.
- `/team-os:onboard-repo` drafts a knowledge page for the repo you are in, from what is actually in it, and saves it to your personal notes once you approve. Session start suggests it when no knowledge page lists the repo you are in.
- `/team-os:contribute <note>` proposes one of your personal notes to the shared knowledge: it strips personal and secret content, then opens a draft PR once you approve.
- `/team-os:triage-incident <CI run URL, stack trace or issue>` investigates a failure before anyone fixes it: evidence, a local reproduction, the likely cause with a confidence level, then an optional ticket. It changes no code.
- `/team-os:write-adr <issue>` writes the design doc or ADR a repo requires before code, in the repo's own location and template, with a list of edge cases to test. It commits only after you approve and never pushes.
- `/team-os:release-notes` drafts release notes from the commits since the last tag: grouped by type, breaking changes first, PR and issue links, a suggested version. It writes a changelog or a draft release only after you approve and never tags or publishes.
- `/team-os:routines` lists the read-only routines (PR digest, stale PRs, knowledge freshness) and schedules one with `/schedule` (cloud) or a session-only schedule only after you confirm the routine, time and method.
- `/team-os:stats` shows how often the guard blocked something and how many of your PRs close an issue.
- Dangerous actions (reading `.env`, force pushes, piped installers, `rm -rf ~`, `kubectl` on a prod context) are blocked with a reason.
- `gh pr merge` asks for your confirmation first.
- If Claude edits code and runs no test command afterwards, it is asked once to run the tests or say why not.
- Files Claude edits are formatted with the repo's own `gofmt`, `dart format` or Prettier. Opt a repo out with a `.team-os-no-format` file.
- A prompt with a pasted secret (private key, token, `password=...`) is blocked before it reaches Claude. Add `[allow-secret]` to the prompt for a false alarm.
- The status line shows model, context use and Team OS version.
- To update, run `git pull` in the Team OS folder. Rules and the plugin refresh automatically.
