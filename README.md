# Team OS

Team OS gives every engineer on a team the same [Claude Code](https://code.claude.com/docs) setup: shared subagents, a ticket-to-pull-request workflow, guardrails that block dangerous actions, and a knowledge bundle Claude reads before it digs through code.

It is a Claude Code plugin that ships from this git repository. You clone it, run one installer, and from then on `git pull` brings you new skills, rules and knowledge.

## Contents

- [What it does](#what-it-does)
- [How it works](#how-it-works)
- [Requirements](#requirements)
- [Adopt it for your team](#adopt-it-for-your-team)
- [Install](#install)
- [Your first ticket](#your-first-ticket)
- [Skills](#skills)
- [Agents](#agents)
- [Hooks](#hooks)
- [Policy rules](#policy-rules)
- [Routines](#routines)
- [Knowledge](#knowledge)
- [Status line](#status-line)
- [Configuration](#configuration)
- [Privacy and security](#privacy-and-security)
- [Update](#update)
- [Uninstall](#uninstall)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)
- [Extend and contribute](#extend-and-contribute)
- [Repository layout](#repository-layout)
- [Licence](#licence)

## What it does

| You want to | Team OS gives you |
|---|---|
| Turn an idea into finished work | [Skills](#skills) that write the ticket, implement it, open a draft pull request, review it and work through review comments |
| Stop costly mistakes | A [guard hook](#guard) that blocks force pushes, `.env` reads, local deploys and more, plus [rules](#policy-rules) that make Claude ask before it pushes or merges |
| Keep secrets out of prompts | A [prompt scan](#prompt-scan) that blocks a pasted key or token before it reaches Claude |
| Get answers that fit your team | A [knowledge bundle](#knowledge) of standards and project pages, read by the `librarian` agent |
| Work out why something broke | [`triage-incident`](#triage-incident), which investigates and reproduces a failure without changing code |
| Keep everyone on the same version | One repository, updated with `git pull` |

Skills stop for your approval before they create, commit to, push or post anything that matters. The [Skills](#skills) section says exactly where each one stops.

## How it works

```
shared repository ──git pull──▶ your Team OS folder ──loads──▶ Claude Code
                                  │                             agents, skills, hooks, knowledge
                                  └──merges rules──▶ ~/.claude/settings.json and ~/.claude/CLAUDE.md
```

- **The cloned folder is the plugin.** Claude Code loads the files from it at the start of every session, so keep the folder where you installed it.
- **Your settings stay yours.** The installer adds Team OS rules to your own Claude settings and records what it added, so uninstalling removes only that.
- **It applies everywhere.** Once installed, Team OS works in every repository you open with Claude Code.
- **There is no server.** Versions are git commits and changes are pull requests.

For design decisions, data flows and known limits, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). You don't need it to use Team OS.

## Requirements

| Tool | Needed? | Notes |
|---|---|---|
| [Claude Code](https://code.claude.com/docs) | Required | A current version, logged in (run `claude` once) |
| `git` | Required | |
| `jq` | Required | The installer tries Homebrew, `apt-get` or `dnf` if it is missing |
| [GitHub CLI](https://cli.github.com) (`gh`) | Needed for the ticket and pull request skills | Log in with `gh auth login` |
| [`gitleaks`](https://github.com/gitleaks/gitleaks) | Optional | Adds more secret checks to the prompt scan, and blocks commits with secrets in your personal notes |
| GitHub connector | Optional | Connect it at claude.ai/settings/connectors, then run `/mcp`. Without it the skills use `gh` |

| Platform | Support |
|---|---|
| macOS, Linux | Supported |
| Windows | Use WSL or Git Bash. In Git Bash, install `jq` yourself. [Enforced mode](#enforced-mode) is not supported on Windows |

Tickets are GitHub Issues by default, and the workflow skills expect your code to be on GitHub. To track tickets in Jira instead, set `TRACKER=jira` (and `JIRA_PROJECT=KEY`) in `~/.claude/team-os/config.env`, or use the [per-repository settings](#per-repository-settings). The ticket skills then use the Atlassian connector. `/team-os:stats` counts only pull requests that close a GitHub issue.

## Adopt it for your team

**Just trying it out?** Skip to [Install](#install) and clone this repository directly.

**Rolling it out to a team?** Make your own copy first. Everyone who installs Team OS follows the repository they cloned: its rules and knowledge reach their machine on every `git pull`. Your own copy puts you in control of that.

### 1. Create your copy

Use a **private** copy if your knowledge pages will describe internal systems. A GitHub fork of a public repository is always public, so create a separate repository instead:

```bash
git clone https://github.com/lurldgbodex/team-os.git
cd team-os
git remote rename origin upstream
gh repo create <your-org>/team-os --private --source=. --remote=origin
git push -u origin main
```

If a public copy is fine, a normal fork works too: `gh repo fork lurldgbodex/team-os --clone`.

### 2. Make it yours

The rules and knowledge in this repository are a starting point. Review these before your team installs:

| What | Where | What to do |
|---|---|---|
| Engineering standards | `plugins/team-os/knowledge/standards.md` | Replace with your team's own |
| Stack standards | `plugins/team-os/knowledge/standards-<stack>.md` | Edit the ones you use. Delete the others and their rows in `index.md` |
| Project pages | `plugins/team-os/knowledge/` | Add one per project. Use `example-service.md` as the model, or let [`onboard-repo`](#onboard-repo) draft it |
| Page owners | The `Last verified:` line of each page | Put your own owner and date once you have checked the page |
| Permission rules | `plugins/team-os/policy/rules/` | Add, edit or delete. Set `owner` to a real team |
| Behaviour rules | `plugins/team-os/policy/behaviour/` | Add, edit or delete |
| Hard blocks | `plugins/team-os/hooks/guard.sh` | Change only if a block doesn't fit how you work, and update `tests/guard.bats` with it |

Run `bin/test.sh` before you commit. Some tests use the starter rules as examples: if you delete `deny-cdk-deploy`, for instance, update the tests in `tests/policy.bats` that name it.

Then push, and send your team your repository's URL and the [Install](#install) steps.

### 3. Pull in upstream changes

When you want improvements from this repository, one maintainer merges them into your copy through a pull request:

```bash
git fetch upstream
git switch -c chore/sync-upstream
git merge upstream/main      # keep your own rules and knowledge where they conflict
bin/test.sh
git push -u origin chore/sync-upstream
```

If you used `gh repo fork --clone`, the `upstream` remote is already set up.

## Install

```bash
git clone https://github.com/lurldgbodex/team-os.git   # or your team's copy
cd team-os
./install.sh
```

Then:

1. Exit Claude Code completely and start it again.
2. Check that the session starts with `Team OS · <version>`.
3. Run `/team-os:setup`. It checks your tools, rules and guard hook, then gives a one-minute tour.

To see the guard work, ask Claude to *"read the .env file in this folder"*. It is blocked with a reason, even if the file doesn't exist.

### Installer options

| Option | What it does |
|---|---|
| `--yes`, `-y` | Accepts the defaults without asking. Keeps your status line if you have one |
| `--status-line team` | Uses the Team OS [status line](#status-line). Your old one comes back when you uninstall |
| `--status-line keep` | Keeps the status line you have |
| `--enforced` | Also writes the rules to managed settings. See [Enforced mode](#enforced-mode) |
| `--help`, `-h` | Shows the options and what the installer does |

### What it changes on your machine

| Location | Change |
|---|---|
| `~/.claude/settings.json` | Adds the [permission rules](#permission-rules) and, if you choose it, the status line. Rules you already had are kept |
| `~/.claude/CLAUDE.md` | Adds one marked block with the [behaviour rules](#behaviour-rules). The rest of the file is kept |
| Claude Code plugins | Registers this folder as the `teamdata` marketplace and installs the `team-os` plugin from it |
| `.git/hooks/post-merge` in this folder | Refreshes Team OS after every `git pull`. An existing hook of yours is not overwritten |
| `~/.claude/team-os/` | Team OS's own folder: settings (`config.env`), the record of added rules (`managed-rules.json`), `install.log` and your [personal notes](#personal-notes). The hooks later add `audit.jsonl` and `stop-check/` |
| Managed settings | Only with `--enforced`: one file, `managed-settings.d/50-team-os.json` |

### Install the plugin by hand

If the installer reports that it could not register the marketplace or install the plugin, run these inside Claude Code and restart it:

```
/plugin marketplace add <path-to-this-folder>
/plugin install team-os@teamdata
```

### Enforced mode

By default an engineer can remove a rule or turn the plugin off. To prevent that, install with:

```bash
./install.sh --enforced
```

This also writes the permission rules and the plugin setting to Claude Code's [managed settings](https://code.claude.com/docs/en/managed-settings.md), which users cannot override. The folder is `/etc/claude-code` on Linux and WSL, and `/Library/Application Support/ClaudeCode` on macOS. The installer uses `sudo` for this step only.

Before you use it:

- It applies to **every user on the machine**, but it points at one Team OS folder. Keep that folder somewhere everyone can read and only an administrator can change, such as `/opt/team-os`.
- When rules change, `git pull` cannot update the managed file without admin rights. It prints the command to run instead.
- Behaviour rules still live in each user's `CLAUDE.md`, so they are not enforced.
- The managed file is ignored by default if the machine also gets Claude Code policy from MDM or the claude.ai admin console.

## Your first ticket

This takes a small change from idea to reviewed pull request. Use a repository on GitHub with Issues turned on, and start Claude Code in it.

**1. Write the ticket**

```
/team-os:create-ticket add a --json flag to the export command
```

Claude checks for duplicates, reads the relevant code, and shows a draft with a problem, proposed change, acceptance criteria and test notes. Ask for edits or approve it. It then creates the issue and gives you its number, for example #42.

**2. Implement it**

```
/team-os:implement-ticket 42
```

Claude creates a branch and shows a plan. Once you approve the plan, it writes the code and tests, runs them, and opens a **draft** pull request that closes #42. Claude Code asks before it pushes. It then reviews its own work and fixes what it finds.

**3. Review it**

Read the diff yourself: you are accountable for it. For a second opinion on this or anyone else's pull request:

```
/team-os:review-pr 57
```

You get findings ranked as blocker, should fix or nit. Nothing is posted to GitHub unless you say so.

**4. Address the feedback**

When a teammate has commented on your pull request:

```
/team-os:address-review 57
```

Claude lists each open comment with a proposed action: fix, answer or disagree. It fixes the ones you approve, one commit per comment, and drafts the replies.

**5. Merge.** Mark the pull request ready and merge it as your team normally does. Team OS never merges on its own.

## Skills

A skill is a workflow you start by typing its name in Claude Code. `<...>` is required and `[...]` is optional.

| Skill | Use it to |
|---|---|
| [`/team-os:create-ticket`](#create-ticket) | Turn a description into a GitHub issue |
| [`/team-os:design-ui`](#design-ui) | Draft a UI proposal in Claude Design |
| [`/team-os:implement-ticket`](#implement-ticket) | Take an issue to a draft pull request |
| [`/team-os:review-pr`](#review-pr) | Review a pull request |
| [`/team-os:address-review`](#address-review) | Work through review comments on your pull request |
| [`/team-os:triage-incident`](#triage-incident) | Find out why something broke |
| [`/team-os:write-adr`](#write-adr) | Write a design doc or decision record |
| [`/team-os:release-notes`](#release-notes) | Draft release notes and suggest a version |
| [`/team-os:onboard-repo`](#onboard-repo) | Draft a knowledge page for a repository |
| [`/team-os:contribute`](#contribute) | Share a personal note with the team |
| [`/team-os:routines`](#routines-skill) | Schedule a recurring report |
| [`/team-os:stats`](#stats) | See what the guard has blocked |
| [`/team-os:setup`](#setup) | Check your installation |

### create-ticket

Turns a rough description into a GitHub issue with a problem, proposed change, acceptance criteria, scope and test notes. It looks for duplicates first, reads the code so the ticket names real files, and suggests splitting work that is too big for one pull request.

If the work changes what users see, it also drafts a design with [`design-ui`](#design-ui) and puts the link in the issue. It creates that private canvas without asking first, unless the screen already has a design. Say "no design" to skip it.

```
/team-os:create-ticket add FX rate caching
```

**Asks you before:** creating the issue, and generating a new design when the screen already has one.

### design-ui

Drafts a screen as a design canvas in Claude Design and gives you the link. It follows the repository's own design tokens, rules and components, covers the empty, loading and error states that apply, and lists its assumptions. The design is a proposal: it never replaces the repository's source of truth, and the skill never edits your code or the issue.

```
/team-os:design-ui a settings screen with notification preferences
/team-os:design-ui 42
```

It needs a Claude account with Claude Design. The canvas starts private, so share it before you send the link to teammates.

**Asks you before:** generating a new design when the screen already has one.

### implement-ticket

Takes an issue to a draft pull request: reads it, plans, writes the code and tests with the `coder` agent, runs the test suite, opens the pull request with `Closes #<issue>`, and reviews the result. If the repository requires a design doc before code, it writes that first with `write-adr`.

```
/team-os:implement-ticket 42
/team-os:implement-ticket https://github.com/acme/api/issues/42
```

**Asks you before:** starting if uncommitted changes are in the way, choosing a base branch that isn't obvious, committing a design doc, writing code (you approve the plan), and pushing.

### review-pr

Reviews a pull request against its linked issue and your standards: does it do what was asked, is it correct and secure, is it tested, does it stay in scope. Without a number it reviews the current branch.

```
/team-os:review-pr 57
/team-os:review-pr
```

**Asks you before:** posting findings to GitHub. It posts them as comments, and never approves or requests changes unless you ask for exactly that.

### address-review

Works through the unresolved review comments on your own pull request. It proposes to fix, answer or disagree with each one, then fixes what you approve with one commit per comment, runs the tests and drafts the replies. Without a number it uses the current branch's pull request.

```
/team-os:address-review 57
```

**Asks you before:** changing code, pushing, and posting replies. It never resolves threads or re-requests review unless you ask.

### triage-incident

Investigates a failure without fixing it. It gathers evidence, tries to reproduce the problem in a temporary copy of the code, and reports the symptom, reproduction, likely cause, confidence and suggested fix. It doesn't edit your working files, and it removes secrets from its findings.

```
/team-os:triage-incident https://github.com/acme/api/actions/runs/123456789
/team-os:triage-incident 42
/team-os:triage-incident TypeError: cannot read properties of undefined (reading 'rate')
```

Run it inside a clone of the affected repository, otherwise it cannot reproduce the failure.

**Asks you before:** running code written by someone else that isn't on the default branch, and filing a ticket.

### write-adr

Writes a design doc or architecture decision record (ADR), with the options considered and a numbered list of edge cases to test. It uses the repository's own location and template. If there is none, it suggests `docs/adr/NNNN-<title>.md`.

```
/team-os:write-adr 42
/team-os:write-adr use Postgres advisory locks for the nightly job
```

**Asks you before:** writing and committing the document. It records your approval in the document and never pushes.

### release-notes

Drafts release notes from the commits between two points: grouped by type, breaking changes first, with links to pull requests and the issues they closed. It also suggests the next version number and says why. By default it covers everything since the last version tag.

```
/team-os:release-notes
/team-os:release-notes v1.2.0
/team-os:release-notes v1.2.0 v1.3.0
```

It works best when commits or pull request titles follow [Conventional Commits](https://www.conventionalcommits.org).

**Asks you before:** updating `CHANGELOG.md` or creating a draft GitHub release. It never creates a tag or publishes a release unless you ask for exactly that.

### onboard-repo

Reads a repository and drafts a [knowledge page](#knowledge) for it: what it is, how it fits together, how to run and test it. Anything it can't confirm is marked "unverified". If a page for the repository already exists, it proposes an update instead. Without a path it uses the current folder.

```
/team-os:onboard-repo
/team-os:onboard-repo ~/code/billing-api
```

**Asks you before:** saving the page, which goes to your personal notes. Use `contribute` to share it.

### contribute

Turns one of your [personal notes](#personal-notes) into a draft pull request to the shared knowledge. It scans the note for secrets and stops if it finds one, then removes personal details. It works in a temporary copy, so your Team OS folder doesn't change.

```
/team-os:contribute projects/billing-api.md
/team-os:contribute database migrations
```

**Asks you before:** every change: the cleaned text, the branch, the commit, and the pull request. Your original note is never edited.

### Routines skill

`/team-os:routines` lists the available [routines](#routines) and schedules one for you.

```
/team-os:routines
/team-os:routines pr-digest
```

**Asks you before:** creating a schedule. You confirm the routine, the time and the method.

### stats

Shows how often the guard blocked something, by rule, week and repository, and which of your pull requests in the current repository close an issue. It covers 8 weeks unless you give a number. It only reads.

```
/team-os:stats
/team-os:stats 4
```

### setup

Checks your tools, GitHub connection, rules, personal folder and guard hook, then gives a short tour. Run it after installing or whenever something seems wrong. It fixes nothing without asking.

```
/team-os:setup
```

## Agents

Agents are assistants with one job. Claude and the skills hand work to them, and you can ask for one by name, for example *"ask the librarian how we name branches"*.

| Agent | Job | Model | Can it change files? |
|---|---|---|---|
| `team-os:librarian` | Answers questions from the shared knowledge and your personal notes, and names its sources. Says so when a page is out of date or doesn't cover the question | Haiku | Only your personal notes, when you ask it to remember something |
| `team-os:coder` | Writes one well-defined piece of code with tests, following your standards | Sonnet | Yes |
| `team-os:reviewer` | Reviews a diff against the acceptance criteria and standards | Sonnet | No |

The model is set in each agent's file in `plugins/team-os/agents/`.

**When instructions conflict:** a repository's own `CLAUDE.md` or `AGENTS.md` wins over the team standards on style, tests, structure, tooling and process. It never overrides the rules on security, secrets, production access or approvals.

## Hooks

Hooks run automatically, so nobody has to remember them. If a hook itself fails, it lets the work continue.

| Hook | When it runs | What it does |
|---|---|---|
| [Session start](#session-start) | A session opens | Shows the version and whether you are behind |
| [Prompt scan](#prompt-scan) | You send a prompt | Blocks prompts that contain a secret |
| [Guard](#guard) | Before Claude uses a tool | Blocks dangerous actions |
| [Format](#format-on-edit) | After Claude edits a file | Runs the repository's own formatter |
| [Stop check](#stop-check) | Claude finishes | Reminds Claude to run the tests |

### Session start

Prints `Team OS · <version>`, where the version is the commit your Team OS folder is on. It tells you when that folder is behind its remote, based on the last time you fetched. It also suggests `/team-os:onboard-repo` in GitHub repositories that no knowledge page covers.

### Prompt scan

Stops a prompt before it reaches Claude if it contains:

- a private key
- an AWS access key ID
- a GitHub token
- a Slack token or webhook URL
- `password=`, `secret=` or `aws_secret_access_key=` followed by a real-looking value of 12 or more characters

If `gitleaks` is installed, it checks for more kinds. The message says what kind of secret was found, never its value.

For a false alarm, add `[allow-secret]` anywhere in the prompt. If the secret was real, replace it with a placeholder and consider rotating it: a copy may remain in Claude Code's session transcript on your machine.

### Guard

Blocks these actions and tells Claude why:

| # | Rule | Blocks |
|---|---|---|
| 1 | `no-force-push` | `git push` with `--force`, `-f`, `--force-with-lease` or a `+branch` |
| 2 | `no-piped-installers` | Piping a download into a shell, such as `curl ... \| sh` |
| 3 | `no-prod-db` | `psql`, `pg_dump` or `mysql` commands that mention `prod` |
| 4 | `no-local-deploy` | `cdk`, `terraform` or `pulumi` with `deploy`, `apply` or `up` |
| 5 | `no-secret-files` | Reading, searching or editing `.env`, `.env.*`, `*.pem`, `id_rsa`, `id_ed25519` and `credentials` files. `.env.example` is allowed |
| 6 | `no-destructive-rm` | Recursive `rm` of `/` or your home folder |
| 7 | `no-prod-cluster` | `kubectl`, `kubectx` or `helm` with a production context |

There is no override phrase. If you really need a blocked action, run it yourself in your own terminal. Each block is recorded in a [local log](#privacy-and-security).

### Format on edit

Formats each file Claude edits with the formatter the repository already uses:

| Files | Formatter | Runs when |
|---|---|---|
| `.go` | `gofmt` | There is a `go.mod` |
| `.dart` | `dart format` | There is a `pubspec.yaml` |
| Others | Prettier | There is a Prettier config and Prettier is installed in the repository's `node_modules` |

It formats the whole file, so the first edit to an unformatted file can produce a larger diff. You can [turn it off](#per-repository-settings) for a repository.

### Stop check

If Claude edited code and ran no tests afterwards, it is asked once to run them or say why not. Changes to documentation files don't count.

It recognises common commands: `make test` and `make ci`; `npm`, `pnpm`, `yarn` and `bun` tests; Jest, Vitest, Go, Flutter, Dart, Maven, Gradle and Bats; and scripts such as `test.sh`. For anything else, including `pytest` and `cargo test`, [name your test command](#per-repository-settings).

It checks that tests were run, not that they passed.

## Policy rules

Policy rules are small files that the installer merges into your own Claude settings. Run `bin/apply-policy.sh --list` in the Team OS folder to see the current set.

### Permission rules

`deny` always blocks the action. `ask` makes Claude Code ask you first.

| Rule | Type | Applies to | Why |
|---|---|---|---|
| `deny-read-env` | deny | Reading `.env` | Environment files hold secrets |
| `deny-cdk-deploy` | deny | `cdk deploy` | Deploys run in CI with review |
| `ask-git-push` | ask | `git push` | Pushing publishes your work |
| `ask-gh-pr-merge` | ask | `gh pr merge` | Merging changes the shared branch |
| `ask-git-reset-hard` | ask | `git reset --hard` | It discards uncommitted work |

Some overlap with the guard on purpose. Permission rules are simple and visible in your settings. The guard catches patterns they can't express.

### Behaviour rules

These are standing instructions for Claude:

| Rule | Tells Claude to |
|---|---|
| `ask-when-in-doubt` | Ask one short question when a request is ambiguous or a wrong guess would be costly |
| `confirm-base-branch` | Confirm the base branch before branching or opening a pull request, unless it is obvious |
| `conventional-commits` | Write commit messages as `type(scope): summary` |
| `stay-in-scope` | Change only what the task needs, and mention anything else at the end |

To change a rule for everyone, edit its file and open a pull request. See [Extend and contribute](#extend-and-contribute).

## Routines

A routine is a report you can run on a schedule. Routines only report. They never post, comment or change anything.

| Routine | Reports | Suggested time |
|---|---|---|
| `pr-digest` | Pull requests waiting for your review, and your own that need action | Weekdays, 08:52 |
| `stale-prs` | Open pull requests in one repository with no activity for 7 days, who each one is waiting on, and a nudge you could send | Mondays, 09:07 |
| `knowledge-freshness` | Knowledge pages that are overdue for a check, or will be within 14 days | Mondays, 09:23 |

Set one up with `/team-os:routines`. You choose how it runs:

| | Cloud (`/schedule`) | This session |
|---|---|---|
| Runs when your laptop is off | Yes | No |
| Lasts | Until you remove it | Until the session ends, 30 days at most |
| Reaches GitHub through | The GitHub connector | Your local `gh` login |
| Sees your local files | No | Yes |
| Protected by the guard | No | Yes |

To run one now, ask for it: *"run the pr-digest routine once"*. The time limits above are set at the top of each file in `plugins/team-os/routines/`.

## Knowledge

The knowledge bundle is a folder of short Markdown pages, `plugins/team-os/knowledge/`. Ask Claude a question about your projects or standards, and the `librarian` answers from these pages and names the ones it used.

| Page | Covers |
|---|---|
| `index.md` | What each page is for. Read first |
| `standards.md` | Code, tests, git, pull requests and security, for every repository |
| `standards-go.md`, `standards-java.md`, `standards-typescript.md`, `standards-flutter.md` | Extra rules for one stack |
| `team-os.md` | How Team OS itself works |
| `example-service.md` | A template for a project page |

The quickest way to add a project page:

1. Run `/team-os:onboard-repo` in the project. It saves a draft to your personal notes.
2. Check the facts and fill in anything marked "unverified".
3. Run `/team-os:contribute` to open a draft pull request.

Once merged, everyone gets the page on their next `git pull`.

Each page has a `Last verified: YYYY-MM-DD by <owner>` line. `bin/hygiene.sh` warns about pages not checked for 90 days, and the librarian tells you when it relies on one.

### Personal notes

`~/.claude/team-os/personal/` is your private folder. Ask the librarian to remember something and it goes here, and `onboard-repo` saves its drafts here. Your notes extend or override the shared pages, for you only.

The folder is its own git repository and Team OS never pushes it. If you want a backup, push it to a **private** repository. Its commit hook blocks secrets if `gitleaks` is installed.

## Status line

```
Opus · ctx 42% · 5h 18% · 7d 35% · Team OS c1193ed
```

It shows the model, how full the context window is, your 5-hour and 7-day usage when Claude Code provides it, and the Team OS version. Percentages turn yellow at 70% and red at 90%.

To switch, run `./install.sh --status-line team`. To go back to your own, edit `statusLine` in `~/.claude/settings.json`.

## Configuration

### Per-repository settings

Add these to `CLAUDE.md` at the root of a project, or to `AGENTS.md` if it has no `CLAUDE.md`:

| Line | Effect |
|---|---|
| ``Test command: `pytest` `` | Tells the [stop check](#stop-check) which command runs your tests. The backticks are required |
| `Format on edit: off` | Turns off [formatting](#format-on-edit) |
| `Tracker: jira` or `Tracker: github` | Where this repository's tickets live. It wins over `TRACKER` in `config.env` |
| `Jira project: KEY` | The Jira project to use when the tracker is Jira |

An empty `.team-os-no-format` file at the root also turns off formatting.

### In a prompt

| Text | Effect |
|---|---|
| `[allow-secret]` | Skips the [prompt scan](#prompt-scan) for that prompt |

### Environment variables

Most people never need these.

| Variable | Effect | Default |
|---|---|---|
| `TEAM_OS_STALE_DAYS` | Days before `bin/hygiene.sh` and the `knowledge-freshness` routine call a page out of date | `90` |
| `TEAM_OS_MANAGED_DIR` | Where [enforced mode](#enforced-mode) writes its file | Claude Code's managed settings folder |
| `TEAM_OS_SKIP_CLAUDE` | Set to `1` to make the scripts skip every `claude` command. Used for testing | `0` |
| `GITLEAKS_CONFIG` | Your own `gitleaks` config for the prompt scan. A project's `.gitleaks.toml` is not used | None |

## Privacy and security

**Team OS has no telemetry.** It runs no server and sends no usage data. Network access comes from Claude Code itself, from `git`, and from the skills when they use GitHub for you.

Everything it stores is in `~/.claude/team-os/`:

| File | Contains |
|---|---|
| `audit.jsonl` | One line per guard block: time, rule, tool, repository name and Team OS version. Never the command or the file |
| `install.log` | What the installer and updates did |
| `config.env`, `managed-rules.json` | Where Team OS is installed and what it added to your settings |
| `stop-check/` | Empty marker files, removed after 7 days |
| `personal/` | Your notes |

**The guard is a safety net, not a security boundary.** It matches patterns in commands, so an unusual command can get past it, and it lets work continue if something goes wrong, such as `jq` missing. Keep real protection in access controls, branch protection, CI and network rules. The exact gaps are listed in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#limits-and-honest-caveats).

**Review your Team OS repository like production code.** Whoever can merge to it can change the scripts and instructions that run on every engineer's machine.

## Update

In your Team OS folder:

```bash
git pull
```

This refreshes the plugin and rules. `./update.sh` does the same and works even without the `post-merge` hook. Start a new Claude Code session to use the new version.

Stay on the `main` branch: Claude Code loads whatever branch the folder is on.

## Uninstall

```bash
./uninstall.sh
```

Run it **before** you move or delete the folder.

| Removed | Kept |
|---|---|
| The plugin and marketplace | Your personal notes |
| The rules Team OS added, including enforced ones (this asks for `sudo`) | Rules and instructions you had before |
| The Team OS status line (your previous one is restored) | `audit.jsonl`, `install.log` and `stop-check/` |
| The `post-merge` hook | The cloned folder |

To remove everything, delete `~/.claude/team-os/` and the cloned folder afterwards. This also deletes your personal notes.

## Troubleshooting

Start with `/team-os:setup`. It checks most of what is below. `~/.claude/team-os/install.log` has the details of failed installs and updates.

| Problem | What to do |
|---|---|
| `/team-os:` skills don't appear | Exit Claude Code completely and restart. Run `/plugin` and check that `team-os` is installed and enabled. If not, [install it by hand](#install-the-plugin-by-hand) |
| The installer could not register the marketplace or install the plugin | Update Claude Code, then [install it by hand](#install-the-plugin-by-hand) |
| The guard or another hook doesn't run | Run `/hooks` to see whether it is loaded, check that `jq` is installed, and restart the session |
| "gh is installed but not logged in" | Run `gh auth login`, then `gh auth status` |
| The GitHub connector isn't connected | Nothing is broken: the skills use `gh`. To connect it, go to claude.ai/settings/connectors and then run `/mcp` |
| "a post-merge hook already exists" | Your hook was kept. Update with `./update.sh` instead of `git pull` |
| The installer stops after "jq, git found" when you run it again | A known problem if you kept your own status line. Run `rm ~/.claude/team-os/config.env`, then `./install.sh` again |
| You moved the Team OS folder | Run `claude plugin marketplace remove teamdata`, then `./install.sh --status-line team` from the new location. Next time, uninstall before you move it |
| "Your checkout is N commit(s) behind" | Run `git pull` in the Team OS folder |
| `./update.sh` fails with a fast-forward error | Your Team OS folder has local commits. Move them to a branch, or merge the remote branch yourself |
| The guard blocks something harmless | It matches text, so a commit message that mentions a blocked command can trigger it. Put the message in a file and use `git commit -F <file>`. Otherwise run the command in your own terminal. If it keeps happening, open an issue |
| The prompt scan blocks a prompt with no secret | Add `[allow-secret]` to the prompt |
| Claude is reminded to run tests it already ran | [Name your test command](#per-repository-settings) |
| A formatter changes more than you wanted | [Turn off formatting](#per-repository-settings) for that repository |
| "enforced rules ... are out of date" | Run the `sudo` command shown in the message |

## FAQ

**Does it work in all my projects?**
Yes. It is installed for your user, not for one repository.

**Can I use it without GitHub?**
Partly. The hooks, rules, knowledge and agents work anywhere. The ticket, review and release skills need GitHub.

**Can I keep my own Claude settings and `CLAUDE.md`?**
Yes. Team OS adds to them and removes only what it added.

**Can I turn off one rule just for me?**
Not permanently. If you delete it from your settings, the next update puts it back. Propose a change to the shared rule instead.

**How do I turn Team OS off for a while?**
Run `/plugin` and disable `team-os`. That stops the skills, agents and hooks. The rules in your settings and `CLAUDE.md` stay until you uninstall. In enforced mode you cannot disable it.

**Will it push or merge without asking me?**
The skills are written not to, and Claude Code asks you before any `git push` or `gh pr merge`. If you loosen Claude Code's permission settings, check what that means for these rules.

**Does it cost extra?**
Team OS itself is free, but agents and skills use your normal Claude usage.

## Extend and contribute

Every change is a pull request. Create a branch, make the change, run the tests, and open a draft.

| To add | Do this |
|---|---|
| A knowledge page | Add `plugins/team-os/knowledge/<name>.md` with a `Last verified:` line and a row in `index.md`. Start project pages with `repos: [owner/repo]` between `---` lines |
| A permission rule | Add `plugins/team-os/policy/rules/<id>.json`. The format is in the [policy README](plugins/team-os/policy/README.md) |
| A behaviour rule | Add `plugins/team-os/policy/behaviour/<name>.md` with one or two sentences |
| A skill | Add `plugins/team-os/skills/<name>/SKILL.md` with `name` and `description` at the top |
| An agent | Add `plugins/team-os/agents/<name>.md` with `name`, `description` and `model` at the top |
| A routine | Add `plugins/team-os/routines/<name>.md` with `title`, `description` and `schedule` at the top |
| A guard rule | Edit `plugins/team-os/hooks/guard.sh` and add tests to `tests/guard.bats` |
| Another hook | Add a script to `plugins/team-os/hooks/`, register it in `hooks.json`, and add a test file |

When you add or change a feature, update this README too.

### Run the tests

You need `jq` and [Bats](https://bats-core.readthedocs.io) (`brew install bats-core`, `apt install bats` or `npm i -g bats`).

```bash
bin/test.sh       # structure checks and all tests
bin/hygiene.sh    # structure checks only
```

CI runs the same checks on every pull request, plus ShellCheck on the scripts.

To try a change in Claude Code, switch your Team OS folder to your branch and start a new session. Switch back to `main` when you are done.

### Conventions

- Name branches `<type>/<issue-number>-<slug>`, for example `feat/42-add-json-flag`.
- Write commits as [Conventional Commits](https://www.conventionalcommits.org), for example `feat(skills): add a JSON flag (#42)`.
- Open pull requests as drafts, keep them small, and link the issue.
- Add a test for every change in behaviour.

To present Team OS to your team, follow the [demo guide](docs/DEMO.md).

## Repository layout

```
install.sh, update.sh, uninstall.sh   what you run
.claude-plugin/marketplace.json       lets Claude Code install from this folder
plugins/team-os/
  .claude-plugin/plugin.json          plugin name and version
  agents/                             librarian, coder, reviewer
  skills/                             one folder per skill
  hooks/                              hooks.json and the hook scripts, plus the status line
  policy/                             permission rules (rules/) and behaviour rules (behaviour/)
  routines/                           scheduled report prompts
  knowledge/                          shared pages, index.md first
bin/                                  scripts behind the installer, and the test runner
tests/                                Bats tests
docs/                                 ARCHITECTURE.md and DEMO.md
.github/workflows/ci.yml              CI
```

## Licence

This repository has no licence file yet. Adding one is tracked in [#72](https://github.com/lurldgbodex/team-os/issues/72).
