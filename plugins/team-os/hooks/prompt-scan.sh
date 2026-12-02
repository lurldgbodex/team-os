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
# a GitHub token, a Slack token (xox*, xoxe, xapp) or webhook URL, and password=/secret= (also
# aws_secret_access_key=...) with a literal value of 12+ characters. Skipped as code or
# placeholder: $VAR, ${...}, $(...), calls (digits in names and $o->m( ok; an unclosed Ab1(xyz is not), identifier chains with no letter-digit mixing
# (a.b, a[0]; a.B1c and db[name] still block), <...>, {{...}}, %(...)s, one repeated character, paths of 2+ segments, placeholder
# words (in a value with no digit, or at its start) and values of only letters, - _ and . (so a
# generated password like kXq-PmZr-TvBn-WcYd is missed). A JWT shape is always blocked. The prompt
# is scanned in overlapping 4096 character windows, so time is linear in its size. The built-ins
# run first; only when they find nothing and gitleaks is on PATH is it asked (any rule except
# generic-api-key), on stdin with the report on stdout: nothing is written to disk and
# nothing leaves the machine. A failing gitleaks is ignored. It runs from /, so a repo
# .gitleaks.toml is not used; the user's own GITLEAKS_CONFIG is, and a relative one is resolved
# against the session folder (the hook's working directory) before the cd.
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
# sentence, or nothing. All matching is here, in one program: each pattern runs on windows of the prompt.
SCAN='
# Regex matching in jq takes time quadratic in the number of matches in one string, so the prompt
# is scanned in windows of 4096 characters that overlap by 128 (longer than any token or key we
# look for): time is linear in the prompt size, whatever the number of matches.
def chunks: explode as $e | [range(0; ([($e | length) - 128, 1] | max); 3968) as $i | $e[$i:$i + 4096] | implode];
def win(f): any(.[]; f);
# A plain substring search is far cheaper than a regex over the whole prompt, so each pattern runs
# only when its literal anchor is in the prompt: an ordinary long prompt costs almost nothing.
def holds_any($a): . as $s | any($a[]; . as $x | $s | contains($x));
def found($re; $f): any(match($re; $f); true);
def same: test("^(.)\\1*$");   # one repeated character: a documentation placeholder
# password=value and "password": value; the value must look literal. Not literal: a variable,
# call or env lookup, an identifier chain (a.b or a[0]), a path, a placeholder word, or a plain
# word with no digit and no symbol (an identifier, not a password).
# A regex call costs 130 us for the skip rules, so the distinct values are judged 100 at a time:
# lower-cased, one per line, and ONE multi-line regex run counts the lines the skip rules accept
# (a value holds no whitespace, so a line is one value). A JWT shape is always literal.
def words: "your|example|placeholder|redacted|changeme";
def elem: "(?:\\.(?:[a-z_]+|[0-9]+)|\\[[0-9]+\\])";                 # .name  .0  [0]
def seg: "[a-z_][a-z0-9_]*";                                        # an identifier, digits allowed
# A call is a name chain (a.b, a->b), then "(" and either the end of the value (it stops at a
# quote or space: f(  $o->get( ) or arguments, ")" and more chained calls: f(x).g(y).
# Text after a "(" that is never closed is not a call: Ab1(xyzQwerty99 is a password.
def callend: "(?:$|[^()]*\\)(?:(?:\\.|->)" + seg + "(?:\\([^()]*\\))?)*$)";
def skip: [
    "\\$(?:[a-z_][a-z0-9_]*$|\\{|\\()",                       # $VAR ${...} $(...)
    "\\$?" + seg + "(?:(?:\\.|->)" + seg + ")*\\(" + callend,   # a call: foo.bar(  $o->m(  f(x).g()
    "<[^>\n]*>?$",                                            # <placeholder>
    "\\{\\{|%\\(",                                           # {{ template }} and %(name)s
    "(.)\\1*$",                                               # a mask: one repeated character
    "[a-z_]+" + elem + "+$",                                   # a.b  a[0].c
    "[a-z_]+" + elem + "*\\[$",                               # a.b[  (the value stops at a quote)
    "(?:~|\\.)?/[a-z0-9_.-]+(?:/[a-z0-9_.-]+)+$",             # a path of 2+ segments
    "[^0-9\n]*(?:" + words + ")[^0-9\n]*$",                  # a placeholder word and no digit
    "(?:" + words + ")(?:[-_.]|$)",                            # or a value that starts with one
    "[a-z_.-]*$"                                               # letters only: an identifier
  ] | "(?m)^(?:" + join("|") + ").*$";
# a trailing ")" is kept on a value with a "(", so a call can be told from an unclosed text
def vals($re): [.[] | match($re; "gi") | .captures[0].string | sub("[;,]+$"; "") | if contains("(") then . else sub("\\)+$"; "") end];
def literal($res): [$res[] as $re | vals($re)[]] | unique
  | any(.[]; test("^eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\."))
    or any([range(0; length; 100) as $i | .[$i:$i + 100]][]; length as $n | (map(ascii_downcase) | join("\n") | [match(skip; "g")] | length) < $n);
def joined: if length < 2 then join("")
  elif length == 2 then join(" and ")
  else (.[:-1] | join(", ")) + " and " + .[-1] end;
def gmap: if test("^(github-pat|github-fine-grained-pat|github-oauth|github-app-token|github-refresh-token)$") then "gh"
  elif . == "aws-access-token" then "aws"
  elif . == "private-key" then "pk"
  elif . == "slack-webhook-url" then "hook"
  elif startswith("slack-") then "slack"
  else null end;
