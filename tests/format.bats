#!/usr/bin/env bats
# Format hook: runs the repo's own formatter on an edited file, only when the repo uses it.
# Formatters are stubs on a private PATH, so a real gofmt, dart or prettier is never run.

load test_helper

setup() {
  setup_sandbox
  HOOK="$REPO_ROOT/plugins/team-os/hooks/format.sh"
  W="$(cd "$SANDBOX" && pwd -P)"
  LOG="$W/calls.log"; : > "$LOG"
  mkdir -p "$W/sys" "$W/jqd" "$W/stubs"
  local t p
  for t in bash env git grep tr sed awk head wc cat dirname basename mktemp rm; do
    p="$(command -v "$t")" && ln -s "$p" "$W/sys/$t"
  done
  ln -s "$(command -v jq)" "$W/jqd/jq"
  # A stub logs "name|pwd|args", then does what STUB_MODE says: change (append to the
  # last argument), fail (print STUB_MSG, exit STUB_RC) or failraw (the same, with no
  # newline after the message).
  for t in gofmt dart prettier; do
    cat > "$W/stubs/$t" <<'STUB'
#!/usr/bin/env bash
echo "${0##*/}|$(pwd -P)|$*" >> "$STUB_LOG"
for last; do :; done
case "${STUB_MODE:-keep}" in
  change) echo formatted >> "$last" ;;
  fail) printf '%s\n' "$STUB_MSG" >&2; exit "$STUB_RC" ;;
  failraw) printf '%s' "$STUB_MSG" >&2; exit "$STUB_RC" ;;
esac
STUB
    chmod +x "$W/stubs/$t"
  done
  P="$W/stubs:$W/sys:$W/jqd"   # everything present
  R="$W/r"
  mkdir -p "$R"; git -C "$R" init -q
  export STUB_LOG="$LOG" STUB_MODE=change CLAUDE_PROJECT_DIR="$R"
}

teardown() { teardown_sandbox; }

# mk PATH...: create files (and their directories) under the repo.
mk() { local f; for f in "$@"; do mkdir -p "$(dirname "$R/$f")"; echo "x" > "$R/$f"; done; }
# local_prettier [DIR]: a stub prettier as DIR/node_modules/.bin/prettier
local_prettier() { mkdir -p "$R/${1:-.}/node_modules/.bin"; cp "$W/stubs/prettier" "$R/${1:-.}/node_modules/.bin/prettier"; }
# edit FILE [TOOL] [CWD]: run the hook as after an Edit (FILE as given).
edit() {
  jq -nc --arg p "$1" --arg t "${2:-Edit}" --arg c "${3:-$R}" \
    '{tool_name:$t, cwd:$c, hook_event_name:"PostToolUse", tool_input:{file_path:$p}}' > "$W/in.json"
  run env PATH="${PATHV:-$P}" "$HOOK" < "$W/in.json"
}
calls() { wc -l < "$LOG" | tr -d ' '; }
silent() { [ "$status" -eq 0 ] && [ -z "$output" ] && [ "$(calls)" -eq 0 ]; }
ctx() { printf '%s' "$output" | jq -r '.hookSpecificOutput | select(.hookEventName == "PostToolUse") | .additionalContext'; }
# ran: exit 0, no output (Claude Code itself reports a changed file), one call.
ran() { [ "$status" -eq 0 ] && [ -z "$output" ] && [ "$(calls)" -eq 1 ]; }

@test "go: formats the edited file only, and success is silent" {
  mk go.mod pkg/a.go pkg/b.go
  edit "$R/pkg/a.go"
  ran
  [ "$(cat "$LOG")" = "gofmt|$R/pkg|-w $R/pkg/a.go" ]
  [ "$(tail -n 1 "$R/pkg/a.go")" = formatted ] && [ "$(cat "$R/pkg/b.go")" = x ]
}

