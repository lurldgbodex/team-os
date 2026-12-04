---
name: address-review
description: "Work through the review comments on your own pull request: list the unresolved threads with file:line and a proposed action (fix, answer or disagree), wait for approval, fix approved items one commit per comment, run the tests, and draft replies. Pushes, posts and resolves nothing without explicit approval. Use when the engineer gives a PR number or asks to address review feedback on the current branch."
argument-hint: "[PR-number]"
---

# Address review comments

Input: a PR number or URL. With no argument, use the PR for the current branch (`gh pr view --json number,url`). If there is none, stop and say so.

This skill **changes local code only for approved items**. It never pushes, posts a reply, resolves a thread, re-requests review, approves or merges unless the engineer asks for that exact action.

## 1. Gather

- Read the PR: title, body, base and head branches, author (`gh pr view <n> --json number,title,body,baseRefName,headRefName,author,url`, or the GitHub connector's `pull_request_read`).
- Read the linked issue (look for `Closes #n`) for its number and acceptance criteria. If there is none, say so.
- Check the working tree is clean and the current branch is the PR's head branch. If not, stop and ask before switching (`gh pr checkout <n>`). Pull the head branch so local is up to date with the remote before changing anything.
- Read the repo's own instructions (`CLAUDE.md` or `AGENTS.md` at its root) for its test command, and `${CLAUDE_PLUGIN_ROOT}/knowledge/standards.md`.

## 2. Fetch the comments

- Unresolved review threads: connector `pull_request_read` (review comments), or this `gh` query (owner and repo from `gh repo view --json owner,name`):

```bash
gh api graphql -F owner=<owner> -F repo=<repo> -F number=<n> -f query='
query($owner:String!,$repo:String!,$number:Int!){
  repository(owner:$owner,name:$repo){
    pullRequest(number:$number){
      reviewThreads(first:100){
        pageInfo{ hasNextPage }
        nodes{ id isResolved isOutdated path line originalLine
          comments(first:50){ nodes{ databaseId author{login} body url } } }
      }
    }
  }
}'
```

- Keep threads with `isResolved: false`. Use `line`, or `originalLine` when `line` is null. If `isOutdated`, mark the thread outdated: the code moved, so check the current file before acting. If `hasNextPage` is true, say that only the first 100 threads were read.
- Also read review summaries and top-level comments (`gh pr view <n> --json reviews,comments`). Include only those that ask for something. GitHub has no resolved state for them, so mark them "no thread" and note they may already be handled.
- Threads whose latest comment is by the PR author are already answered: count them in one line instead of listing them, unless the engineer asks.

## 3. Classify and wait

- For each comment, read the code it points at, then propose one action: **fix** (change the code), **answer** (a question or point that needs only a reply) or **disagree** (you think the reviewer is wrong or it is out of scope; the engineer decides).
- Show a table: #, `file:line`, reviewer, the comment in one line, proposed action, and for fixes a one-line description of the change. Most important first.
- Stop and wait. The engineer approves, edits or drops items. Do nothing for items marked disagree until the engineer decides.

## 4. Fix approved items

- One item at a time, delegate to the `coder` subagent with the comment text, `file:line`, the agreed change and the standards. Keep each change to what the comment asks.
- Run the repo's test command after each fix. Fix failures before moving on.
- One commit per comment, Conventional Commits, referencing the issue (or the PR if there is no issue), for example `fix(rates): handle empty FX response (#42)`. Note each commit's short SHA for the replies.
- If a fix turns out bigger than the comment suggested, stop and ask instead of growing the change.

## 5. Verify

- Run the full test suite and linter, using the commands the repo's instructions name. Report exact results.
- If something cannot be run, say so. Do not claim it passed.

## 6. Push (only when confirmed)

- Show the commits not yet on the remote (`git log --oneline @{u}..HEAD`) and ask before pushing.
- Push the head branch normally (`git push`). Never force-push or rewrite commits that are already on the remote.

## 7. Draft replies

- Draft one reply per item and show them all together. Fixes: what changed and the commit SHA. Answers: the answer. Disagreements: the engineer's decision in their words, drafted for them to edit.
- Post only if the engineer asks. Thread reply: the connector's reply tool, or `gh api repos/<owner>/<repo>/pulls/<n>/comments/<databaseId>/replies -f body=...` using the first comment's `databaseId` in the thread. For "no thread" items: `gh pr comment <n> --body-file ...`.
- Never resolve threads, re-request review, approve or merge unless the engineer asks for that exact action.

## 8. Report

End with: what was fixed (commits), what was answered, what is left for the engineer (disagreements, anything skipped), test results, and whether it was pushed and replies posted.
