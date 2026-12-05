---
name: contribute
description: Propose one of your personal notes to the shared knowledge bundle. Cleans out personal and secret content, refuses if a secret is found, drafts the knowledge page and index.md row, then opens a draft pull request to Team OS. Every step waits for approval. Use when the engineer wants a personal note shared with the team, or a note looks team-wide.
argument-hint: "<note path or topic>"
---

# Contribute a personal note

Input: a note path (absolute, or relative to `~/.claude/team-os/personal/`) or a topic, passed as the argument.

This skill turns one personal note into a draft pull request to the Team OS repo. **It changes nothing before the engineer approves, and each step below that changes something waits for approval.** It never merges, never edits another engineer's notes, and never edits the personal note itself.

## 1. Find the note

- Look only in `~/.claude/team-os/personal/`. With a path, use that file. With a topic, Grep the folder case-insensitively for it (file names and contents), plus `repos:` frontmatter if the topic is an `owner/repo`.
- If several notes match, list them and ask which one. If none match, say so and stop.

## 2. Scan for secrets first

Scan the note **before reading it**, so a secret never reaches the conversation. Use the Team OS prompt scanner (built-in patterns, plus `gitleaks` when it is installed). In one Bash call:

```bash
S="${CLAUDE_PLUGIN_ROOT}/hooks/prompt-scan.sh"
scan() { jq -Rs '{prompt: gsub("\\[allow-secret\\]"; ""; "i")}' | "$S" | jq -rs '.[0].decision // "clean"'; }
# The scanner fails open, so prove it blocks a known fake key before trusting a "clean".
[ "$(printf -- '-----BEGIN RSA PRIV%s KEY-----\n' ATE | scan)" = block ] || { echo "scanner not working"; exit 1; }
scan < "<note path>"
```

- `block`: **stop.** Say the note looks like it contains a secret (the scanner's reason names only the kind; never print the value). Tell the engineer to remove it from the personal note and run the skill again. There is no override: `[allow-secret]` is stripped before the scan.
- `scanner not working`, or any output other than `clean`: stop and say the scan could not run. Do not continue unscanned.
- `clean`: read the note and go on.

## 3. Clean the note

Draft the shared version. Remove:

- Personal data: email addresses, phone numbers, names of people who are not named owners (keep `@github-handles` used as owners).
- Anything true only on this laptop: home-folder paths, local hostnames, personal aliases, private scratch notes and to-dos.
- Internal hostnames, IPs, account ids and URLs that are not already in the shared knowledge or the repo the note is about.
- The `Proposed index row` heading and its row (from `/team-os:onboard-repo`): use that row in step 4 instead.

Keep the facts, their owners and the `repos:` frontmatter. Do not add facts the note does not have. If cleaning would remove most of the note, say so and ask whether it is worth sharing.

## 4. Pick the target and draft the index row

The shared folder is `${CLAUDE_PLUGIN_ROOT}/knowledge/`. Read its `index.md`.

- If a shared page's `repos:` lists the same `owner/repo`, or a page already covers the topic (for example a Go convention belongs in `standards-go.md`), propose **updating that page** and draft the change as a diff. Never create a second page for the same repo.
- Otherwise propose a **new page** `<slug>.md` (lowercase, hyphens; not an existing file name). A project page starts with `repos: [owner/repo, ...]` frontmatter.
- The page must end with `Last verified: <today, YYYY-MM-DD> by @<login>` (login from `gh api user --jq .login`), outside any code block. `bin/hygiene.sh` fails a page without it. Only write today's date if the engineer confirms the facts are still true; otherwise keep the note's own date.
- Draft the `index.md` row for a new page: ``| `<slug>.md` | <when to read it> |``. For an updated page, keep its row unless it now answers different questions.

**Show the engineer the cleaned text (or diff), the target file and the index row, and wait for approval or edits.** Nothing has changed yet.

## 5. Branch, write, check, commit

Work in the Team OS checkout: `REPO_DIR` from `~/.claude/team-os/config.env` (read it with `sed -n 's/^REPO_DIR=//p'`, do not source the file). If it is not set, use the repo root above `${CLAUDE_PLUGIN_ROOT}`. The live plugin loads from this checkout, so you will switch it back in step 6.

1. Run `git -C "$REPO_DIR" status --porcelain`. If anything is uncommitted, stop and ask; never stash or discard it.
2. Confirm the base branch with the engineer (usually the repo's default branch, `git -C "$REPO_DIR" symbolic-ref --short refs/remotes/origin/HEAD`). Note the current branch to return to.
3. With approval: fetch the base and create `docs/<slug>` from `origin/<base>`. If that branch already exists, ask for another name.
4. Write the approved page (or apply the approved diff) and the index row in `plugins/team-os/knowledge/`. Change nothing else.
5. Run the step 2 scan again on each file you wrote. On `block`, stop: remove the files you wrote, switch back, delete the branch, and tell the engineer.
6. Run `"$REPO_DIR/bin/hygiene.sh"` and show its exact output. If it fails because of your files, fix them and re-run. If it fails for a reason unrelated to your files, say so and ask whether to continue.
7. With approval, commit only your files with a Conventional Commit: `docs(knowledge): add <topic> page` or `docs(knowledge): update <page> with <topic>`.

## 6. Push and open a draft pull request

With approval:

- Push: `git -C "$REPO_DIR" push -u origin docs/<slug>`.
- Open a **draft** pull request from `$REPO_DIR` to the confirmed base: `gh pr create --draft --base <base> --head docs/<slug>`, titled like the commit. Use the repo's pull request template if it has one. The body says what knowledge is added and why it is team-wide, that it came from a personal note cleaned by `/team-os:contribute`, and the `bin/hygiene.sh` result.
- Switch the checkout back to the branch it was on: `git -C "$REPO_DIR" switch <original branch>`.

Never mark the pull request ready, request reviewers or merge unless the engineer asks for that exact action.

## 7. Report

Give the pull request link, the file(s) it changes and the hygiene result. Say the personal note was kept unchanged: personal notes override the shared page, so once the pull request is merged the engineer may want to delete or trim the note so the two do not drift.
