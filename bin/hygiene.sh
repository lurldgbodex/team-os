#!/usr/bin/env bash
# Repo hygiene check: run before every pull request (and in CI).
# Fails if any JSON is invalid, a script is not executable or does not parse,
# a policy rule is missing its explanation, or an agent/skill lacks frontmatter.
# Also fails if a knowledge page has no 'Last verified' line, and warns (does not fail)
# when that date is older than TEAM_OS_STALE_DAYS (default 90).
# Also fails if a routine file has no frontmatter, or its frontmatter has no title or description.

set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0
bad() { printf '✗ %s\n' "$*" >&2; fail=1; }

# 1. JSON files parse
while IFS= read -r f; do
  jq empty "$f" 2>/dev/null || bad "invalid JSON: ${f#"$ROOT"/}"
done < <(find "$ROOT" -name '*.json' -not -path '*/.git/*')

# 2. Shell scripts: executable and syntactically valid
while IFS= read -r f; do
  [ -x "$f" ] || bad "not executable: ${f#"$ROOT"/}"
  bash -n "$f" 2>/dev/null || bad "syntax error: ${f#"$ROOT"/}"
done < <(find "$ROOT" -name '*.sh' -not -path '*/.git/*')

# 3. Policy rules are explained and owned
for f in "$ROOT"/plugins/team-os/policy/rules/*.json; do
  jq -e '.id and .type and .rule and .why and .owner' "$f" >/dev/null 2>&1 \
    || bad "rule missing id/type/rule/why/owner: ${f#"$ROOT"/}"
  id="$(jq -r .id "$f" 2>/dev/null)"
  [ "$id" = "$(basename "$f" .json)" ] || bad "rule id does not match file name: ${f#"$ROOT"/}"
done

# 4. Agents and skills have frontmatter with name and description
for f in "$ROOT"/plugins/team-os/agents/*.md "$ROOT"/plugins/team-os/skills/*/SKILL.md; do
  head -1 "$f" | grep -q '^---$' || bad "no frontmatter: ${f#"$ROOT"/}"
  grep -q '^name:' "$f"        || bad "no name: ${f#"$ROOT"/}"
  grep -q '^description:' "$f" || bad "no description: ${f#"$ROOT"/}"
done

# 5. Every knowledge file is listed in the index
for f in "$ROOT"/plugins/team-os/knowledge/*.md; do
  b="$(basename "$f")"
  [ "$b" = "index.md" ] && continue
  grep -q "$b" "$ROOT/plugins/team-os/knowledge/index.md" || bad "knowledge file not in index.md: $b"
done

# 6. Plugin and marketplace versions agree
pv="$(jq -r .version "$ROOT/plugins/team-os/.claude-plugin/plugin.json")"
mv="$(jq -r '.plugins[0].version' "$ROOT/.claude-plugin/marketplace.json")"
[ "$pv" = "$mv" ] || bad "plugin.json version ($pv) != marketplace.json version ($mv)"

# 7. Knowledge pages say when they were last verified; warn when that is stale
# TEAM_OS_NOW (epoch seconds) and TEAM_OS_STALE_DAYS override the clock and the threshold.
now="${TEAM_OS_NOW:-$(date +%s)}"
stale_days="${TEAM_OS_STALE_DAYS:-90}"
check_age=1
case "$stale_days" in
  ''|*[!0-9]*) bad "TEAM_OS_STALE_DAYS must be a whole number of days: $stale_days"; check_age=0 ;;
esac
case "$now" in
  ''|*[!0-9]*) bad "TEAM_OS_NOW must be epoch seconds: $now"; check_age=0 ;;
esac
# Print the UTC-midnight epoch for a YYYY-MM-DD date (BSD date, then GNU date); fail if invalid.
# BSD goes first: GNU date has no -j, but on BSD -d sets the kernel DST value instead of parsing.
date_epoch() {
  local e
  # BSD date fills unparsed fields with the current time, so give it midnight explicitly.
  if e="$(date -u -j -f '%Y-%m-%d %H:%M:%S' "$1 00:00:00" +%s 2>/dev/null)"; then
    # BSD date silently normalises invalid dates (2026-13-45), so round-trip to check.
    [ "$(date -u -j -r "$e" +%Y-%m-%d 2>/dev/null)" = "$1" ] || return 1
    printf '%s\n' "$e"
    return 0
  fi
  date -u -d "$1" +%s 2>/dev/null
}
for f in "$ROOT"/plugins/team-os/knowledge/*.md; do
  b="$(basename "$f")"
  [ "$b" = "index.md" ] && continue
  rel="${f#"$ROOT"/}"
  # Template pages (frontmatter has `template: true`) are exempt.
  if [ "$(head -1 "$f")" = "---" ] \
     && awk 'NR>1 && /^---$/ {exit} NR>1 && /^template: true$/ {found=1} END {exit !found}' "$f"; then
    continue
  fi
  # First matching line outside ``` fenced code blocks (no {n} intervals or [:classes:]: old BSD/mawk awk lacks them).
  line="$(awk '/^```/ {fence = !fence; next} !fence && /^Last verified: [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] by [^ \t]/ {print; exit}' "$f")"
  if [ -z "$line" ]; then
    bad "knowledge page has no 'Last verified: YYYY-MM-DD by <owner>' line: $rel"
    continue
  fi
  d="${line#Last verified: }"; d="${d%% *}"
  if ! epoch="$(date_epoch "$d")"; then
    bad "knowledge page has an invalid 'Last verified' date ($d): $rel"
    continue
  fi
  [ "$check_age" -eq 1 ] || continue
  # Integer division truncates toward zero, so a date less than a day ahead (local date east of UTC) gives 0 and passes.
  age=$(( (now - epoch) / 86400 ))
  if [ "$age" -lt 0 ]; then
    bad "knowledge page has a 'Last verified' date in the future ($d): $rel"
    continue
  fi
  if [ "$age" -gt "$stale_days" ]; then
    printf '! %s\n' "knowledge page last verified $d ($age days ago, over $stale_days): $rel" >&2
  fi
done

# 8. Routine files have frontmatter with a non-empty title and description ("" and '' count as empty)
# Only lines between the opening and closing --- count. awk is kept to old BSD/mawk features.
for f in "$ROOT"/plugins/team-os/routines/*.md; do
  [ -e "$f" ] || continue
  rel="${f#"$ROOT"/}"
  res="$(awk '
    { sub(/\r$/, "") }
    NR == 1 { if ($0 != "---") { print "nofm"; done = 1; exit } ; next }
    /^---$/ { closed = 1; exit }
    /^title:[ \t]*[^ \t]/ && !/^title:[ \t]*(""|\047\047)[ \t]*$/ { t = 1 }
    /^description:[ \t]*[^ \t]/ && !/^description:[ \t]*(""|\047\047)[ \t]*$/ { d = 1 }
    END {
      if (done) exit
      if (NR == 0) { print "nofm"; exit }
      if (!closed) { print "unclosed"; exit }
      if (!t) print "notitle"
      if (!d) print "nodesc"
    }' "$f")"
  case "$res" in
    *nofm*)     bad "routine has no frontmatter: $rel"; continue ;;
    *unclosed*) bad "routine frontmatter is not closed with ---: $rel"; continue ;;
  esac
  case "$res" in *notitle*) bad "routine frontmatter has no title: $rel" ;; esac
  case "$res" in *nodesc*)  bad "routine frontmatter has no description: $rel" ;; esac
done

[ "$fail" -eq 0 ] && echo "✓ hygiene check passed"
exit "$fail"
