---
name: create-ticket
description: Turn a rough description into a well-formed GitHub issue (problem, acceptance criteria, scope, test notes), show it for approval, then create it. Use when the engineer describes work to be done and wants a ticket for it.
argument-hint: "<what you want done, in your own words>"
---

# Create a ticket (GitHub issue)

Input: a plain description of the work, passed as the argument or written in the chat.
The ticket system is **GitHub Issues** in the repository you are standing in.

## 1. Find the repository

- Run `git remote get-url origin` and work out `owner/repo`. If this is not a git repository, ask which `owner/repo` the issue belongs to.
- Check the issue does not already exist: search open issues with the GitHub connector (`search_issues`), or `gh issue list --search "<keywords>" --state open`. If something close exists, show it and ask whether to use it instead.

## 2. Ground it in the code

- Ask the `librarian` subagent what the shared knowledge says about this project and its standards.
- Look at the code the work touches (read-only) so the ticket names real files, modules or endpoints. Do not guess names.
- If the description is ambiguous in a way that changes the scope, ask **one** short question. Otherwise carry on.
- UI check: does the work build or change something a user sees (a new or changed screen, layout, component or visual state)? Backend, API, CLI, build, docs, refactors with no visible change, and a bug fix that only restores the intended look are not UI work. If it is unclear, that is the case for the one short question above. For work with no UI, carry on and do not mention design.
- If the description comes from `/team-os:triage-incident`, skip the design unless the engineer asks for one: its findings can hold incident evidence.
- For other UI work, unless the engineer said to skip the design, follow `/team-os:design-ui` with the description and what you already found in the code, so it does not repeat the reading. Do this before drafting. It does not ask first, except when a design already exists. If Claude Design is unavailable or fails, say so in one line and continue without a new design. If a canvas was already created, give its link, say it is incomplete, and keep it out of the draft. Still link an existing design of the screen if there is one.

## 3. Draft the issue

Use this shape and keep it short:

```
Title: <type>: <imperative summary>        (type = feat, fix, chore, docs, refactor)

## Problem
Why this is needed, in two or three sentences.

## Proposed change
What will be different when this is done. Name the likely files or modules.

## Acceptance criteria
- [ ] Observable, testable outcomes (one per line)

## Out of scope
What this ticket deliberately does not do.

## Test notes
How to verify it, and which tests to add.
```

For UI work with a design, add the `## Design` section that `design-ui` returned to the draft, after `## Proposed change`. With no design, add no section and no empty heading.

Suggest labels from the ones that already exist in the repo (`gh label list`); never invent new labels without asking. If the work is larger than one pull request, say so and propose splitting it into smaller tickets.

## 4. Approve, then create

- Show the full draft and wait for the engineer to approve or edit it. **Do not create anything before approval.**
- The engineer can ask for design changes (follow the Changes step of `design-ui`, then show the draft again) or drop the design (remove the section; if this run created the canvas, say it stays in their Claude account until they delete it) before approving. When you show a draft with a new design, tell them the canvas is private until they share it. If the repo is public, the link in the issue is visible to everyone, though the canvas stays private.
- Create it with the GitHub connector (`issue_write`, method `create`). If the connector is unavailable, use `gh issue create --title ... --body-file ...` with the body written to a temporary file.
- Report the issue number and URL, and offer the next step: `/team-os:implement-ticket <number>`.
