#!/usr/bin/env bash
# UserPromptSubmit hook: block a prompt that contains a pasted secret, before it reaches Claude.
#
# Claude Code sends JSON on stdin before it handles a prompt:
#   { "session_id", "transcript_path", "cwd", "permission_mode",
#     "hook_event_name": "UserPromptSubmit", "prompt": "...", "prompt_id" }
# We print nothing, or ONE JSON message when the prompt looks like it holds a secret
# (see block()), and ALWAYS exit 0. Anything unexpected fails open and silent.
#
# Built-in patterns (high confidence only): a private key header, an AWS access key id,
# a GitHub token, a Slack token or webhook URL, and password=/secret= with a literal value
# of 12+ characters (not a variable, placeholder or one repeated character). The built-ins
# run first; only when they find nothing and gitleaks is on PATH is it asked (any rule except
# generic-api-key), on stdin with the report on stdout: nothing is written to disk and
# nothing leaves the machine. A failing gitleaks is ignored.
#
# The message names only the KINDS found, never any part of the value. suppressOriginalPrompt
# stops Claude Code from echoing the prompt (with the secret) in its block message.
# A prompt with [allow-secret] in it (any case) is let through. Nothing is logged.

set -u
exec 2>/dev/null   # fail open without noise

# The output shape lives here only. $1 = the kinds, e.g. "a GitHub token and a private key".
block() {
  jq -nc --arg k "$1" '{
    decision: "block",
    reason: ("Team OS prompt scan: this prompt looks like it contains " + $k + ", so it was not sent to Claude. Replace the value with a placeholder such as <REDACTED> and send it again; a copy may remain in the local session transcript. If this is a false alarm, add [allow-secret] to the prompt."),
    hookSpecificOutput: {hookEventName: "UserPromptSubmit", suppressOriginalPrompt: true}}'
}

# Reads the hook input on stdin, $r = a JSON array of gitleaks rule ids (may be empty); prints the kinds as a
# sentence, or nothing. All matching is here, in one program: each regex is linear.
SCAN='
def found($re; $f): any(match($re; $f); true);
def same: test("^(.)\\1*$");   # one repeated character: a documentation placeholder
# password=value and "password": value; the value must look literal. Not literal: a variable,
# call or env lookup, an identifier chain (a.b or a[0]), a path, a placeholder word, or a plain
# word with no digit and no symbol (an identifier, not a password). A JWT shape is always literal.
def elem: "(?:\\.(?:[A-Za-z_]+|[0-9]+)|\\[(?:\"[^\"]*\"|\u0027[^\u0027]*\u0027|[0-9]+)\\])";
def chain: test("^[A-Za-z_]+(?:" + elem + ")+$") or test("^[A-Za-z_]+(?:" + elem + ")*\\[$");
def literal($re): any(match($re; "gi") | .captures[0].string | sub("[;,)]+$"; "");
  test("^eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.") or
  ((test("^\\$(?:[A-Za-z_][A-Za-z0-9_]*$|\\{|\\()")   # $VAR ${...} $(...)
   or test("^[A-Za-z_]+(?:\\.[A-Za-z_]+)*\\(")         # a call: foo.bar(
   or test("^<[^>]*>?$")                                # <placeholder>
   or test("^\\{\\{|^%\\(")                              # {{ template }} and %(name)s
   or test("^(.)\\1*$")                                 # a mask: one repeated character
   or chain
   or test("^(?:~|\\.)?/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+$")   # a path of 2+ segments
   or (test("your|example|placeholder|redacted|changeme"; "i") and (test("[0-9]") | not))
   or test("^(?:your|example|placeholder|redacted|changeme)(?:[-_.]|$)"; "i")
   or test("^[A-Za-z_.-]*$")) | not));
def joined: if length < 2 then join("")
  elif length == 2 then join(" and ")
  else (.[:-1] | join(", ")) + " and " + .[-1] end;
def gmap: if test("^(github-pat|github-fine-grained-pat|github-oauth|github-app-token|github-refresh-token)$") then "gh"
  elif . == "aws-access-token" then "aws"
  elif . == "private-key" then "pk"
  elif . == "slack-webhook-url" then "hook"
  elif startswith("slack-") then "slack"
  else null end;
