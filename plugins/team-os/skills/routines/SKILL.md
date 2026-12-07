---
name: routines
description: List the Team OS routines (read-only prompts such as a PR digest, stale PR list and knowledge freshness check) and set one up to run on a schedule with Claude Code scheduling, after the engineer confirms the routine, the time and the method. Use when the engineer wants a recurring report or asks what routines exist.
argument-hint: "[routine-name]"
---

# Routines

Input, passed as the argument or written in the chat: an optional routine name.

A routine is a Markdown prompt in `${CLAUDE_PLUGIN_ROOT}/routines/` that produces a report on a schedule. Every routine is read-only: it reports and never posts or changes anything.

**This skill creates, changes or deletes no schedule until the engineer has confirmed the routine, the time and the method.**

## 1. List

Read the frontmatter of every `${CLAUDE_PLUGIN_ROOT}/routines/*.md`. Show a table with:

- name: the file name without `.md`;
- title and description;
- the suggested schedule in plain words (for example `52 8 * * 1-5` is "weekdays 08:52, local time"). If a routine has no `schedule`, show "no suggested time".

With no argument, stop after the table and ask which routine the engineer wants, if any.

## 2. Show

With a name, it must match a file name exactly. If it does not, show the list again. Otherwise show the routine's prompt (the file body, without the frontmatter) and its suggested schedule, or "no suggested time" if it has none.

## 3. Ask

Ask for the time, and offer the suggestion. If the routine has no `schedule`, ask for a time and suggest none. Times are in the engineer's local time zone. Ask which method to use, and explain the trade-off in two lines:

- `/schedule`: a cloud task. It runs with your laptop off, in a clone of a repo you choose (for `knowledge-freshness`, the Team OS repo). It uses the GitHub connector, not your local `gh`, and has no access to your local files or the Team OS guard hook.
- Session schedule: runs in this session only, at the same cron time. It stops when the session ends and expires after 30 days. It has your local `gh` and files. (`/loop` takes intervals such as `1d`, not a time of day, so a fixed time uses the session scheduler instead.)

Wait for an explicit yes to the routine, the time and the method. A silent or unclear answer is not a yes.

## 4. Set up

First list the session schedules with `CronList` and the cloud tasks with the `schedule` skill's list. If one already runs the same routine (match the routine's title in the prompt), say so and ask what to do. Never edit or delete an existing schedule without asking.

Then, after the confirmation:

- Prepare the prompt text: the file body without the frontmatter. `${CLAUDE_PLUGIN_ROOT}` is not set when a scheduled prompt runs later, so for a session schedule replace every `${CLAUDE_PLUGIN_ROOT}` in it with this plugin's absolute path. For `/schedule` leave it: a cloud run has no local path and the routine falls back to the repo it runs in. For `stale-prs` with a session schedule, a session fires in whatever folder it is in, so ask which repo to use (suggest the current one) and add a first line `Repo: <owner/repo>` to the prompt. The value must match `^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$`; if it does not, ask again.
- `/schedule`: use the `schedule` skill with the routine's prompt text and the confirmed cron expression.
- Session schedule: use the `CronCreate` tool with the confirmed cron expression, `recurring: true`, and the routine's prompt text.

Report what was created and when it next runs, exactly as the tool reports it. If the tool fails, say so and do not retry with different settings without asking.

## 5. Remind

Tell the engineer that the routine only reports. To run it once now, they can ask to run it by hand.
