#!/usr/bin/env bash
# Stop hook: nudge once when code was edited but no test command ran after.
#
# Claude Code sends JSON on stdin when Claude is about to stop:
#   { "session_id", "transcript_path", "cwd", "stop_hook_active",
#     "background_tasks": [{ "type", "status", ... }], ... }
# We either print nothing or ONE nudge (additionalContext, see nudge()) and we
# ALWAYS exit 0. Anything unexpected fails open and silent: this hook must
# never get in the way of stopping.
#
# How it decides:
#   1. Read the main transcript and the subagent transcripts (their tool calls
#      are not in the main one) and order the events by timestamp.
#   2. The last "code edit" is an Edit/Write that did not fail, inside the
#      project, on a file that is not prose docs (*.md, *.mdx, *.rst, *.adoc).
#   3. A "test run" is a Bash command AFTER that edit which runs a known test
#      command (see test_pattern). Its result is ignored on purpose: a failing
#      run still counts, judging results is not this hook's job.
#   4. If there is no test run, nudge, but only once per edit: the nudge is
#      claimed by creating an empty file named <session_id>.<edit id>, so a
#      second stop on the same edit (even a simultaneous one) is silent.
#
# The test-command match is a modest pattern, not a shell parser (guard.sh
# explains why we avoid parsers). It looks at command position (start, a line,
# after ; & | ( or a backtick, after VAR=x and wrappers such as time or sudo)
# on the command with heredoc bodies and quoted text removed, because a PR body
# that mentions a test command is not a test run. Known limits: quoted script
# paths with variables and bash -c "..." are not recognised, and only the first
# 8000 characters are checked (these cost an extra nudge). A command the guard
# or the engineer blocked still counts as a run (that misses a nudge).
#
# A repo can add its own command with a first line like this in CLAUDE.md
# (else AGENTS.md) at the project root:   Test command: `make verify`

set -u
exec 2>/dev/null   # fail open without noise

# The output shape lives here only, so switching to a hard block later (a
# "decision":"block" answer) is a one-function change.
nudge() {
  jq -nc '{hookSpecificOutput: {hookEventName: "Stop", additionalContext:
    "Team OS stop check: code files were edited but no test command has run since the last edit. Please run the repo'"'"'s tests, or say briefly why not (for example no tests apply)."}}'
}

