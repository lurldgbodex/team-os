#!/usr/bin/env bats
# Stop check: one nudge per code edit that no test command followed.

load test_helper

setup() {
  setup_sandbox
  HOOK="$REPO_ROOT/plugins/team-os/hooks/stop-check.sh"
  FIX="$REPO_ROOT/tests/fixtures/stop-check"
  PROJECT="$SANDBOX/proj"
  mkdir -p "$PROJECT"
  T="$SANDBOX/t.jsonl"
  SUB="$SANDBOX/t/subagents/agent-1.jsonl"
  mkdir -p "${SUB%/*}"
  : > "$T"
  SID=s1 ACTIVE=false BG='[]'
  export CLAUDE_PROJECT_DIR="$PROJECT"
}

teardown() {
  teardown_sandbox
}

ts() { printf '2026-01-01T10:00:%02d.000Z' "$1"; }

# add_edit SEC ID PATH [TOOL] [FILE]
add_edit() {
  jq -nc --arg t "$(ts "$1")" --arg i "$2" --arg p "$3" --arg n "${4:-Edit}" \
    '{type:"assistant",timestamp:$t,message:{content:[{type:"tool_use",id:$i,name:$n,input:{file_path:$p}}]}}' >> "${5:-$T}"
}
# add_bash SEC ID COMMAND [FILE]
add_bash() {
  jq -nc --arg t "$(ts "$1")" --arg i "$2" --arg c "$3" \
    '{type:"assistant",timestamp:$t,message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}' >> "${4:-$T}"
}
# add_fail SEC ID [FILE]: a failed tool result
add_fail() {
  jq -nc --arg t "$(ts "$1")" --arg i "$2" \
    '{type:"user",timestamp:$t,message:{content:[{type:"tool_result",tool_use_id:$i,is_error:true,content:"boom"}]}}' >> "${3:-$T}"
}

# Run the hook on the transcript TP (default $T); prints stdout.
stop() {
  jq -nc --arg tp "${TP:-$T}" --arg sid "$SID" --arg cwd "$PROJECT" --argjson act "$ACTIVE" --argjson bg "$BG" \
    '{session_id:$sid,transcript_path:$tp,cwd:$cwd,hook_event_name:"Stop",stop_hook_active:$act,background_tasks:$bg}' | "$HOOK"
}

silent() { [ "$status" -eq 0 ] && [ -z "$output" ]; }
nudged() {
  [ "$status" -eq 0 ] && [ "${#lines[@]}" -eq 1 ] \
    && printf '%s' "$output" | jq -e '.hookSpecificOutput.hookEventName == "Stop" and (.hookSpecificOutput.additionalContext | startswith("Team OS stop check:"))' >/dev/null
}

# Is CMD, run right after an edit, seen as a test run? ("yes" or "no")
counts() {
  : > "$T"; rm -rf "$CLAUDE_HOME/team-os/stop-check"
  add_edit 1 e1 src/x.go; add_bash 2 b1 "$1"
  [ -z "$(stop)" ] && echo yes || echo no
}

@test "fixture: a code edit with no test run gives one nudge" {
  TP="$FIX/edit-no-test.jsonl" run stop
  nudged
}

@test "fixture: go test after the edit is silent" {
  TP="$FIX/edit-then-test.jsonl" run stop
  silent
}

@test "fixture: a doc-only edit is silent" {
  TP="$FIX/md-only.jsonl" run stop
  silent
}

@test "fixture: stop_hook_active true is silent" {
  ACTIVE=true TP="$FIX/edit-no-test.jsonl" run stop
  silent
}

@test "a test run before the last edit still nudges" {
  add_edit 1 e1 src/x.go; add_bash 2 b1 "go test ./..."; add_edit 3 e2 src/y.go
  run stop
  nudged
}

@test "a failed edit does not count" {
  add_edit 1 e1 src/x.go; add_fail 2 e1
  run stop
  silent
}

@test "the Write tool counts, and a failed later edit leaves the earlier one" {
  add_edit 1 e1 src/new.py Write; add_edit 2 e2 src/y.py; add_fail 3 e2
  run stop
  nudged
}

@test "files outside the project do not count" {
  add_edit 1 e1 "$SANDBOX/proj-other/x.go"; add_edit 2 e2 /etc/x.go
  run stop
  silent
  add_edit 3 e3 "$PROJECT/x.go"
  run stop
  nudged
}

