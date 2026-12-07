#!/usr/bin/env bats
# Ticket skills: the tracker rules must stay the same in all three skills. Read-only on the repo.

load test_helper

SKILLS_DIR="$REPO_ROOT/plugins/team-os/skills"
TICKET_SKILLS="create-ticket implement-ticket review-pr"

@test "no skill sources config.env" {
  run grep -rEn '(^|[`;&({|])[[:space:]]*(source|\.)[[:space:]]+["'"'"']?[^[:space:]]*config\.env' --include=SKILL.md "$SKILLS_DIR"
  [ "$status" -eq 1 ]
}

@test "ticket skills carry the same validation patterns and read command" {
  local s
  for s in $TICKET_SKILLS; do
    local f="$SKILLS_DIR/$s/SKILL.md"
    grep -qF '^[A-Z][A-Z0-9_]+$' "$f" || { echo "$s: project pattern missing"; return 1; }
    grep -qF '^[A-Za-z0-9.-]+$' "$f" || { echo "$s: site pattern missing"; return 1; }
    grep -qF '^[A-Z][A-Z0-9_]+-[0-9]+$' "$f" || { echo "$s: key pattern missing"; return 1; }
    grep -qF "sed -n 's/^TRACKER=//p'" "$f" || { echo "$s: TRACKER read missing"; return 1; }
  done
}

@test "ticket skills have a tracker step 0" {
  local s
  for s in $TICKET_SKILLS; do
    grep -qx '## 0. Tracker' "$SKILLS_DIR/$s/SKILL.md" || { echo "$s: no tracker heading"; return 1; }
  done
}
