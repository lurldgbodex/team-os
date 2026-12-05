---
name: contribute
description: Propose one of your personal notes to the shared knowledge bundle. Cleans out personal and secret content, refuses if a secret is found, drafts the knowledge page and index.md row, then opens a draft pull request to Team OS. Every step waits for approval. Use when the engineer wants a personal note shared with the team, or a note looks team-wide.
argument-hint: "<note path or topic>"
---

# Contribute a personal note

Input: a note path (absolute, or relative to `~/.claude/team-os/personal/`) or a topic, passed as the argument.

This skill turns one personal note into a draft pull request to the Team OS repo. **It changes nothing before the engineer approves, and each step below that changes something waits for approval.** It never merges, never edits another engineer's notes, and never edits the personal note itself.

## 1. Find the note

- Look only in `~/.claude/team-os/personal/`. With a path, use that file. With a topic, search the folder case-insensitively for it and list file names only, never matching lines (Grep with `output_mode: files_with_matches`, or `grep -ril` in Bash): a note is not read before step 2 scans it. Include `repos:` frontmatter matches if the topic is an `owner/repo`.
- If several notes match, list their file names and ask which one. If none match, say so and stop.
- Use the note's absolute path from here on (`$HOME/...`, not `~`: a quoted `~` does not expand).

## 2. Scan for secrets first

Scan the note **before reading it**, so a secret never reaches the conversation. Use the Team OS prompt scanner (built-in patterns, plus `gitleaks` when it is installed). In one Bash call:

```bash
S="${CLAUDE_PLUGIN_ROOT}/hooks/prompt-scan.sh"
scan() { jq -Rs '{prompt: gsub("\\[allow-secret\\]"; ""; "i")}' | "$S" | jq -rs '.[0].decision // "clean"'; }
# The scanner fails open, so prove it blocks a known fake key before trusting a "clean".
[ "$(printf -- '-----BEGIN RSA PRIV%s KEY-----\n' ATE | scan)" = block ] || { echo "scanner not working"; exit 1; }
scan < "<absolute note path>"
```

- `block`: **stop.** Say the note looks like it contains a secret, naming only the kind if you can tell, never any part of the value. Tell the engineer to remove it from the personal note and run the skill again. There is no override: `[allow-secret]` is stripped before the scan.
- `scanner not working`, or any output other than `clean`: stop and say the scan could not run. Do not continue unscanned.
- `clean`: read the note and go on.

## 3. Clean the note

Draft the shared version. Remove:

- Personal data: email addresses, phone numbers, names of people who are not named owners (keep `@github-handles` used as owners).
- Anything true only on this laptop: home-folder paths, local hostnames, personal aliases, private scratch notes and to-dos.
- Internal hostnames, IPs, account ids and URLs that are not already in the shared knowledge or the repo the note is about.
- The `Proposed index row` heading and its row (from `/team-os:onboard-repo`): use that row in step 5 instead.

Keep the facts, their owners and the `repos:` frontmatter. Do not add facts the note does not have. If cleaning would remove most of the note, say so and ask whether it is worth sharing.

## 4. Find the Team OS repo and base

- The Team OS checkout is `REPO_DIR` from `~/.claude/team-os/config.env`. Read it with `sed -n 's/^REPO_DIR=//p'`; do not source the file. If it is empty or `[ -d "$REPO_DIR/.git" ]` fails (the value may be shell-escaped), use the repo root two levels above `${CLAUDE_PLUGIN_ROOT}` instead.
- Confirm the base branch with the engineer (usually the default branch: `git -C "$REPO_DIR" symbolic-ref --short refs/remotes/origin/HEAD`, or `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name` run in `REPO_DIR` when `origin/HEAD` is not set).
- Run `git -C "$REPO_DIR" fetch origin <base>`. From here on read shared knowledge from the base, not the checkout, which may be behind or on another branch: `git -C "$REPO_DIR" show origin/<base>:plugins/team-os/knowledge/index.md` (and `git -C "$REPO_DIR" ls-tree --name-only origin/<base> plugins/team-os/knowledge/` for the file list).