@test "edits under the Claude home do not count, unless the project is in it" {
  mkdir -p "$PROJECT/.claude" "$CLAUDE_HOME/proj"
  add_edit 1 e1 "$PROJECT/.claude/x.txt"
  CLAUDE_HOME="$PROJECT/.claude" run stop
  silent
  : > "$T"; add_edit 1 e1 "$CLAUDE_HOME/proj/x.txt"
  CLAUDE_PROJECT_DIR="$CLAUDE_HOME/proj" run stop
  nudged
}

@test "a symlinked project root is accepted in either spelling" {
  ln -s "$PROJECT" "$SANDBOX/link"
  add_edit 1 e1 "$SANDBOX/link/x.go"
  CLAUDE_PROJECT_DIR="$SANDBOX/link" run stop
  nudged
  rm -rf "$CLAUDE_HOME/team-os"
  : > "$T"; add_edit 1 e1 "$PROJECT/x.go"
  CLAUDE_PROJECT_DIR="$SANDBOX/link" run stop
  nudged
}

@test "the project root is the git top-level of the project dir" {
  git -C "$PROJECT" init -q
  mkdir -p "$PROJECT/sub"
  add_edit 1 e1 "$PROJECT/other/x.go"
  CLAUDE_PROJECT_DIR="$PROJECT/sub" run stop
  nudged
}

@test "doc extensions are skipped in any case, .txt counts as code" {
  for f in a.md a.MDX a.Rst a.adoc; do : > "$T"; add_edit 1 e1 "$f"; run stop; silent; done
  : > "$T"; add_edit 1 e1 notes.txt
  run stop
  nudged
}

@test "the repo's own test command counts from CLAUDE.md and AGENTS.md" {
  printf '# P\n- **Test command:** `make verify-all`\n' > "$PROJECT/CLAUDE.md"
  [ "$(counts 'make verify-all')" = yes ]
  [ "$(counts 'cd x && make verify-all -j2')" = yes ]
  [ "$(counts 'make verify-allx')" = no ]
  rm "$PROJECT/CLAUDE.md"
  printf 'test command: `./ci/check`\n' > "$PROJECT/AGENTS.md"
  [ "$(counts './ci/check')" = yes ]
  [ "$(counts 'bash -e ./ci/check --fast')" = yes ]
}

@test "without a Test command line the same command does not count" {
  printf '# P\nno such line\n' > "$PROJECT/CLAUDE.md"
  [ "$(counts 'make verify-all')" = no ]
}

@test "regex characters in the repo command are literal" {
  printf 'Test command: `ci.sh (a|b) [x]+`\n' > "$PROJECT/CLAUDE.md"
  [ "$(counts 'ci.sh (a|b) [x]+')" = yes ]
  [ "$(counts 'ciXsh a x')" = no ]
}

@test "a repo command that is only quoted text, or a label without a colon, is ignored" {
  printf 'Test command: `"my script"`\n' > "$PROJECT/CLAUDE.md"
  [ "$(counts 'cd x && ls')" = no ]
  printf 'Test commands live in `ls`\n' > "$PROJECT/CLAUDE.md"
  [ "$(counts 'ls')" = no ]
}

@test "commands that run tests count" {
  local c
  while IFS= read -r c; do
    [ "$(counts "$c")" = yes ] || { echo "should count: $c"; return 1; }
  done <<'LIST'
go test ./...
cd sub && go test ./...
FOO=1 time go test ./pkg
timeout 60 go test ./...
sudo -n true; make test
make test
make -C dir test-unit
make ci
npm test
npm t
npm run test:unit
pnpm --silent run test
yarn test
bun test
flutter test
dart test
bats tests/x.bats
./node_modules/.bin/bats tests
./mvnw -q verify
mvn clean test
./gradlew :app:test
gradle check
npx jest --watch
pnpm exec vitest run
node_modules/.bin/jest
bin/test.sh
bash ./tests.sh
sh scripts/run-tests.sh
out="$(bin/test.sh 2>&1)"
x=$(go test ./...)
git status | grep x; npm test
for d in a b; do go test ./$d; done
if ! make test; then echo failed; fi
LIST
}

@test "a heredoc body is text, the commands around it still count" {
  local body=$'<<\'EOF\'\nTested with `go test ./...`\ngo test ./...\nEOF'
  [ "$(counts "gh pr create --body-file - $body")" = no ]
  [ "$(counts "cat > x.go $body"$'\ngo test ./...')" = yes ]
  [ "$(counts "cat > x.go && go test ./... $body")" = yes ]
  # No closing word, for example because it is past the 8000 character cut.
  [ "$(counts $'cat > x.go <<EOF\ngo test ./...\nmore')" = no ]
  # A here-string is not a heredoc.
  [ "$(counts $'cat <<< word\ngo test ./...')" = yes ]
}

