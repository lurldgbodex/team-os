#!/usr/bin/env bats

load test_helper

setup() {
  setup_sandbox
  # Fixed clock so the age checks never depend on the real date.
  # 1796126400 = 2026-12-01T12:00:00Z
  export TEAM_OS_NOW=1796126400
  unset TEAM_OS_STALE_DAYS
  K="$WORK_REPO/plugins/team-os/knowledge"
}
teardown() { teardown_sandbox; }

hygiene() { "$WORK_REPO/bin/hygiene.sh"; }

# Epoch seconds for midday UTC on the newest 'Last verified' date in the knowledge folder, matched
# as bin/hygiene.sh matches it (index.md and template pages skipped, ``` fences ignored). Never reads the real clock.
newest_verified_now() {
  local f d newest=""
  for f in "$K"/*.md; do
    [ "$(basename "$f")" = "index.md" ] && continue
    if [ "$(head -1 "$f")" = "---" ] \
       && awk 'NR>1 && /^---$/ {exit} NR>1 && /^template: true$/ {found=1} END {exit !found}' "$f"; then
      continue
    fi
    d="$(awk '/^```/ {fence = !fence; next} !fence && /^Last verified: [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] by [^ \t]/ {print $3; exit}' "$f")"
    if [[ "$d" > "$newest" ]]; then newest="$d"; fi
  done
  [ -n "$newest" ] || { echo "no 'Last verified' date found in $K" >&2; return 1; }
  jq -n --arg d "$newest" '$d + "T12:00:00Z" | fromdateiso8601'
}

# Replace the knowledge folder with an index plus one page, page.md, holding $1.
fixture_page() {
  rm -rf "$K"
  mkdir -p "$K"
  printf '# Index\n\n| `page.md` | test |\n' > "$K/index.md"
  printf '%s\n' "$1" > "$K/page.md"
}

@test "a page without a Last verified line fails and is named" {
  fixture_page "# Page"
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'Last verified"*"page.md"* ]]
}

@test "a malformed Last verified line fails" {
  fixture_page "Last verified: TODO"
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"page.md"* ]]
}

@test "an invalid Last verified date fails" {
  fixture_page "Last verified: 2026-13-45 by @x"
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid"*"page.md"* ]]
}

@test "a page verified 122 days ago passes with a warning" {
  fixture_page "Last verified: 2026-08-01 by @x"
  run hygiene
  [ "$status" -eq 0 ]
  [[ "$output" == *"last verified 2026-08-01 (122 days ago, over 90)"*"page.md"* ]]
}

@test "a page verified 10 days ago passes without a warning" {
  fixture_page "Last verified: 2026-11-21 by @x"
  run hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"last verified"* ]]
}

@test "a page verified exactly 90 days ago is not stale" {
  fixture_page "Last verified: 2026-09-02 by @x"
  run hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"last verified"* ]]
}

@test "TEAM_OS_STALE_DAYS raises the threshold" {
  fixture_page "Last verified: 2026-08-01 by @x"
  TEAM_OS_STALE_DAYS=200 run hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"last verified"* ]]
}

@test "a page verified in the future fails and is named" {
  fixture_page "Last verified: 2026-12-10 by @x"
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"date in the future (2026-12-10)"*"page.md"* ]]
}

@test "a page verified tomorrow (under a day ahead) still passes" {
  fixture_page "Last verified: 2026-12-02 by @x"
  run hygiene
  [ "$status" -eq 0 ]
}

@test "a Last verified line only inside a code block fails" {
  fixture_page $'# Page\n\n```\nLast verified: 2026-11-21 by @x\n```'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'Last verified"*"page.md"* ]]
}

@test "the Last verified line outside a code block is the one used" {
  fixture_page $'# Page\n\n```\nLast verified: 2026-01-01 by @x\n```\n\nLast verified: 2026-11-21 by @x'
  run hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"last verified"* ]]
}

@test "a non-numeric TEAM_OS_STALE_DAYS fails" {
  fixture_page "Last verified: 2026-11-21 by @x"
  TEAM_OS_STALE_DAYS=abc run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"TEAM_OS_STALE_DAYS must be a whole number of days: abc"* ]]
}

@test "a non-numeric TEAM_OS_NOW fails cleanly" {
  fixture_page "Last verified: 2026-11-21 by @x"
  TEAM_OS_NOW=soon run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"TEAM_OS_NOW must be epoch seconds: soon"* ]]
}

@test "a template page needs no Last verified line" {
  fixture_page $'---\ntemplate: true\n---\n# Template'
  run hygiene
  [ "$status" -eq 0 ]
}

@test "template: true in the body of a page with no frontmatter does not exempt it" {
  fixture_page $'# Page\n\ntemplate: true'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'Last verified"*"page.md"* ]]
}

@test "template: true in the body of a page whose frontmatter lacks it does not exempt it" {
  fixture_page $'---\nrepos: [a/b]\n---\n# Page\n\ntemplate: true'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no 'Last verified"*"page.md"* ]]
}

# Run hygiene on the sandbox copy of the real knowledge folder, with the clock pinned to its newest
# verified date so re-verifying a page can never put it in the future. Both real-folder tests use it.
run_real_folder_hygiene() {
  local now
  now="$(newest_verified_now)"
  TEAM_OS_NOW="$now" run hygiene
}

@test "the real knowledge folder passes" {
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"last verified"* ]]
}

@test "the real knowledge folder passes with a page verified later than the others" {
  printf '# Later page\n\nLast verified: 2030-01-01 by @someone\n' > "$K/later-page.md"
  printf '| `later-page.md` | test |\n' >> "$K/index.md"
  [ "$(newest_verified_now)" -eq 1893499200 ]  # 2030-01-01T12:00:00Z
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"in the future"* ]]
}

# Replace the sandbox routines folder with one file, r.md, holding $1.
fixture_routine() {
  R="$WORK_REPO/plugins/team-os/routines"
  rm -rf "$R"
  mkdir -p "$R"
  printf '%s\n' "$1" > "$R/r.md"
}

@test "a routine with a title and description passes" {
  fixture_routine $'---\ntitle: A routine\ndescription: Reports something.\nschedule: "1 2 * * 1"\n---\nBody'
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
}

@test "a routine with CRLF line endings is read like LF" {
  fixture_routine $'---\r\ntitle: A routine\r\ndescription: Reports something.\r\n---\r\nBody\r'
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
}

@test "a CRLF routine whose title is only a carriage return fails" {
  fixture_routine $'---\r\ntitle:\r\ndescription: Reports something.\r\n---\r'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no title"*"r.md"* ]]
}

@test "a routine without a title fails and is named" {
  fixture_routine $'---\ndescription: Reports something.\n---\nBody'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no title"*"r.md"* ]]
}

@test "a routine with an empty title fails" {
  fixture_routine $'---\ntitle:   \ndescription: Reports something.\n---\nBody'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no title"*"r.md"* ]]
}

@test "a routine with an empty quoted title fails" {
  fixture_routine $'---\ntitle: ""\ndescription: Reports something.\n---\nBody'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no title"*"r.md"* ]]
}

@test "a routine with an empty single-quoted description fails" {
  fixture_routine $'---\ntitle: A routine\ndescription: \'\'\n---\nBody'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no description"*"r.md"* ]]
}

@test "a routine whose quoted title has text passes" {
  fixture_routine $'---\ntitle: "PR digest"\ndescription: Reports something.\n---\nBody'
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
}

@test "a routine without a description fails and is named" {
  fixture_routine $'---\ntitle: A routine\n---\nBody'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no description"*"r.md"* ]]
}

@test "a title only in the body of a routine does not count" {
  fixture_routine $'---\ndescription: Reports something.\n---\ntitle: In the body'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no title"*"r.md"* ]]
}

@test "a routine with no frontmatter fails" {
  fixture_routine $'# A routine\n\ntitle: x\ndescription: y'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"no frontmatter"*"r.md"* ]]
}

@test "a routine with unclosed frontmatter fails" {
  fixture_routine $'---\ntitle: A routine\ndescription: Reports something.'
  run hygiene
  [ "$status" -eq 1 ]
  [[ "$output" == *"not closed"*"r.md"* ]]
}

@test "an empty routines folder passes" {
  mkdir -p "$WORK_REPO/plugins/team-os/routines"
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
}

@test "the real routines pass" {
  run_real_folder_hygiene
  [ "$status" -eq 0 ]
  [[ "$output" != *"routine"* ]]
}