@test "dart: runs dart format on the file" {
  mk pubspec.yaml lib/a.dart
  edit "$R/lib/a.dart"
  ran
  [ "$(cat "$LOG")" = "dart|$R/lib|format $R/lib/a.dart" ]
}

@test "no formatter runs when the marker is missing" {
  mk a.go lib/a.dart src/a.ts; local_prettier
  edit "$R/a.go"; silent
  edit "$R/lib/a.dart"; silent
  edit "$R/src/a.ts"; silent
}

@test "no formatter runs when the tool is missing" {
  mk go.mod pubspec.yaml a.go lib/a.dart
  PATHV="$W/sys:$W/jqd" edit "$R/a.go"; silent
  PATHV="$W/sys:$W/jqd" edit "$R/lib/a.dart"; silent
}

@test "extensions match case-sensitively" {
  mk go.mod A.GO
  edit "$R/A.GO"; silent
}

@test "prettier: needs a config AND a local binary, never a global one" {
  mk a.ts
  edit "$R/a.ts"; silent                          # global stub on PATH, no config
  mk .prettierrc
  edit "$R/a.ts"; silent                          # config, but only a global prettier
  rm "$R/.prettierrc"; local_prettier
  edit "$R/a.ts"; silent                          # local binary, no config
}

@test "prettier: runs the local binary from the directory that holds node_modules" {
  mk packages/app/src/a.ts .prettierrc
  local_prettier packages/app
  edit "$R/packages/app/src/a.ts"
  ran
  [ "$(cat "$LOG")" = "prettier|$R/packages/app|--write --ignore-unknown $R/packages/app/src/a.ts" ]
}

@test "prettier: each config file name counts" {
  local n
  local_prettier; mk a.css
  for n in .prettierrc .prettierrc.json .prettierrc.json5 .prettierrc.yaml .prettierrc.yml .prettierrc.toml \
    .prettierrc.js .prettierrc.cjs .prettierrc.mjs .prettierrc.ts .prettierrc.cts .prettierrc.mts \
    prettier.config.js prettier.config.cjs prettier.config.mjs prettier.config.ts prettier.config.cts prettier.config.mts; do
    : > "$LOG"; mk "$n"
    edit "$R/a.css"
    [ "$(calls)" -eq 1 ] || { echo "not seen: $n"; return 1; }
    rm "$R/$n"
  done
}

@test "prettier: a package.json counts only with a top-level prettier key" {
  local_prettier; mk a.css
  echo '{"name":"x"}' > "$R/package.json"; edit "$R/a.css"; silent
  echo '{"name": broken' > "$R/package.json"; edit "$R/a.css"; silent
  echo '{"name":"x","prettier":{"semi":false}}' > "$R/package.json"; edit "$R/a.css"
  [ "$(calls)" -eq 1 ]
}

@test "a .go file in a prettier repo goes to gofmt, not prettier" {
  mk go.mod .prettierrc a.go; local_prettier
  edit "$R/a.go"
  [ "$(calls)" -eq 1 ] && [[ "$(cat "$LOG")" == gofmt\|* ]]
}

@test "a go file without go.mod is not handed to prettier" {
  mk .prettierrc a.go; local_prettier
  edit "$R/a.go"; silent
}

@test "nested module: go.mod in a subdirectory is found from a deeper file" {
  mk svc/go.mod svc/internal/x/a.go
  STUB_MODE=fail STUB_RC=2 STUB_MSG=bad edit "$R/svc/internal/x/a.go"
  [ "$(calls)" -eq 1 ]
  [[ "$(ctx)" == "Team OS format: gofmt could not format svc/internal/x/a.go (exit 2)."* ]]
}

@test "markers above the repo root are ignored" {
  echo x > "$W/go.mod"
  mk a.go
  edit "$R/a.go"; silent
}

@test "opt-out: .team-os-no-format file" {
  mk go.mod a.go .team-os-no-format
  edit "$R/a.go"; silent
}

