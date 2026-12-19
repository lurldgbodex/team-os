# Architecture

## The idea

> The git repository is both the product and the distribution channel.

Engineers clone one repo and run one installer. After that, a `git pull` is the update mechanism for everything: agents, workflows, guardrails and shared knowledge. There is no server, no package registry and no per-engineer configuration to drift.

## Layers

```
┌───────────────────────────────────────────────────────────────┐
│ Engineer's machine                                            │
│                                                               │
│  Claude Code ──loads──▶ plugin "team-os" (from marketplace)   │
│      │                    ├─ agents/    who does the work     │
│      │                    ├─ skills/    repeatable workflows  │
│      │                    ├─ hooks/     automatic behaviour   │
│      │                    └─ knowledge/ what the team knows   │
│      │                                                        │
│      ├─reads─▶ ~/.claude/settings.json   (rules merged in)    │
│      ├─reads─▶ ~/.claude/CLAUDE.md       (behaviour block)    │
│      └─reads─▶ ~/.claude/team-os/personal/  (private notes)   │
│                                                               │
│  Team OS checkout ◀── git pull ◀── shared remote repo         │
│   (this folder IS the marketplace)                            │
└───────────────────────────────────────────────────────────────┘
```

## Components and why each exists

### 1. Marketplace and plugin
`.claude-plugin/marketplace.json` at the repo root declares a marketplace (`teamdata`) with one plugin (`team-os`) whose source is `./plugins/team-os`. Registering the cloned folder as a marketplace lets Claude Code install and update the plugin from local git, with no publishing step.
`plugin.json` is the manifest: name, version, description.

How updates are detected: the `version` in `plugin.json` (kept equal to the one in `marketplace.json` by `bin/hygiene.sh` check 6) is not used to detect updates here. Team OS is registered as a directory marketplace, so Claude Code loads the plugin's files from the checkout at every session start. The docs say a plugin from a local directory marketplace "loads its current source files at every session start, whatever its version string says". See https://code.claude.com/docs/en/plugins/loading.md, sections "Versions and updates" and "In-place and copied plugins" (checked 2026-11-13).
This matches what we saw locally: the stale cache copy `~/.claude/plugins/cache/teamdata/team-os/0.1.0` has only 2 skills, while a session on 2026-11-13 loaded all 5 skills from `plugins/team-os/skills/` in the checkout, with the version unchanged.
`plugin install` still records the plugin and creates a cache entry named by version, but for a directory marketplace Claude Code loads the files from the checkout, not that copy (per the cited docs; the stale 0.1.0 copy shows this).
If Team OS is ever installed from a git or hosted marketplace, Claude Code copies the plugin into a cache named by version. Then the version must be bumped on every plugin change, or removed so it falls back to the commit SHA.

Only `plugin.json` lives inside `.claude-plugin/`. Agents, skills and hooks sit at the plugin root.

### 2. Subagents (`agents/*.md`)
Markdown files with frontmatter (`name`, `description`, `model`, optional `tools`) and a system prompt.
- `librarian` runs on **Haiku**: cheap, read-heavy work.
- `coder` runs on **Sonnet**: writing code.
- `reviewer` runs on **Sonnet**, read-only (tools limited to Read, Grep, Glob, Bash): reviewing diffs.
Pinning a model per agent is a cost and quality control, set once for the whole team.