# Stage 1, per transcript file: keep only small event records. Parsing is per
# line and tolerant, so one broken or oddly shaped line costs only itself.
# k: e = Edit/Write call, b = Bash call, x = a failed tool result.
read -r -d '' EXTRACT <<'EOF'
input_line_number as $n
| (fromjson? | objects) as $e
| (($e.timestamp | strings) // "") as $t
| ($e.message.content? | arrays | .[] | objects) as $b
| if $b.type == "tool_use" then
    ($b.id | strings) as $id
    | if ($b.name == "Edit" or $b.name == "Write") then
        ($b.input.file_path? | strings) as $p
        | {t: $t, f: $f, n: $n, k: "e", i: $id, p: $p}
      elif $b.name == "Bash" then
        ($b.input.command? | strings) as $c
        | {t: $t, f: $f, n: $n, k: "b", c: $c[0:8000]}
      else empty end
  elif $b.type == "tool_result" and $b.is_error == true then
    ($b.tool_use_id | strings) as $id | {t: $t, f: $f, n: $n, k: "x", i: $id}
  else empty end
EOF

# Stage 2, over the small records of all files: find the last code edit and
# whether a test command follows it. Prints the edit id and true/false.
read -r -d '' DECIDE <<'EOF'
# A relative path counts as inside the project (Claude Code normally sends
# absolute ones).
def code($roots; $excl):
  (test("\\.(md|mdx|rst|adoc)$"; "i") | not)
  and (if startswith("/") then
         (. as $p | any($roots[]; . as $r | $p | startswith($r + "/")))
         and (. as $p | any($excl[]; . as $x | $p | startswith($x + "/")) | not)
       else true end);

# Drop heredoc bodies (up to the end if the closing word is missing), quoted
# text and $((...)) arithmetic (data, no commands), but keep the rest of the
# heredoc's first line, what a quoted $(...) would run (normalised the same way,
# so a "$(cat <<'EOF' ...)" commit or PR body stays text) and plain quoted words
# such as paths, so out="$(bin/test.sh 2>&1)" still counts. One left-to-right
# pass, so whichever starts first wins: a quote swallows a "<<" inside it, and
# a heredoc swallows the quotes in its body (an apostrophe in prose is fine).
# A heredoc word is any run of non-space, non-metacharacters, quoted or not;
# the closing line is that word alone (leading blanks allowed for <<- and <<,
# a trailing \r allowed for CRLF).
def norm:
  gsub("\\\\\n"; " ")
  | gsub("(?<a>\\$\\(\\((?:[^()]|\\((?:[^()])*\\))*\\)\\))"
      + "|\"(?<d>(?:[^\"\\\\]|\\\\.)*)\"|'(?<s>[^']*)'"
      + "|(?<!<)<<-?[ \\t]*[\"']?(?<w>[^\\s;&|<>()\"']+)[\"']?(?<r>[^\n]*)\n(?:(?:[^\n]*\n)*?[ \\t]*\\k<w>\\r?(?=\n|$)|[\\s\\S]*)";
      if .a != null then " "
      elif .r != null then (.r | norm)
      else
        (.d // .s // "") as $q
        | if ($q | test("^[A-Za-z0-9_./:@+=-]+$")) then $q
          elif .d != null then ([$q | scan("\\$\\(([^)]*)\\)") | "\n" + (.[0] | norm)] | join(""))
          else "" end
      end);

def lit: explode
  | map(. as $c | if ([92,94,36,46,124,63,42,43,40,41,91,93,123,125] | index($c)) then [92, $c] else [$c] end)
  | add // [] | implode;

def pos: "(?:^|[\n;&|(`])\\s*";
def wrap: "(?:(?:[A-Za-z_][A-Za-z0-9_]*=[^\\s;&|()]*|if|then|else|while|until|do|!|time|env|sudo|exec|command|npx|bunx|nohup|timeout(?:\\s+-\\S+)*\\s+[0-9.]+[smhd]?)\\s+)*";
def shell: "(?:(?:ba|z)?sh\\s+(?:-\\S+\\s+)*)?";
def eow: "(?=\\s|$|[;&|)`])";
def pth: "(?:[^\\s;&|()<>]*/)?";
def rest: "(?:\\s[^;&|\n()]*?)?";
def test_pattern: pos + wrap + "(?:" + ([
  "make" + rest + "\\s(?:test|ci)(?:[-:][^\\s;&|()]*)?",
  "(?:npm|pnpm|yarn|bun)(?:\\s+-\\S+)*(?:\\s+run)?(?:\\s+-\\S+)*\\s+(?:test(?::[^\\s;&|()]*)?|t)",
  "(?:go|flutter|dart)\\s+test",
  pth + "bats",
  pth + "(?:mvn|mvnw)" + rest + "\\s(?:test|verify)",
  pth + "(?:gradle|gradlew)" + rest + "\\s(?:[A-Za-z0-9_-]*:)*(?:test|check)",
  "(?:(?:pnpm|yarn)(?:\\s+(?:exec|dlx))?\\s+)?" + pth + "(?:jest|vitest)",
  shell + pth + "(?:test|tests|run-tests|run_tests)\\.sh"
] | join("|")) + ")" + eow;

def runs_tests($rc):
  norm as $c
  | ($rc | norm) as $own   # empty when the repo command is only quoted text
  | ($c | test(test_pattern))
    or (($own | test("\\S")) and ($c | test(pos + wrap + shell + ($own | lit) + eow)));

sort_by([.t, .f, .n]) | to_entries | map(.value + {j: .key}) as $ev
| (reduce ($ev[] | select(.k == "x")) as $x ({}; .[$x.i] = true)) as $bad
| ($roots | split("\n") | map(select(. != "") | sub("/+$"; ""))) as $r
| ($excl | split("\n") | map(select(. != "") | sub("/+$"; ""))) as $x
| [$ev[] | select(.k == "e" and ($bad[.i] | not) and (.p | code($r; $x)))] | last as $le
| if $le == null then empty else
    $le.i, any($ev[]; .k == "b" and .j > $le.j and (.c | runs_tests($rc)))
  end
EOF

# First "Test command: `...`" line of a file, as the bare command. The label is
# case-insensitive, a list marker and ** bold around it are fine.
repo_test_command() {
  local line rest
  line="$(grep -i -m1 -E '^[[:space:]]*([-*+][[:space:]]+)?(\*\*)?test command(\*\*)?:' "$1")" || return 1
  case "$line" in *'`'*'`'*) ;; *) return 1 ;; esac
  rest="${line#*\`}"
  printf '%s' "${rest%%\`*}"
}