@test "opt-out: the Format on edit line in CLAUDE.md or AGENTS.md" {
  local l f
  mk go.mod a.go
  for f in CLAUDE.md AGENTS.md; do
    for l in 'Format on edit: off' '- format ON edit: OFF' '* **Format on edit**: `off`' '**Format on edit:** off' $'Intro\n  Format on edit:   `Off`  '; do
      printf '%s\n' "$l" > "$R/$f"
      edit "$R/a.go"
      silent || { echo "not off: $f: $l"; return 1; }
    done
    rm "$R/$f"
  done
}

@test "opt-out: other values do nothing, and CLAUDE.md wins over AGENTS.md" {
  mk go.mod a.go
  echo 'Format on edit: on' > "$R/CLAUDE.md"
  edit "$R/a.go"; [ "$(calls)" -eq 1 ]
  echo 'Format on edit: off' > "$R/AGENTS.md"      # ignored: CLAUDE.md has the line
  : > "$LOG"; edit "$R/a.go"; [ "$(calls)" -eq 1 ]
  echo 'no setting here' > "$R/CLAUDE.md"          # no line: AGENTS.md decides
  : > "$LOG"; edit "$R/a.go"; silent
}

@test "failure: exit 0, error message with exit code and output" {
  mk go.mod a.go
  STUB_MODE=fail STUB_RC=2 STUB_MSG="a.go:3:1: expected declaration" edit "$R/a.go"
  [ "$status" -eq 0 ] && [ "$(calls)" -eq 1 ]
  [ "$(ctx)" = "Team OS format: gofmt could not format a.go (exit 2). The edit was kept. Output: a.go:3:1: expected declaration (This is often a syntax error in the file.)" ]
}

@test "failure: long output is cut to 5 lines and 600 characters" {
  local i msg=""
  mk go.mod a.go
  for i in 1 2 3 4 5 6 7 8; do msg="$msg"$'\n'"line$i"; done
  STUB_MODE=fail STUB_RC=2 STUB_MSG="${msg#?}" edit "$R/a.go"
  [[ "$(ctx)" == *line5* && "$(ctx)" != *line6* && "$(ctx)" == *"[truncated]"* ]]
  STUB_MODE=fail STUB_RC=2 STUB_MSG="$(head -c 3000 /dev/zero | tr '\0' z)" edit "$R/a.go"
  [ "${#output}" -lt 1000 ] && [[ "$(ctx)" == *"[truncated]"* ]]
  # A last line without a newline still counts as a line.
  STUB_MODE=failraw STUB_RC=2 STUB_MSG=$'line1\nline2\nline3\nline4\nline5\nline6' edit "$R/a.go"
  [[ "$(ctx)" == *line5* && "$(ctx)" != *line6* && "$(ctx)" == *"[truncated]"* ]]
  STUB_MODE=failraw STUB_RC=2 STUB_MSG=$'line1\nline2\nline3\nline4\nline5' edit "$R/a.go"
  [[ "$(ctx)" == *line5* && "$(ctx)" != *"[truncated]"* ]]
}

@test "the Write tool works, other tools are ignored" {
  mk go.mod a.go
  edit "$R/a.go" Read; silent
  edit "$R/a.go" Bash; silent
  edit "$R/a.go" Write
  [ "$(calls)" -eq 1 ]
}

@test "a relative path is resolved against cwd" {
  mk go.mod svc/a.go
  edit "a.go" Edit "$R/svc"
  [ "$(cat "$LOG")" = "gofmt|$R/svc|-w $R/svc/a.go" ]
}

@test "a path with spaces works" {
  mk "go.mod" "my dir/a b.go"
  STUB_MODE=fail STUB_RC=2 STUB_MSG=bad edit "$R/my dir/a b.go"
  [ "$(cat "$LOG")" = "gofmt|$R/my dir|-w $R/my dir/a b.go" ]
  [[ "$(ctx)" == "Team OS format: gofmt could not format my dir/a b.go (exit 2)."* ]]
}