@test "<< inside quotes or arithmetic is not a heredoc" {
  local c
  while IFS= read -r c; do
    [ "$(counts "$c"$'\ngo test ./...')" = yes ] || { echo "should count: $c"; return 1; }
  done <<'LIST'
git commit -m "docs: explain <<EOF handling"
echo "a << b"
grep '<<EOF' f
x=$((a << b))
x=$(( (a + 1) << b ))
LIST
  # A quoted string over several lines.
  [ "$(counts $'git commit -m "line one\nexplain <<EOF here\n"\ngo test ./...')" = yes ]
  # A heredoc that starts first owns the quotes in its body.
  [ "$(counts $'cat <<EOF\ndon\'t "stop\nEOF\ngo test ./...')" = yes ]
  [ "$(counts $'cat <<EOF\ndon\'t go test ./...\nEOF')" = no ]
  # What follows a heredoc opener keeps its quote handling.
  [ "$(counts $'cat <<EOF | grep "go test"\nx\nEOF')" = no ]
  [ "$(counts $'cat <<EOF && go test ./...\nx\nEOF')" = yes ]
}

@test "a heredoc inside a quoted \$(...) is text, as in a commit or PR body" {
  [ "$(counts $'gh pr create --body "$(cat <<\'EOF\'\nTested with `go test ./...`\nEOF\n)"')" = no ]
  [ "$(counts $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\ngo test ./...\nEOF\n)"')" = no ]
  [ "$(counts $'git commit -m "$(cat <<\'EOF\'\nfix: x\nEOF\n)" && go test ./...')" = yes ]
}

@test "heredoc delimiters may use other word characters, and CRLF line ends" {
  local d
  for d in "END-X" "END.X" "'END-X'" '"END.X"' "E+1" "_9"; do
    local w="${d//[\'\"]/}"
    [ "$(counts "cat <<$d"$'\nx\n'"$w"$'\ngo test ./...')" = yes ] || { echo "after: $d"; return 1; }
    [ "$(counts "cat <<$d"$'\ngo test ./...\n'"$w")" = no ] || { echo "body: $d"; return 1; }
    [ "$(counts "cat <<-$d"$'\nx\n\t'"$w"$'\ngo test ./...')" = yes ] || { echo "tab: $d"; return 1; }
  done
  [ "$(counts $'cat <<EOF\r\nx\r\nEOF\r\ngo test ./...')" = yes ]
  [ "$(counts $'cat <<EOF\r\ngo test ./...\r\nEOF\r\n')" = no ]
  [ "$(counts $'cat <<EOF\r\ngo test ./...\r\nmore\r\n')" = no ]
}

@test "a test command on a later line counts" {
  [ "$(counts $'echo a\ngo test ./...')" = yes ]
}

@test "mentions and near misses do not count" {
  local c
  while IFS= read -r c; do
    [ "$(counts "$c")" = no ] || { echo "should not count: $c"; return 1; }
  done <<'LIST'
grep "go test" README.md
echo "npm test"
git commit -m "run go test"
git commit -m "x; go test"
echo 'make test'
make testdata
make -C test_data build
npm install
npm run lint
npm run testdata
go vet ./...
go build ./...
mvn package
gradle build
cat test.sh
vim bin/test.sh
ls tests.sh
mytest.sh
bats-core --version
jestify x
LIST
}

@test "a subagent edit with no test run nudges" {
  add_edit 1 e1 src/x.go Edit "$SUB"
  run stop
  nudged
}

@test "a main edit then a subagent test run is silent" {
  add_edit 1 e1 src/x.go; add_bash 2 b1 "go test ./..." "$SUB"
  run stop
  silent
}

@test "a subagent test run before a later main edit nudges" {
  add_bash 1 b1 "go test ./..." "$SUB"; add_edit 2 e1 src/x.go
  run stop
  nudged
}

@test "a running subagent is silent, a running shell is not" {
  add_edit 1 e1 src/x.go
  BG='[{"id":"a","type":"subagent","status":"running"}]' run stop
  silent
  BG='[{"id":"b","type":"shell","status":"running"},{"id":"a","type":"subagent","status":"done"}]' run stop
  nudged
}

@test "the same edit nudges once, a newer edit nudges again" {
  add_edit 1 e1 src/x.go
  run stop; nudged
  run stop; silent
  add_edit 2 e2 src/y.go
  run stop; nudged
}

@test "the claim file is named session.edit and is empty" {
  add_edit 1 toolu_9 src/x.go
  run stop
  nudged
  local d="$CLAUDE_HOME/team-os/stop-check"
  [ -f "$d/s1.toolu_9" ] && [ ! -s "$d/s1.toolu_9" ]
  [ "$(ls "$d")" = s1.toolu_9 ]
}

@test "an edit id that is not a plain name is silent" {
  add_edit 1 'a/../b' src/x.go
  run stop
  silent
  add_edit 2 'x y' src/y.go
  run stop
  silent
  [ ! -e "$CLAUDE_HOME/team-os/b" ] && [ -z "$(ls "$CLAUDE_HOME/team-os/stop-check" 2>/dev/null)" ]
}

@test "simultaneous stops on one edit give exactly one nudge" {
  add_edit 1 e1 src/x.go
  local i n=0
  for i in 1 2 3 4 5; do
    stop > "$SANDBOX/out$i" &
  done
  wait
  for i in 1 2 3 4 5; do
    [ -s "$SANDBOX/out$i" ] && n=$((n + 1))
  done
  [ "$n" -eq 1 ]
}

@test "a claim for the edit still in use is refreshed, not pruned and repeated" {
  local d="$CLAUDE_HOME/team-os/stop-check"
  mkdir -p "$d"; : > "$d/s1.e1"
  touch -t 202001010000 "$d/s1.e1"
  add_edit 1 e1 src/x.go
  run stop
  silent
  [ -f "$d/s1.e1" ] && [ -z "$(find "$d" -name s1.e1 -mtime +1)" ]
}

@test "old state files are pruned, fresh ones kept" {
  local d="$CLAUDE_HOME/team-os/stop-check"
  mkdir -p "$d"; : > "$d/old"; : > "$d/fresh"
  touch -t 202001010000 "$d/old"
  add_edit 1 e1 src/x.go
  run stop
  [ ! -e "$d/old" ] && [ -e "$d/fresh" ]
}

@test "without jq the hook is silent" {
  local bin="$SANDBOX/bin" t
  mkdir -p "$bin"
  for t in bash cat find git grep mkdir rm sort; do ln -s "$(command -v $t)" "$bin/$t"; done
  add_edit 1 e1 src/x.go
  ln -s "$(command -v jq)" "$SANDBOX/jq"
  printf '{"session_id":"s1","transcript_path":"%s","cwd":"%s"}' "$T" "$PROJECT" > "$SANDBOX/in.json"
  run env PATH="$bin" "$BASH" "$HOOK" < "$SANDBOX/in.json"
  silent
  run env PATH="$bin:$SANDBOX" "$BASH" "$HOOK" < "$SANDBOX/in.json"
  nudged   # control: the same call nudges once jq is reachable
}

@test "a missing or unreadable transcript is silent" {
  TP="$SANDBOX/none.jsonl" run stop
  silent
  TP="$SANDBOX" run stop
  silent
  TP="" run stop
  silent
}

@test "broken lines and odd shapes do not hide a valid edit" {
  printf '%s\n' '{"type":"assistant","timestamp":"2026-01-01T10:00:00.000Z","message":{"cont' 'not json' '[1,2]' '"str"' '' \
    '{"type":"user","message":"plain string"}' '{"type":"assistant","message":{"content":"text"}}' \
    '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t0","name":"Edit"},{"type":"tool_use","name":"Bash","input":"x"},7,null]}}' \
    '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Write","input":{"file_path":"src/z.go"}}]}}' > "$T"
  run stop
  nudged
}

@test "invalid stdin and a bad session id are silent" {
  add_edit 1 e1 src/x.go
  run bash -c "echo 'not json' | '$HOOK'"
  silent
  run bash -c "echo '[]' | '$HOOK'"
  silent
  for SID in '../x' 'a/b' ''; do
    run stop
    silent
  done
  [ ! -e "$CLAUDE_HOME/team-os/x" ]
}

@test "an unwritable state dir is silent, so a nudge can never repeat" {
  mkdir -p "$CLAUDE_HOME/team-os"
  : > "$CLAUDE_HOME/team-os/stop-check"
  add_edit 1 e1 src/x.go
  run stop
  silent
}
