#!/usr/bin/env bash
# PostToolUse hook: run the repo's own formatter on the file Claude just edited.
#
# Claude Code sends JSON on stdin after a SUCCESSFUL Edit or Write:
#   { "tool_name", "cwd", "tool_input": { "file_path": "/abs/x.go", ... }, ... }
# We print nothing, or ONE JSON message when the formatter fails (see report()),
# and ALWAYS exit 0.
# Anything unexpected fails open and silent: formatting must never get in the
# way of an edit. The edit itself is never undone, even if the formatter fails.
#
# A formatter runs only when the repo clearly uses it (CI would produce the
# same result): the file is in a git work tree and
#   *.go     a go.mod above it and gofmt on PATH
#   *.dart   a pubspec.yaml above it and dart on PATH
#   others   a prettier config above it and a LOCAL node_modules/.bin/prettier.
#            Never a global prettier or npx: another version than CI's would
#            cause drift, and npx can reach the network.
# "Above" means walking up from the file's directory to the repo root, never
# past it. Files outside git are never formatted. A file that is itself a symlink
# is skipped; a file in a symlinked folder is resolved to its real path and the
# repo it lives in decides. A hard link cannot be detected cheaply and portably,
# so one to a file outside the repo is formatted.
#
# Opt out with an empty .team-os-no-format file at the repo root, or a line
# like this in CLAUDE.md (else AGENTS.md) at the root:   Format on edit: off
#
# A successful format is silent: Claude Code itself tells Claude that a
# PostToolUse hook modified the file and to read it before editing that region
# again (seen in a real session, Claude Code 2.1.333).

set -u
exec 2>/dev/null   # fail open without noise (the formatter's stderr is captured explicitly)

# The output shape lives here only.
report() {
  jq -nc --arg m "Team OS format: $1" '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $m}}'
}

# A realpath-style alias, as in stop-check.sh: the physical path of a directory.
physical() { (cd "$1" && pwd -P); }

# The value of the first "Format on edit:" line of file $1, lower-cased, without
# * or backticks, a trailing CR and leading blanks, but with the spaces inside
# kept so the caller can tell the first word (fails if there is none). The label
# is case-insensitive; a list marker, ** bold and `backticks` around the value
# are fine.
format_value() {
  local line
  line="$(grep -i -m1 -E '^[[:space:]]*([-*+][[:space:]]+)?(\*\*)?format on edit(\*\*)?:' "$1")" || return 1
  printf '%s' "${line#*:}" | tr -d '*`\r' | sed 's/^[[:space:]]*//' | tr '[:upper:]' '[:lower:]'
}

# Print the nearest directory, from $1 up to the root $2 inclusive, where the
# test function $3 succeeds.
up_find() {
  local d="$1"
  while :; do
    "$3" "$d" && { printf '%s' "$d"; return 0; }
    if [ "$d" = "$2" ] || [ "$d" = "/" ]; then return 1; fi
    d="$(dirname "$d")"
  done
}

has_gomod() { [ -f "$1/go.mod" ]; }
has_pubspec() { [ -f "$1/pubspec.yaml" ]; }
has_local_prettier() { [ -x "$1/node_modules/.bin/prettier" ]; }
has_prettier_config() {
  local n
  for n in .prettierrc .prettierrc.json .prettierrc.json5 .prettierrc.yaml .prettierrc.yml \
    .prettierrc.toml .prettierrc.js .prettierrc.cjs .prettierrc.mjs .prettierrc.ts .prettierrc.cts \
    .prettierrc.mts prettier.config.js prettier.config.cjs prettier.config.mjs prettier.config.ts \
    prettier.config.cts prettier.config.mts; do
    [ -f "$1/$n" ] && return 0
  done
  # A broken package.json is just "no".
  [ -f "$1/package.json" ] && jq -e 'type == "object" and has("prettier")' "$1/package.json" >/dev/null 2>&1
}

main() {
  command -v jq >/dev/null 2>&1 || return 0
  local input f cwd fdir top rel dir name v rc msg
  input="$(cat)"
  printf '%s' "$input" | jq -e 'type == "object" and (.tool_name == "Edit" or .tool_name == "Write")' >/dev/null || return 0
  f="$(printf '%s' "$input" | jq -r '(.tool_input.file_path? | strings) // empty')"
  cwd="$(printf '%s' "$input" | jq -r '(.cwd | strings) // empty')"
  [ -n "$f" ] || return 0
  case "$f" in /*) ;; *) f="${cwd:-$PWD}/$f" ;; esac
  [ -f "$f" ] || return 0
  # A file that is a symlink could point outside the repo whose markers we
  # check; the formatter would then rewrite a file elsewhere. Never follow one.
  # (Folders are resolved below, so the file's own repo decides.)
  [ ! -L "$f" ] || return 0

  fdir="$(physical "$(dirname "$f")")" || return 0
  top="$(git -C "$fdir" rev-parse --show-toplevel 2>/dev/null)" || return 0
  top="$(physical "$top")" || return 0
  [ ! -e "$top/.team-os-no-format" ] || return 0
  for name in CLAUDE.md AGENTS.md; do
    [ -f "$top/$name" ] && v="$(format_value "$top/$name")" || continue
    # The first word must be exactly "off": it may be followed by a space, a
    # comment or punctuation ("off for now", "off # noisy"), not by more
    # letters, digits or "_" ("offline").
    case "$v" in off | off[!a-z0-9_]*) return 0 ;; esac
    break   # the first file with the line decides
  done

  # Pick the formatter; $dir is where it runs. cmd is never empty (bash 3.2).
  local -a cmd
  case "$f" in
    *.go)
      command -v gofmt >/dev/null 2>&1 && up_find "$fdir" "$top" has_gomod >/dev/null || return 0
      name=gofmt; dir="$fdir"; cmd=(gofmt -w "$f") ;;
    *.dart)
      command -v dart >/dev/null 2>&1 && up_find "$fdir" "$top" has_pubspec >/dev/null || return 0
      name="dart format"; dir="$fdir"; cmd=(dart format "$f") ;;
    *)
      up_find "$fdir" "$top" has_prettier_config >/dev/null || return 0
      dir="$(up_find "$fdir" "$top" has_local_prettier)" || return 0
      name=prettier; cmd=(node_modules/.bin/prettier --write --ignore-unknown "$f") ;;
  esac

  OUT="$(mktemp "${TMPDIR:-/tmp}/team-os-format.XXXXXX")" || return 0
  trap 'rm -f "$OUT"' EXIT
  (cd "$dir" && "${cmd[@]}") </dev/null >"$OUT" 2>&1
  rc=$?
  [ "$rc" -ne 0 ] || return 0

  rel="${fdir#"$top"}/$(basename "$f")"; rel="${rel#/}"
  msg="$name could not format $rel (exit $rc). The edit was kept. Output: $(head -n 5 "$OUT" | head -c 600)"
  # Mark a cut: more than 5 lines or 600 bytes. awk counts a last line that has
  # no newline (wc -l would not).
  if [ "$(head -n 6 "$OUT" | awk 'END { print NR }')" -gt 5 ] || [ "$(wc -c <"$OUT")" -gt 600 ]; then msg="$msg [truncated]"; fi
  report "$msg (This is often a syntax error in the file.)"
}

main
exit 0