# A realpath-style alias: if $1 (logical) resolves to a different physical
# path, print the physical one. Handles /tmp -> /private/tmp on macOS.
physical() { (cd "$1" && pwd -P); }

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local input sid tp cwd base top phys pbase suffix ch roots excl rc f idx res id tested dir claim
  input="$(cat)"
  printf '%s' "$input" | jq -e 'type == "object"' >/dev/null || return 0
  printf '%s' "$input" | jq -e '.stop_hook_active == true' >/dev/null && return 0
  # A running subagent is still working: it is not the end of the session.
  printf '%s' "$input" | jq -e '[.background_tasks | arrays | .[] | objects
    | select(.type == "subagent" and .status == "running")] | length > 0' >/dev/null && return 0

  sid="$(printf '%s' "$input" | jq -r '(.session_id | strings) // empty')"
  tp="$(printf '%s' "$input" | jq -r '(.transcript_path | strings) // empty')"
  cwd="$(printf '%s' "$input" | jq -r '(.cwd | strings) // empty')"
  # The id names a file, so only plain names are accepted (no ../).
  [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || return 0
  [ -n "$tp" ] && [ -f "$tp" ] && [ -r "$tp" ] || return 0

  base="${CLAUDE_PROJECT_DIR:-${cwd:-$PWD}}"
  [ -d "$base" ] || return 0
  top="$(git -C "$base" rev-parse --show-toplevel 2>/dev/null)" || top="$base"
  phys="$(physical "$top")" || return 0
  roots="$top"$'\n'"$phys"
  # Also accept the logical spelling of the root (a symlinked CLAUDE_PROJECT_DIR).
  pbase="$(physical "$base")" || pbase=""
  suffix="${pbase#"$phys"}"
  if [ "$pbase" = "$phys$suffix" ] && [ "${base%"$suffix"}$suffix" = "$base" ]; then
    roots="$roots"$'\n'"${base%"$suffix"}"
  fi

  # Our own state dir is not code, unless the project itself lives in it.
  ch="${CLAUDE_HOME:-$HOME/.claude}"
  excl="$ch"
  [ -d "$ch" ] && excl="$excl"$'\n'"$(physical "$ch")"
  while IFS= read -r f; do
    case "$f/" in "$ch/"*) excl="" ;; esac
  done <<< "$roots"

  rc=""
  for f in CLAUDE.md AGENTS.md; do
    [ -f "$phys/$f" ] && rc="$(repo_test_command "$phys/$f")" && break
    rc=""
  done

  # Main transcript is file 0, subagent transcripts follow (paths may have spaces).
  idx=0
  res="$({
    jq -R -c --argjson f 0 "$EXTRACT" "$tp"
    while IFS= read -r f; do
      idx=$((idx + 1))
      jq -R -c --argjson f "$idx" "$EXTRACT" "$f"
    done < <(find "${tp%.jsonl}/subagents" -type f -name 'agent-*.jsonl' 2>/dev/null | sort)
  } | jq -s -r --arg roots "$roots" --arg excl "$excl" --arg rc "$rc" "$DECIDE")" || return 0

  { IFS= read -r id; IFS= read -r tested; } <<< "$res"
  [ -n "$id" ] && [ "$tested" = "false" ] || return 0

  # The id names a file too (same rule as the session id).
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || return 0
  dir="${CLAUDE_HOME:-$HOME/.claude}/team-os/stop-check"
  claim="$dir/$sid.$id"
  mkdir -p "$dir" || return 0
  # Touch an existing claim BEFORE pruning: a session resumed after 7 days must
  # keep its record (else the same edit would be nudged again), and the
  # refreshed file is then no longer old enough to be pruned.
  touch -c "$claim"
  find "$dir" -maxdepth 1 -type f -mtime +7 -exec rm -f {} + 2>/dev/null
  # Claim the nudge by creating the file: only one of several simultaneous
  # stops can succeed. If we cannot create it (taken, or the dir is not
  # writable) we must not nudge, or it could repeat on every stop.
  ( set -o noclobber; : > "$claim" ) || return 0
  nudge
}

main
exit 0