## 5. Pick the target and draft the index row

- If a shared page's `repos:` lists the same `owner/repo`, or a page already covers the topic (for example a Go convention belongs in `standards-go.md`), propose **updating that page** and draft the change as a diff. Never create a second page for the same repo.
- Otherwise propose a **new page** `<slug>.md` (lowercase, hyphens; not an existing file name). A project page starts with `repos: [owner/repo, ...]` frontmatter.
- The page must have a line `Last verified: YYYY-MM-DD by @<login>` (login from `gh api user --jq .login`), outside any code block; `bin/hygiene.sh` fails a page without it. Ask the engineer whether they have checked the facts:
  - Yes: use today's date and their login.
  - No: do not write a verified line for them; ask them to check the facts first. A note drafted by `/team-os:onboard-repo` says "not yet checked by an engineer" under a `## Last verified` heading; that is not a verification, and the heading is replaced by the line above once they have checked.
- Draft the `index.md` row for a new page: ``| `<slug>.md` | <when to read it> |``. For an updated page, keep its row unless it now answers different questions.

**Show the engineer the cleaned text (or diff), the target file and the index row, and wait for approval or edits.** Nothing has changed yet.

## 6. Branch, write, check, commit

Work in a **separate worktree**, never in `REPO_DIR` itself: the live plugin loads from that checkout, so it must not change branch, and any uncommitted work there stays untouched.

1. With approval, create the branch and worktree in one step (if the branch already exists, ask for another slug):
   ```bash
   T="$(mktemp -d)"; WT="$T/wt"
   git -C "$REPO_DIR" worktree add --no-track -b docs/<slug> "$WT" origin/<base>
   ```
   Print and note both paths: shell variables do not carry over between commands, so set `T` and `WT` again in each later command.
2. Write the approved page (or apply the approved diff) and the index row in `"$WT"/plugins/team-os/knowledge/`. Change nothing else.
3. Run the step 2 scan (the scanner from `${CLAUDE_PLUGIN_ROOT}`) on each file you wrote. On `block`, stop and clean up (step 8).
4. Run `"$WT/bin/hygiene.sh"` and show its exact output. If it fails because of your files, fix them and re-run. If it fails for a reason unrelated to your files, say so and ask whether to continue.
5. With approval, commit only your files with a Conventional Commit: `docs(knowledge): add <topic> page` or `docs(knowledge): update <page> with <topic>` (`git -C "$WT" add <files> && git -C "$WT" commit`).

## 7. Push and open a draft pull request

With approval:

- Push: `git -C "$WT" push -u origin docs/<slug>`.
- Write the pull request body to `"$T/pr-body.md"` (outside the worktree) and show it. It says what knowledge is added and why it is team-wide, that it came from a personal note cleaned by `/team-os:contribute`, and the `bin/hygiene.sh` result. Use the repo's pull request template if it has one.
- Open a **draft** pull request to the confirmed base, titled like the commit: `cd "$WT" && gh pr create --draft --base <base> --head docs/<slug> --title "<commit subject>" --body-file "$T/pr-body.md"`.

Never mark the pull request ready, request reviewers or merge unless the engineer asks for that exact action.

## 8. Clean up (every exit after step 6.1)

Run this whether the skill finished, stopped on a secret or failed, so no worktree is left behind:

- Always: `git -C "$REPO_DIR" worktree remove --force "$WT"; rm -rf "$T"`.
- If the branch was never pushed (stopped or failed before step 7), also delete it: `git -C "$REPO_DIR" branch -D docs/<slug>`. Nothing in `REPO_DIR`'s own working tree or shared pages is touched.
- If the push worked but `gh pr create` failed, keep the branch and tell the engineer it is pushed without a pull request.

## 9. Report

Give the pull request link, the file(s) it changes and the hygiene result. Say the personal note was kept unchanged: personal notes override the shared page, so once the pull request is merged the engineer may want to delete or trim the note so the two do not drift.