@test "silent for a file outside git, a missing file or a directory" {
  mkdir -p "$W/plain"; echo x > "$W/plain/a.go"; echo x > "$W/plain/go.mod"
  edit "$W/plain/a.go"; silent
  mk go.mod
  edit "$R/missing.go"; silent
  edit "$R"; silent
}

@test "a symlinked file is never formatted, even one pointing outside the repo" {
  mk go.mod a.go
  mkdir -p "$W/outside"; echo x > "$W/outside/o.go"
  ln -s "$W/outside/o.go" "$R/link.go"; ln -s "$R/a.go" "$R/inside.go"
  edit "$R/link.go"; silent
  edit "$R/inside.go"; silent
  [ "$(cat "$W/outside/o.go")" = x ]
}

@test "a repo reached through a symlinked folder is formatted, with a path relative to its real root" {
  mkdir -p "$W/real/r2" "$W/gitstub"; git -C "$W/real/r2" init -q
  echo x > "$W/real/r2/go.mod"; echo x > "$W/real/r2/a.go"
  ln -s "$W/real" "$W/link"
  # Real git prints the physical root here, so a wrapper stands in for a git that
  # prints the root through the symlink (the macOS /tmp, /var case); the hook must
  # resolve it itself.
  cat > "$W/gitstub/git" <<STUB
#!/usr/bin/env bash
case "\$*" in *--show-toplevel*) printf '%s\n' "$W/link/r2" ;; *) exec "$(command -v git)" "\$@" ;; esac
STUB
  chmod +x "$W/gitstub/git"
  PATHV="$W/stubs:$W/gitstub:$W/sys:$W/jqd" edit "$W/link/r2/a.go"
  ran
  [ "$(cat "$LOG")" = "gofmt|$W/real/r2|-w $W/link/r2/a.go" ]
  : > "$LOG"
  PATHV="$W/stubs:$W/gitstub:$W/sys:$W/jqd" STUB_MODE=fail STUB_RC=2 STUB_MSG=bad edit "$W/link/r2/a.go"
  [[ "$(ctx)" == "Team OS format: gofmt could not format a.go (exit 2)."* ]]
}

@test "opt-out: off may be followed by a comment, punctuation or ordinary words, but not more letters" {
  mk go.mod a.go
  local l
  for l in 'Format on edit: off # noisy diffs' 'Format on edit: off.' 'Format on edit: `off` (see #12)' \
    'Format on edit: off because noisy' 'Format on edit: off for now' 'Format on edit: `off` for now' \
    '**Format on edit:** off for now' $'Format on edit: off\r'; do
    printf '%s\n' "$l" > "$R/CLAUDE.md"; edit "$R/a.go"; silent || { echo "not off: $l"; return 1; }
  done
  for l in 'Format on edit: offline' 'Format on edit: offset' 'Format on edit: on'; do
    : > "$LOG"
    printf '%s\n' "$l" > "$R/CLAUDE.md"; edit "$R/a.go"; [ "$(calls)" -eq 1 ] || { echo "not formatted: $l"; return 1; }
  done
}

@test "the temp file is removed, after success and after a failure" {
  mk go.mod a.go
  mkdir -p "$W/tmp"
  TMPDIR="$W/tmp" edit "$R/a.go"
  TMPDIR="$W/tmp" STUB_MODE=fail STUB_RC=2 STUB_MSG=bad edit "$R/a.go"
  [ "$(calls)" -eq 2 ] && [ -z "$(ls -A "$W/tmp")" ]
}

@test "silent exit 0 for invalid stdin and when jq is missing" {
  local s
  mk go.mod a.go
  for s in '' 'not json' '[]' '"x"' '{"tool_name":"Edit"}' '{"tool_name":"Edit","tool_input":{"file_path":5}}'; do
    run env PATH="$P" "$HOOK" <<< "$s"
    silent || { echo "not silent: $s"; return 1; }
  done
  PATHV="$W/stubs:$W/sys" edit "$R/a.go"; silent
}