### 3. Skills (`skills/<name>/SKILL.md`)
Slash-command workflows. Three skills cover the ticket lifecycle on GitHub Issues or Jira: `create-ticket` (idea → issue, approval before creating), `implement-ticket` (issue → docs the repo requires before code, if any → plan → approval → code via `coder` → tests → draft PR that closes the issue → self-review) and `review-pr` (PR + linked issue + the repo's own instructions from the base branch → `reviewer` findings → optional posted review, never approve or request changes unasked). A tracker setting picks the ticket system: `TRACKER=github|jira` in `~/.claude/team-os/config.env` (read with `sed`, never sourced) or a `Tracker:` line in the repo's `CLAUDE.md`/`AGENTS.md`; the default is GitHub. In Jira mode the three skills use the Atlassian connector, keys like `PROJ-123` go in the branch, title and commits, and the Jira issue is never edited. Skills are plain Markdown, so they are reviewed like any other change.

### 4. Hooks (`hooks/hooks.json`)
Hooks run scripts on Claude Code events, so behaviour does not depend on anyone remembering anything.
- **SessionStart** → `session-start.sh` prints `Team OS · <commit>` and warns when the checkout is behind its upstream. Its output joins the session context.
- **PreToolUse** → `guard.sh` receives the pending tool call as JSON on stdin. It returns a `deny` decision with a reason for dangerous commands. It fails *open* if `jq` is missing, so a broken guard never blocks all work.
- **Stop** → `stop-check.sh` reads the session transcript and the subagent transcripts next to it (`<session>/subagents/agent-*.jsonl`, because subagent tool calls are not in the main one). If an Edit or Write changed a non-doc file in the project and no test command ran after the last such edit, it returns `additionalContext` asking Claude to run the tests or say why not. Claude Code then continues the turn without showing a hook error. It stays silent when `stop_hook_active` is true, while a subagent is running, and when that edit was already nudged (it claims each nudge by creating an empty file `~/.claude/team-os/stop-check/<session_id>.<edit id>`, which also keeps simultaneous stops to one nudge; a claim is refreshed each time it is seen again, and files untouched for 7 days are pruned). It knows common test commands plus the repo's own, from a line like ``Test command: `make verify` `` in the root `CLAUDE.md`, else `AGENTS.md`. It fails open. Stop input: https://code.claude.com/docs/en/hooks.
- **PostToolUse** (`Edit|Write`) → `format.sh` formats the file just edited, only when its repo uses that formatter: `gofmt -w` for `.go` with a `go.mod`, `dart format` for `.dart` with a `pubspec.yaml`, otherwise the repo's local `node_modules/.bin/prettier --write --ignore-unknown` when a Prettier config exists (run from the folder that holds `node_modules`, so `.prettierignore` applies). Markers are looked up from the file's folder up to its git root, so the file's own repo decides. A file reached through a symlinked folder is resolved to its real path first, so the repo it really lives in decides. Never a global Prettier or `npx`, so the version matches CI. A `.team-os-no-format` file or ``Format on edit: off`` in the root `CLAUDE.md` (else `AGENTS.md`) turns it off. Success is silent, because Claude Code itself tells Claude that a hook changed the file. A formatter error is sent to Claude as `additionalContext` and never blocks the edit.
- **UserPromptSubmit** → `prompt-scan.sh` reads the prompt before Claude sees it and blocks it, with `suppressOriginalPrompt`, when it holds a private key header, an AWS access key id, a GitHub token, a Slack token (`xox*`, `xoxe`, `xapp`) or webhook URL, or `password=`/`secret=` (also `aws_secret_access_key=`) with a literal value of 12+ characters (not code or a placeholder, see the limits). The built-ins run first; only when they find nothing and `gitleaks` is on `PATH` is it asked, run on stdin from `/` (so a repo's own `.gitleaks.toml` is not used; a relative `GITLEAKS_CONFIG` is resolved against the session folder first) and so nothing is written to disk. The block message names only the kinds found, never any part of the value. A prompt with `[allow-secret]` in it is let through. Nothing is logged. It fails open.

### 5. Policy (`policy/`)
Two kinds of rule, one tiny file each, so every change is a one-file pull request.
- `rules/*.json`: permission rules (`deny` / `ask`) with a mandatory `why` and `owner`.
- `behaviour/*.md`: always-on instructions.

`bin/apply-policy.sh` merges them into the engineer's own files:
- `permissions.deny` / `permissions.ask` in `~/.claude/settings.json`
- `attribution` in `~/.claude/settings.json` (Claude commit/PR attribution off, unless the engineer set their own; in enforced mode the managed value always applies and overrides it)
- one marked block in `~/.claude/CLAUDE.md`
- a ledger `~/.claude/team-os/managed-rules.json` of exactly what was added

Design properties: **additive** (nothing the engineer had is removed), **idempotent** (re-applying changes nothing), **reversible** (the ledger makes removal exact).
**Enforced mode** (opt-in, `install.sh --enforced`) writes one Team OS-owned drop-in, `managed-settings.d/50-team-os.json`, in Claude Code's managed settings directory (`/etc/claude-code` on Linux/WSL, `/Library/Application Support/ClaudeCode` on macOS). It holds the same deny/ask rules and `attribution`, plus the marketplace and `enabledPlugins`, so engineers cannot remove the rules or disable the plugin. The file is the record of what enforced mode added, so removal deletes just that file. It needs admin rights; `refresh.sh` rewrites it when writable and otherwise warns with the command to run. See https://code.claude.com/docs/en/managed-settings.md.

Hooks and permission rules overlap on purpose: permission rules are the simple declarative layer; the guard hook handles patterns permission matching cannot express (piped installers, force flags anywhere in a command).

### 6. Status line (`hooks/statusline.sh`)
Claude Code pipes session JSON to the script on stdin and shows its output. It prints model, context %, optional 5h/7d usage and the version, coloured yellow from 70% and red from 90%. Usage fields are read defensively and only shown if present.

### 7. Knowledge (`knowledge/`)
Shared facts as Markdown. `index.md` says *when to read each file*, so the `librarian` reads the index first and opens only what it needs. Personal notes extend or override the shared bundle.
A repo's own `CLAUDE.md` or `AGENTS.md` beats the team and stack standards on style, tests, structure, tooling and process gates, but never on security, `.env` and production rules, or approval rules; `standards.md` states the rule.

### 8. Personal folder (`~/.claude/team-os/personal/`)
Private to the machine, its own git repo with a pre-commit hook that runs `gitleaks` when installed. Never part of this repo.

### 9. Installer, updater, uninstaller
- `install.sh`: prerequisites → save checkout path → register marketplace → install plugin → `post-merge` hook → personal folder → apply policy → status line.
- `post-merge` hook → `bin/refresh.sh`: so `git pull` refreshes plugin and rules.
- `uninstall.sh`: reverses every step, keeps personal notes, restores a previous status line.

### 10. Routines (`routines/<name>.md`)
Read-only prompts that produce a report on a schedule: `pr-digest`, `stale-prs` and `knowledge-freshness`. Each file has `title`, `description` and `schedule` (a suggested cron) frontmatter, and `/team-os:routines` lists them and sets one up after the engineer confirms the routine, the time and the method. Two methods:
- `/schedule` is a cloud task. It runs with the laptop off, in a clone of a chosen repo, with the GitHub connector. It has no local plugin folder, personal notes or `gh` login, and no guard hook, so read-only is enforced by the prompt only.
- A session schedule (Claude Code's session cron, at a fixed time of day; `/loop` takes intervals instead) runs in the open session with local files and `gh`, and ends with the session and after 30 days.

Each prompt works in both, using `gh` when it is logged in and the GitHub connector otherwise. The defaults (7 days stale, 14 days due soon) are values at the top of each prompt, so a team edits them there.

## Data flow: an update

```
maintainer merges PR ─▶ shared remote
                              │
engineer: git pull ───────────┘
      │
      ▼
post-merge hook ─▶ bin/refresh.sh
      ├─ claude plugin marketplace update teamdata
      ├─ claude plugin update team-os@teamdata
      └─ bin/apply-policy.sh  (re-merge rules, idempotent)
      │
      ▼
next Claude Code session loads the plugin files from the checkout
```

The version people see is the checkout's git commit, shown by `session-start.sh`. It is not the `plugin.json` version.
`refresh.sh` still runs both `claude plugin` commands. For a directory marketplace they do not change which files load (per the docs cited in section 1), but they keep the marketplace listing current and would matter for a copied install (see section 1).

## Data flow: a guarded action

```
Claude decides: run `git push --force`
      │
      ▼
PreToolUse hook ─▶ guard.sh reads JSON on stdin
      │               matches rule ─▶ prints deny + reason
      ▼
Claude Code blocks the call and shows the reason to Claude and the engineer
```

## Decisions and trade-offs

| Decision | Why | Trade-off |
|---|---|---|
| Distribute via git, no server | Zero infrastructure, review via PRs, versions are commits | Engineers must keep the clone and pull |
| Rules merged into user settings | Applies to every project, not only this repo | Must be additive and reversible, hence the ledger |
| One file per rule | Small reviewable PRs, clear ownership | More files |
| Hooks fail open | A broken guard must not stop all work | Guard is a safety net, not a security boundary |
| `jq` for JSON | Ubiquitous, safe atomic edits | One more prerequisite |
| Bash scripts with bats tests | Runs anywhere Claude Code runs, easy to read | Windows needs Git Bash or WSL |
| Enforced mode is opt-in | Pilots need a reversible, per-user setup; regulated teams need rules that stick | Engineers cannot opt out locally, and rule changes need admin rights to re-apply |
| Agents pin models | Predictable cost and quality | Must be revisited as models change |

## Limits and honest caveats

- The guard is **defence in depth, not a sandbox**. A determined user or a cleverly written command can get around pattern matching. Real protection for production still belongs in IAM, CI and network controls.
- Rule 5 (secret reads in the shell) only knows a fixed list of readers: `cat`, `less`, `more`, `head`, `tail`, `grep`, `source`, `awk`, `sed`, `base64`, `xxd`, `od`, `strings`, `bat`, plus `cp` when the secret is the source. Any other program, or `cp -t <dir> .env`, gets around it. This is why secrets belong outside the repo working tree.
- The force-push rule treats only `-C` and `-c` as git options with a separate value, so `git --git-dir x push -f` or a quoted value with spaces (`git -C "my repo" push -f`) gets through. Redirects with no space, such as `cat <.env`, get through rule 5. The other way round, prose in a `-m` message can trip a rule (for example "git push +1"); write long messages to a file and use `-F`.
- The destructive-rm rule only knows `/` and the home directory (`~`, `$HOME`), bare or followed only by `/`, `.` and `*`. Other paths get through: a system directory such as `/usr` or `/home`, a relative path such as `.` or `../..` (so `cd ~ && rm -rf *` is not caught), a path built from a variable such as `$PWD/..`, an escaped `\/`, and other deleting tools such as `find ~ -delete`. The other way round, any `rm` word counts, so `git rm -rf /` or `npm run rm -- -r /` is blocked. The production-cluster rule only sees a context named in the command (`--context`, `--kube-context`, `KUBECONTEXT=`). Switching to a prod context with `kubectl config use-context` / `set current-context` or `kubectx` is blocked, but the guard cannot see a context that was already current before the command, so a bare `kubectl` then gets through, as does `--kubeconfig` / `KUBECONFIG` pointing at a prod file, `--cluster`, an alias such as `k`, or a context in a shell variable. It checks the whole command rather than each part, so that `export KUBECONTEXT=prod; kubectl ...` is caught; the cost is that `docker --context prod ps && kubectl get pods` is blocked too, and so is a context named `non-prod`. Like the other rules, prose outside a PR, issue or commit heredoc body can trip them (for example `echo "..."` or a `-m` message mentioning the command).
- Enforced mode: managed files are ignored by default when a machine also gets MDM or claude.ai console policy (`first-wins`). The file is machine-wide (all users). Behaviour rules stay in the user's `CLAUDE.md`. `allowManagedPermissionRulesOnly` is not set, so engineers keep their own allow rules. The deny/ask rules are a snapshot in the managed file, but the plugin (and so the guard hook) still loads from the engineer's checkout, which the engineer can edit. The sudo step also runs `bin/apply-policy.sh` and `bin/lib.sh` from that checkout as root, so whoever can write the checkout can change what runs as root. The managed file is machine-wide but points at one user's checkout, so other users on the machine may not be able to load the plugin. For enforced machines, keep the checkout in a root-owned folder such as `/opt/team-os` that every user can read. Windows is not supported yet.
- The stop check is a reminder, not proof. It only checks that a test command ran, not that it passed, and a blocked test command still counts. It does not see files changed through Bash (`sed -i`, heredocs) or edits outside the project. Test commands are matched by pattern. The built-in ones cover `make`, Go, Flutter/Dart, JavaScript/TypeScript, Java, `bats` and scripts such as `test.sh`; any other (for example `pytest` or `cargo test`) needs the `Test command:` line. A quoted script path with a variable (`bash "$ROOT/bin/test.sh"`), `bash -c "..."` and anything past the first 8000 characters of a command are not recognised, which costs an extra nudge. Claude Code does not document the transcript line format as stable; if it changes, the check goes silent.
- The format hook formats the whole edited file, not only the changed lines, so in a repo whose files were not already formatted the diff can include unrelated formatting; such a repo can opt out. It does not see files changed through Bash, files outside a git repo, files that are themselves symlinks, or other formatters (`goimports`, Spotless, Biome, ESLint `--fix`). Prettier, and a JavaScript Prettier config (`prettier.config.*`, `.prettierrc.js`), are code from the repo's own `node_modules` and tree, run on every Edit or Write. That is the same code its tests, editor and CI already run, but in an untrusted repo after `npm install`, use `.team-os-no-format`; `gofmt` and `dart format` run no repo code. A hard link to a file outside the repo is formatted like any other file, because it cannot be detected cheaply and portably. A formatter error message can quote the file, and up to 600 bytes of it reach Claude. It has no timeout of its own, beyond the 30 second hook timeout. After a reformat Claude may still try one Edit with the old text first; Claude Code's own note usually makes it read the file again.
- The prompt scan keeps a secret from Claude and the API, not from the disk: Claude Code writes the prompt to the local session transcript (a `queue-operation` line) before any hook runs, so a copy stays there, and the block message says so. `suppressOriginalPrompt` only stops Claude Code from also echoing the prompt in its block message. It is pattern matching only: split, encoded and other kinds of secrets are not caught; `gitleaks` adds more rules when installed (its `generic-api-key` rule is ignored as too noisy). UserPromptSubmit also fires for slash commands, scheduled tasks and messages from subagents or other sessions, so one of those that contains a token-shaped value is blocked too. `[allow-secret]` in a prompt skips the scan; it is for false alarms, not a security boundary. Skipped on purpose: `$VAR`, `${...}`, `$(...)`, calls (digits allowed in names, `$obj->method(`; text after a `(` that is never closed is not a call), identifier chains with no letter-digit mixing (`a.b`, `a[0]`; `a.B1c` is not one, and a variable index such as `db[name]` still blocks), `<...>`, `{{...}}`, `%(...)s`, masks, paths of two or more segments, placeholder words (`your`, `example`, `changeme`...) in a value with no digit or at its start, values made only of letters, `-`, `_` and `.` (so a generated password such as `kXq-PmZr-TvBn-WcYd` is missed), and documented token placeholders (one repeated character, all-zero webhook ids). A `$` plus a plain identifier cannot be told from a shell variable, so it passes. A JWT-shaped value is always blocked. Limits on work: the prompt is scanned in 4096 character windows that overlap by 128, so a key and value longer than that together may be judged on a truncated value; distinct values are judged in batches of 100. There is no cap on matches: 20000 assignments (460 KB) take about 1 s and 20000 different ones about 2 s (hook only, jq 1.7.1; jq 1.6 was also run and was no slower), under the 10 s hook timeout; at most 50 gitleaks rule ids are named. Unquoted YAML or `key: value` forms (for example `password: <value>` with no quotes around the key) are not matched; only `key=value` and quoted `"key": value` are. A key followed by a quote and `]` (`config['password'] = '...'`) and dotted keys (`app.secret.key = ...`) are not matched either.
- Routines are read-only because their prompts say so, nothing more: a cloud run has no guard hook and no local files, so a changed prompt or an injected PR text is not stopped by the guard. A session schedule stops when the session ends and after 30 days. Schedules are personal; there is no shared team schedule.
- Jira mode: the Atlassian connector's tool names are described by purpose in the skills (they could not be verified). It never changes an issue's status, and merging a PR does not close the Jira issue. `/team-os:stats` counts only PRs that close a GitHub issue. A `Tracker:` line in a repo wins over `config.env`.
- A hook cannot switch the session's model. A "model guide" can only advise or ask the engineer to run `/model`.
- Plugin and CLI subcommands (`claude plugin ...`) and hook JSON formats evolve. The installer reports failures and prints the manual `/plugin` command as a fallback. Verify against the current docs when upgrading Claude Code.
- Usage percentages (5h/7d) depend on fields Claude Code provides to the status line. They are shown only when present.

## Extending it

| To add | Do this |
|---|---|
| An agent | `plugins/team-os/agents/<name>.md` with frontmatter and a prompt |
| A workflow | `plugins/team-os/skills/<name>/SKILL.md` |
| A guardrail | One file in `policy/rules/` (and a test in `tests/guard.bats` if it is a hook rule) |
| Knowledge | A file in `knowledge/` plus a row in `index.md` |
| Scheduled routines | A Markdown file in `plugins/team-os/routines/` with `title`, `description` and `schedule` frontmatter (checked by `bin/hygiene.sh`) |

Run `bin/test.sh` before opening a PR.