.prompt as $p | ($p | chunks) as $c
| [
   # a private key header
   {k: "pk", t: "a private key",
    m: ($p | holds_any(["PRIVATE KEY"])
        and ($c | win(found("-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"; ""))))},
   # an AWS access key id, not the documented EXAMPLE one or a mask
   {k: "aws", t: "an AWS access key id",
    m: ($p | holds_any(["AKIA", "ASIA"])
        and ($c | win(any(
          match("(?<![A-Za-z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Za-z0-9])"; "g").string;
          (endswith("EXAMPLE") or (.[4:] | same)) | not))))},
   # a GitHub token (ghp_ gho_ ghu_ ghs_ ghr_ or github_pat_), not a one-character mask
   {k: "gh", t: "a GitHub token",
    m: ($p | holds_any(["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_"])
        and ($c | win(any(
          match("(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{82})(?![A-Za-z0-9_])"; "g").string;
          sub("^(?:gh[pousr]_|github_pat_)"; "") | same | not))))},
   # a Slack token: xox[abposr] and xoxe and xapp, the last two not as a mask
   {k: "slack", t: "a Slack token",
    m: ($p | holds_any(["xox", "xapp-"])
        and ($c | win(
          found("xox[abposr]-[0-9]+-[A-Za-z0-9-]{8,}"; "g")
          or any(
            match("xoxe-[0-9]+-([A-Za-z0-9_-]{20,})"; "g"),
            match("xapp-[0-9]+-[A-Z0-9]+-[0-9]+-([A-Za-z0-9]{10,})"; "g")
            | .captures[0].string;
            same | not))))},
   # a Slack webhook URL, not the all-zero ids or a mask
   {k: "hook", t: "a Slack webhook URL",
    m: ($p | holds_any(["hooks.slack.com"])
        and ($c | win(any(
          match("https://hooks\\.slack\\.com/services/T([A-Z0-9]+)/B([A-Z0-9]+)/([A-Za-z0-9]+)"; "g").captures | map(.string);
          ((.[0] | test("^0+$")) and (.[1] | test("^0+$"))) or (.[2] | same) | not))))},
   # password=value, secret=value, and "password": value
   {k: "pw", t: "a password or secret",
    m: ($p | test("password|passwd|secret"; "i")
        and ($c | literal([
          # key = value (the value stops at a quote or a space)
          "(?:password|passwd|secret)[A-Za-z0-9_]*[ \\t]*=[ \\t]*[\"\u0027]?([^\\s\"\u0027]{12,})",
          # "key": value, a quoted key
          "[\"\u0027][A-Za-z0-9_.-]*(?:password|passwd|secret)[A-Za-z0-9_]*[\"\u0027][ \\t]*:[ \\t]*[\"\u0027]?([^\\s\"\u0027]{12,})"
        ])))}
  ] as $canon
| [$r[] | strings | ascii_downcase | gsub("[^a-z0-9-]"; "") | .[:40] | select(. != "")] as $rules
| ([$rules[] | gmap | strings]) as $mapped
| [$canon[] | select(.m or (.k as $k | $mapped | index($k) != null)) | .t] as $builtin
| [$rules[] | select(gmap == null and . != "generic-api-key")]
  | map("a secret matching gitleaks rule " + .) as $extra
| ($builtin + $extra) | joined'

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local input g r kinds cfg
  input="$(cat)"
  local gate rc=0
  gate='type == "object" and (.prompt | type) == "string" and (.prompt | length) > 0
    and ((.prompt | test("\\[allow-secret\\]"; "i")) | not)'
  printf '%s' "$input" | jq -e "$gate" >/dev/null || rc=$?
  if [ "$rc" -ge 2 ]; then
    # jq could not parse the input; a lone surrogate escape (\ud800) is the usual cause and would
    # otherwise switch the scan off. Retry once with each surrogate escape turned into U+FFFD. The
    # (^|[^\\])((\\\\)*) part skips an escaped backslash (\\ud800 is text, not a surrogate); the
    # second pass catches back-to-back escapes the first one stepped over.
    input="$(printf '%s' "$input" | sed -E \
      -e 's/(^|[^\\])((\\\\)*)\\u[dD][89a-fA-F][0-9a-fA-F]{2}/\1\2\\ufffd/g' \
      -e 's/(^|[^\\])((\\\\)*)\\u[dD][89a-fA-F][0-9a-fA-F]{2}/\1\2\\ufffd/g')"
    printf '%s' "$input" | jq -e "$gate" >/dev/null || return 0
  else
    [ "$rc" -eq 0 ] || return 0
  fi

  # Built-ins first: they are fast and always run. gitleaks is only asked when they found
  # nothing, so a slow gitleaks (and the hook timeout) can never let a built-in match through.
  kinds="$(printf '%s' "$input" | jq -r --argjson r '[]' "$SCAN")" || return 0
  if [ -z "$kinds" ] && command -v gitleaks >/dev/null 2>&1; then
    # stdin is a pipe, the report goes to stdout ("-"), --redact keeps values out of it.
    # It runs from / so a .gitleaks.toml in the project cannot silence it or block every prompt.
    # The user's own GITLEAKS_CONFIG still applies; a relative one is made absolute against this
    # session folder first, because the cd would change what it points to.
    cfg="${GITLEAKS_CONFIG:-}"
    case $cfg in "" | /*) ;; *) cfg="$PWD/$cfg" ;; esac
    g="$(printf '%s' "$input" | jq -j '.prompt' |
      (cd / || exit 0
       [ -z "$cfg" ] || export GITLEAKS_CONFIG="$cfg"
       gitleaks stdin --no-banner --redact --report-format json --report-path - --exit-code 0 2>/dev/null))" || g=""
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
