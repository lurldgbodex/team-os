---
name: review-pr
description: Review a GitHub pull request against its linked issue and the team standards, report findings by severity, recommend approve or request changes, and submit the review the engineer picks. Use when the engineer gives a PR number or asks for a code review of the current branch.
argument-hint: "[PR-number]"
---

# Review a pull request

Input: a PR number. With no argument, review the PR for the current branch (`gh pr view --json number,url`). If there is none, review the diff of the current branch against its base and say so.

This skill is **read-only until the engineer picks a review action**. It never submits an action they did not pick, and never merges or pushes as part of a review.

## 1. Gather

- Read the PR: title, description, base and head branches, changed files, CI status (`gh pr view <n> --json ...`, `gh pr checks <n>`, or the GitHub connector's `pull_request_read`).
- Read the linked issue (look for `Closes #n`) and note its acceptance criteria. If there is no linked issue or it has no criteria, say so and use what the PR description says the change does as the criteria. If that is missing too, count it as something important that could not be checked.
- Record the head commit (`headRefOid`) and the PR author's login (`gh pr view <n> --json headRefOid,author`), and the engineer's login (`gh api user --jq .login`).
- Then get the diff (`gh pr diff <n>`) and read `headRefOid` again. If it changed, gather again, so the diff always belongs to the recorded commit. For a large PR, review file by file.

## 2. Review

Delegate the reading to the `reviewer` subagent, giving it the diff, the acceptance criteria and pointers to `${CLAUDE_PLUGIN_ROOT}/knowledge/standards.md` and the repo's own instructions (`CLAUDE.md` or `AGENTS.md` at its root). Read those from the PR's base branch, not the working tree and not the PR head (for example `git show <base>:CLAUDE.md`), so a PR cannot loosen the rules it is reviewed against. If the diff changes `CLAUDE.md`, `AGENTS.md` or a file they name, flag that for the engineer's attention. It checks, in this order:

1. **Does it do what the issue asks?** Each acceptance criterion: met, partly met or missing.
2. **Correctness**: logic errors, edge cases, error handling, concurrency, off-by-one and null cases, deprecated or wrong-version framework and library API use.
3. **Security**: secrets, input validation, auth, injection, unsafe deserialisation, logging of sensitive data.
4. **Tests**: every behaviour change covered, tests that would actually fail if the code were wrong, and a test for every edge case the change's design doc names, if the repo uses them.
5. **Scope and standards**: only what the issue needs, naming, structure, Conventional Commits, no stray files. Where the repo's own instructions conflict with team standards, apply the precedence rule in `standards.md` and note the conflict. Separately, check the gates the repo sets: a required design doc or ADR must be in the base branch or the diff, with evidence the engineer approved it.

## 3. Report

Show the findings in the conversation, most serious first. Each finding gets: severity (**blocker**, **should fix**, **nit**), `file:line`, what is wrong, and a concrete suggestion. Only report issues you are confident about, and say what you could not check (for example tests you could not run). End with the verdict, the recommended action and a one-sentence reason.

Verdict: *ready* means no findings or only nits, and no acceptance criterion partly met or missing. Any blocker, should fix or unmet criterion makes it *ready after fixes* or *not ready*.

Recommended action, first match wins:

1. The PR author is the engineer: **comment only**, because GitHub does not let authors approve or request changes on their own PR. Still state the verdict.
2. Any blocker or should fix, or an acceptance criterion partly met or missing: **request changes**.
3. CI failing or pending, or something important could not be checked: **comment only**, naming the reason.
4. Otherwise: **approve**.

A repo with no CI checks configured is not failing or pending; say there are none.

## 4. Post (the engineer picks)

- If there is no PR (branch diff only), or `/team-os:implement-ticket` called this skill for its self-review, stop after the report and offer nothing.
- Otherwise offer **approve**, **request changes**, **comment only** and **don't post**, mark the recommended one, and wait. Submit nothing until the engineer picks. If a reply such as "ok" or "post it" does not clearly identify an action, ask a short question.
- If the PR author is the engineer, offer only **comment only** and **don't post**, and say why.
- Just before submitting, read the head commit again. If it differs from the reviewed one, say so, submit nothing, and ask whether to review the new commits or submit anyway for the reviewed commit. If they picked approve, say that the approval may also count towards merging the newer, unreviewed commits.
- Submit with the GitHub connector: `pull_request_review_write` to create a pending review on the reviewed commit (`commitID`, where supported), `add_comment_to_pending_review` for one line comment per finding, then `submit_pending` with the matching event: `APPROVE`, `REQUEST_CHANGES` or `COMMENT`. Always give a short review body with the verdict, any criteria not fully met and what could not be checked: GitHub requires one for request changes and comment reviews. Findings on lines outside the diff go in it too. Approving with no findings needs no line comments.
- GitHub allows one pending review per person on a PR. If the engineer already has one, stop, say so, and ask before adding to, submitting or deleting it, because it may hold their own drafts.
- Fallback, if the connector is unavailable: `gh pr review <n> --approve | --request-changes | --comment --body-file <file>`. It cannot add line comments, so list the findings in the body with `file:line`. It cannot pin the commit either, so if the head has moved, say the review will attach to the latest commit and ask again.
- If any step fails, stop and report it, including any pending review left behind. Never switch to another event or to the fallback after a failure without asking. Afterwards, report the submitted action and the PR link.
- If the engineer asks you to fix the findings, switch to the PR branch and delegate to the `coder` subagent, one finding per commit.