.prompt as $p
| [{k: "pk", t: "a private key", m: ($p | found("-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"; "")) },
   {k: "aws", t: "an AWS access key id", m: ($p | any(match("(?<![A-Za-z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Za-z0-9])"; "g").string; (endswith("EXAMPLE") or (.[4:] | same)) | not))},
   {k: "gh", t: "a GitHub token", m: ($p | any(match("(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82})(?![A-Za-z0-9_])"; "g").string; sub("^(?:gh[pousr]_|github_pat_)"; "") | same | not))},
   {k: "slack", t: "a Slack token", m: ($p | found("xox[abposr]-[0-9]+-[A-Za-z0-9-]{8,}"; "g")
       or any(match("xoxe-[0-9]+-([A-Za-z0-9_-]{20,})"; "g"), match("xapp-[0-9]+-[A-Z0-9]+-[0-9]+-([A-Za-z0-9]{10,})"; "g") | .captures[0].string; same | not))},
   {k: "hook", t: "a Slack webhook URL", m: ($p | any(match("https://hooks\\.slack\\.com/services/T([A-Z0-9]+)/B([A-Z0-9]+)/([A-Za-z0-9]+)"; "g").captures | map(.string);
       ((.[0] | test("^0+$")) and (.[1] | test("^0+$"))) or (.[2] | same) | not))},
   {k: "pw", t: "a password or secret", m: ($p | literal("(?:password|passwd|secret)[A-Za-z0-9_]*[ \\t]*=[ \\t]*[\"\u0027]?([^\\s\"\u0027]{12,})")
       or literal("[\"\u0027][A-Za-z0-9_.-]*(?:password|passwd|secret)[A-Za-z0-9_]*[\"\u0027][ \\t]*:[ \\t]*[\"\u0027]?([^\\s\"\u0027]{12,})"))}] as $canon
| [$r[] | strings | ascii_downcase | gsub("[^a-z0-9-]"; "") | .[:40] | select(. != "")] as $rules
| ([$rules[] | gmap | strings]) as $mapped
| [$canon[] | select(.m or (.k as $k | $mapped | index($k) != null)) | .t] as $builtin
| [$rules[] | select(gmap == null and . != "generic-api-key")]
  | reduce .[] as $r ([]; if any(.[]; . == $r) then . else . + [$r] end)
  | map("a secret matching gitleaks rule " + .) as $extra
| ($builtin + $extra) | joined'

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local input g r kinds
  input="$(cat)"
  printf '%s' "$input" | jq -e 'type == "object" and (.prompt | type) == "string" and (.prompt | length) > 0
    and ((.prompt | test("\\[allow-secret\\]"; "i")) | not)' >/dev/null || return 0

  # Built-ins first: they are fast and always run. gitleaks is only asked when they found
  # nothing, so a slow gitleaks (and the hook timeout) can never let a built-in match through.
  kinds="$(printf '%s' "$input" | jq -r --argjson r '[]' "$SCAN")" || return 0
  if [ -z "$kinds" ] && command -v gitleaks >/dev/null 2>&1; then
    # stdin is a pipe, the report goes to stdout ("-"), --redact keeps values out of it.
    # It runs from / so a .gitleaks.toml in the project cannot silence it or block every prompt
    # (the user's own GITLEAKS_CONFIG still applies).
    g="$(printf '%s' "$input" | jq -j '.prompt' |
      (cd / && gitleaks stdin --no-banner --redact --report-format json --report-path - --exit-code 0 2>/dev/null))" || g=""
    # Reduce the report to a short list of rule ids through a pipe: a big report must never be
    # an argument (over ~128 KB exec fails and the whole scan would be skipped).
    r="$(printf '%s' "$g" | jq -c '[.[]? | .RuleID? | strings] | unique | .[:50]' 2>/dev/null)" || r="[]"
    [ -n "$r" ] || r="[]"
    kinds="$(printf '%s' "$input" | jq -r --argjson r "$r" "$SCAN")" || return 0
  fi
  [ -n "$kinds" ] || return 0
  block "$kinds"
}

main
exit 0
