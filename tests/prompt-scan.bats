#!/usr/bin/env bats
# Prompt scan hook: blocks a prompt that holds a pasted secret. Every fake secret is built
# at run time, so no literal token is ever in this file. PATH is private, so a real
# gitleaks on the developer machine is never run; the stub one logs what it gets.

load test_helper

setup() {
  setup_sandbox
  HOOK="$REPO_ROOT/plugins/team-os/hooks/prompt-scan.sh"
  W="$(cd "$SANDBOX" && pwd -P)"
  mkdir -p "$W/sys" "$W/jqd" "$W/stubs" "$W/cwd"
  local t p
  for t in bash env cat sed; do p="$(command -v "$t")" && ln -s "$p" "$W/sys/$t"; done
  ln -s "$(command -v jq)" "$W/jqd/jq"
  cat > "$W/stubs/gitleaks" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_LOG"
pwd >> "$STUB_PWD"
echo "${GITLEAKS_CONFIG-unset}" >> "$STUB_CFG"
cat > "$STUB_STDIN"
case "${STUB_MODE:-json}" in
  json) cat "$STUB_JSON" ;;
  garbage) echo "not json {" ;;
  fail) echo '[{"RuleID":"stripe-access-token"}]'; exit 1 ;;
esac
STUB
  chmod +x "$W/stubs/gitleaks"
  P="$W/sys:$W/jqd"
  export STUB_PWD="$W/gl.pwd" STUB_CFG="$W/gl.cfg" STUB_LOG="$W/gl.log" STUB_STDIN="$W/gl.stdin" STUB_JSON="$W/gl.json"
  : > "$STUB_LOG"
}
teardown() { teardown_sandbox; }

rep() { local s="" i; for ((i = 0; i < $2; i++)); do s="$s$1"; done; printf '%s' "$s"; }
# scan TEXT: run the hook on a prompt.
scan() {
  printf '%s' "$1" > "$W/prompt.txt"
  jq -nc --rawfile p "$W/prompt.txt" '{hook_event_name:"UserPromptSubmit", prompt:$p}' > "$W/in.json"
  cd "$W/cwd" && run env PATH="${PATHV:-$P}" "$HOOK" < "$W/in.json"
}
blocked() { [ "$status" -eq 0 ] && printf '%s' "$output" | jq -e '.decision == "block" and .hookSpecificOutput.suppressOriginalPrompt == true' >/dev/null; }
silent() { [ "$status" -eq 0 ] && [ -z "$output" ]; }
reason() { printf '%s' "$output" | jq -r .reason; }
kinds() { reason | sed -e 's/^Team OS prompt scan: this prompt looks like it contains //' -e 's/, so it was not sent.*//'; }

GH() { printf 'ghp_%s%s' "$(rep a 18)" "$(rep 7 18)"; }
KEY() { printf -- '-----BEGIN RSA PRIV%s KEY-----' ATE; }
PW() { printf 'Abcd1234Efgh5678'; }
SK() { printf '%s/%s+%s' "$(rep a 12)" "$(rep 7 12)" "$(rep Q 12)"; }
# each of these helpers runs the hook on every sample; it names the failing one
each_blocked() { local p; for p in "$@"; do scan "$p"; blocked || { echo "passed: $p"; return 1; }; done; }
each_silent() { local p; for p in "$@"; do scan "$p"; silent || { echo "blocked: $p"; return 1; }; done; }
AWS() { printf 'AKIA%s%s' "$(rep Q 8)" "$(rep 4 8)"; }

@test "AC1: a GitHub token is blocked and named" {
  scan "please debug this: $(GH) thanks"
  blocked
  [ "$(kinds)" = "a GitHub token" ]
}

@test "AC1: a private key header is blocked, also in the middle of text and with CRLF" {
  scan "$(printf 'line one\r\nsome text %s\r\nMIIE\r\nmore' "$(KEY)")"
  blocked
  [ "$(kinds)" = "a private key" ]
}

@test "each pattern kind is named" {
  scan "x $(printf 'AKIA%s%s' "$(rep Z 8)" "$(rep 3 8)") y";                     [ "$(kinds)" = "an AWS access key id" ]
  scan "x $(printf 'ASIA%s%s' "$(rep 7 8)" "$(rep K 8)") y";                     [ "$(kinds)" = "an AWS access key id" ]
  scan "x github_pat_$(rep a 41)$(rep 3 41) y";                               [ "$(kinds)" = "a GitHub token" ]
  scan "x $(printf 'xoxb-%s-%s-%s' "$(rep 1 12)" "$(rep 2 12)" "$(rep a 8)")";                      [ "$(kinds)" = "a Slack token" ]
  scan "x https://hooks.slack.com/services/T$(rep A 8)/B$(rep B 8)/$(rep a 12)$(rep 5 12)"; [ "$(kinds)" = "a Slack webhook URL" ]
  scan "-----BEGIN OPENSSH PRIV$(printf ATE) KEY-----";            [ "$(kinds)" = "a private key" ]
  scan "-----BEGIN PGP PRIV$(printf ATE) KEY BLOCK-----";          [ "$(kinds)" = "a private key" ]
  scan "DB_PASSWORD = $(PW)";                                [ "$(kinds)" = "a password or secret" ]
  scan "client_secret=\"$(PW)\"";                            [ "$(kinds)" = "a password or secret" ]
  scan "{\"password\": \"$(PW)\"}";                          [ "$(kinds)" = "a password or secret" ]
  scan "{'secret' :'$(PW)'}";                                [ "$(kinds)" = "a password or secret" ]
}

@test "several kinds: de-duplicated, stable order" {
  scan "$(GH) $(KEY) $(GH) password=$(PW) $(AWS)"
  blocked
  [ "$(kinds)" = "a private key, an AWS access key id, a GitHub token and a password or secret" ]
  scan "$(AWS) $(GH)"
  [ "$(kinds)" = "an AWS access key id and a GitHub token" ]
}

@test "AC2: the output never holds the value or any 8 character piece of it" {
  local v i s
  local vals=("$(GH)" "github_pat_$(rep b 41)$(rep 4 41)" "$(AWS)" "xoxb-$(rep 9 12)-$(rep 8 12)-$(rep c 8)" "$(PW)-pw")
  for v in "${vals[@]}"; do
    case "$v" in *-pw) s="password=$v" ;; *) s="here $v end" ;; esac
    scan "$s"
    blocked
    for ((i = 0; i + 8 <= ${#v}; i++)); do
      case "$output" in *"${v:i:8}"*) echo "leaked: ${v:i:8}"; return 1 ;; esac
    done
  done
  scan "https://hooks.slack.com/services/T$(rep A 8)/B$(rep B 8)/Zq8w$(rep 7 20)"
  blocked
  case "$output" in *Zq8w7777*|*TAAAAAAAA*) return 1 ;; esac
  scan "x $(KEY) y"
  case "$output" in *PRIVATE*|*BEGIN*) return 1 ;; esac
}

@test "AC3: ordinary prompts pass" {
  local p
  local ok=(
    "my password is long"
    "password: reset it"
    "set password=short"
    "the secret to good code is tests"
    'password=$DB_PASSWORD_FROM_ENV'
    'password = os.getenv("DB_PASSWORD_X")'
    '{"password": "<your-password>"}'
    'password=********************'
    'password=%(pw)s_long_value'
    'password=${SOME_VARIABLE_NAME}'
    'secret=process.env.SOME_SECRET_X'
    "password=$(rep x 20)"
    "password=$(rep 0 20)"
    "commit $(rep a 40)"
    "id 123e4567-e89b-12d3-a456-426614174000"
    "AKIAIOSFODNN7EX""AMPLE"
    "ghp_$(rep A 35)"
    "ghp_$(rep A 37)"
    "xoxb-12345"
    "Please review the change to the parser and tell me whether the tests cover the empty case."
  )
  for p in "${ok[@]}"; do scan "$p"; silent || { echo "blocked: $p"; return 1; }; done
  p="package main"$'\n'"import \"fmt\""$'\n'
  for _ in 1 2 3 4 5 6 7 8 9 10; do p="${p}func Add(a, b int) int { return a + b }"$'\n'"var password string"$'\n'; done
  scan "$p"
  silent
}

@test "password and secret assignments in ordinary code pass" {
  local p
  local ok=(
    'password = request.form["password"]'
    'password = self.password_hash_value'
    'const secret = this.config.secretKey;'
    'password=args.password'
    'DB_PASSWORD=/run/secrets/db_password'
    'SECRET=your-secret-here-please'
    'password=user_password_value'
    'secret=foo.bar(baz_long_x)'
    'password=changeme-long-value'
    'api_secret=EXAMPLE_SECRET_VALUE'
    'password=~/keys/the_password_file'
  )
  for p in "${ok[@]}"; do scan "$p"; silent || { echo "blocked: $p"; return 1; }; done
}

@test "literal password and secret values are still blocked" {
  local p
  local bad=(
    'pass''word=Tr0ub4dor-and-3-horses'
    'DB_PASS''WORD=hunter2hunter2'
    'client_sec''ret=aB3dE5gH7jK9mN1p'
    'https://x.test/cb?client_sec''ret=aB3dE5gH7jK9mN1p&a=1'
    '{"pass''word": "S3cure!Pass#2024"}'
    "{'sec""ret' :'q8W!e7R#t6Y\$u5'}"
    'export SEC''RET="Zx9-Qw8-Er7-Ty6"'
  )
  for p in "${bad[@]}"; do scan "$p"; blocked || { echo "passed: $p"; return 1; }; done
}

@test "documentation placeholders for tokens pass" {
  local p
  local ok=(
    "xoxb-your-bot-token-here"
    "ghp_$(rep x 36)"
    "github_pat_$(rep x 82)"
    "AKIA$(rep X 16)"
    "https://hooks.slack.com/services/T$(rep 0 8)/B$(rep 0 8)/$(rep a 12)$(rep 5 12)"
    "https://hooks.slack.com/services/T$(rep 0 8)/B$(rep 0 8)/$(rep X 24)"
    "https://hooks.slack.com/services/T$(rep A 8)/B$(rep B 8)/$(rep X 24)"
  )
  for p in "${ok[@]}"; do scan "$p"; silent || { echo "blocked: $p"; return 1; }; done
}

@test "token boundaries: a key glued to a word, and a call value, pass" {
  scan "x a$(AWS) y";        silent
  scan "x 7$(AWS) y";        silent
  scan "x $(AWS)b y";        silent
  scan "x a_$(GH) y";        silent
  scan "x 1$(GH) y";         silent
  scan "x $(GH)_z y";        silent
  scan "password=foo.bar(baz_9_long)"; silent
  scan "x $(AWS) y";         blocked
}

@test "every GitHub token prefix is blocked; passwd, PASSWORD and SECRET assignments too" {
  local x body
  body="$(rep aB3dE5 6)"
  [ "${#body}" -eq 36 ]
  for x in p o u s r; do
    scan "x gh${x}_$body y"; blocked || { echo "passed: gh${x}_"; return 1; }
    [ "$(kinds)" = "a GitHub token" ]
  done
  scan "pass""wd=$(PW)";    blocked
  scan "PASS""WORD=$(PW)";  blocked
  scan "SEC""RET=$(PW)";    blocked
}

@test "calls with digits in the name and PHP calls pass; a letter-digit word followed by ( and more text is blocked" {
  each_silent \
    'password = base64.b64decode(enc)' \
    'password = hashlib.sha256(raw).hexdigest()' \
    'password = sha256(salt+raw)' \
    'password = base64decode(var.x)' \
    '$password = $this->config->get('\''db.password'\'');' \
    '$secret = $container->get('\''app.secret'\'');' \
    'password = $this->config->get_value2(' \
    'password=db.connect2(creds).get_token()'
  each_blocked \
    'pass''word=Ab1(xyzQwerty99' \
    'pass''word=Ab1.Cd2(xyzQwerty99' \
    'pass''word=creds.db[name]' \
    'sec''ret=abc.DEF123ghi' \
    'pass''word=Ab1.Cd2.Ef3.Gh4' \
    "sec""ret=eyJ$(rep a 20).eyJ$(rep b 20).$(rep c 20)"
}

# scan_raw JSON: run the hook on the given raw JSON text (for escapes jq would not write).
scan_raw() {
  printf '%s' "$1" > "$W/in.json"
  cd "$W/cwd" && run env PATH="${PATHV:-$P}" "$HOOK" < "$W/in.json"
}

@test "a lone surrogate escape does not disable the scan" {
  local g
  g="$(GH)"
  scan_raw "{\"prompt\":\"\\ud800 $g\"}";                 blocked
  scan_raw "{\"prompt\":\"\\udc00 $g\"}";                 blocked
  scan_raw "{\"prompt\":\"\\ud800\\ud800\\udfff x $g\"}"; blocked
  scan_raw "{\"prompt\":\"a\\\\\\ud800 $g\"}";            blocked
  scan_raw "{\"prompt\":\"\\ud83d\\ude00 $g\"}";          blocked
  [ "$(kinds)" = "a GitHub token" ]
  # an escaped backslash before ud800 is text, not a surrogate: valid JSON, still scanned
  scan_raw "{\"prompt\":\"\\\\ud800 $g\"}";               blocked
  scan_raw "{\"prompt\":\"\\ud800 nothing here\"}";       silent
  scan_raw "{\"prompt\":\"\\ud83d\\ude00 hello\"}";       silent
  scan_raw "{\"prompt\":\"\\ud800 $g [allow-secret]\"}";  silent
  scan_raw "{\"prompt\":\"\\ud800 $g\"";                  silent
}

@test "AC4: no jq, bad input, non-string and empty prompt are silent" {
  PATHV="$W/sys" scan "$(GH)"; silent
  local raw
  for raw in 'not json' '[1,2]' '"str"' '{"prompt":5}' '{"prompt":null}' '{"prompt":""}' '{}' ''; do
    run env PATH="$P" "$HOOK" <<< "$raw"
    silent
  done
}

@test "the allow-secret marker in brackets lets the prompt through, in any case" {
  # Built at run time, so pasting this file into a prompt is still scanned.
  scan "$(GH) [allow-$(printf secret)]"; silent
  scan "[ALLOW-$(printf Secret)] $(KEY)"; silent
  scan "$(GH) allow-secret"; blocked
}

@test "gitleaks: a rule adds its kind; generic-api-key is ignored" {
  echo '[{"RuleID":"stripe-access-token","Secret":"REDACTED"},{"RuleID":"generic-api-key"},{"RuleID":"stripe-access-token"}]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "just text"
  blocked
  [ "$(kinds)" = "a secret matching gitleaks rule stripe-access-token" ]
  echo '[{"RuleID":"generic-api-key"}]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "just text"
  silent
}

@test "gitleaks: not called when a built-in matches; only built-in kinds are named" {
  echo '[{"RuleID":"stripe-access-token"}]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "$(GH)"
  blocked
  [ "$(kinds)" = "a GitHub token" ]
  [ ! -s "$STUB_LOG" ]
}

@test "gitleaks: a mapped rule for a kind the built-ins missed gives the built-in kind name" {
  echo '[{"RuleID":"github-pat"},{"RuleID":"aws-access-token"},{"RuleID":"slack-bot-token"},{"RuleID":"stripe-access-token"}]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "just text"
  [ "$(kinds)" = "an AWS access key id, a GitHub token, a Slack token and a secret matching gitleaks rule stripe-access-token" ]
  echo '[{"RuleID":"Bad Rule!/..'"$(rep x 60)"'"}]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "text"
  [ "$(kinds)" = "a secret matching gitleaks rule badrule$(rep x 33)" ]
}

@test "gitleaks: runs from the root directory, so a repo .gitleaks.toml is not used" {
  echo '[]' > "$STUB_JSON"
  printf 'title = "x"\n' > "$W/cwd/.gitleaks.toml"
  PATHV="$W/stubs:$P" scan "plain text"
  silent
  [ "$(cat "$STUB_PWD")" = "/" ]
}

@test "gitleaks: garbage output or exit 1 is ignored" {
  STUB_MODE=garbage PATHV="$W/stubs:$P" scan "plain"
  silent
  STUB_MODE=fail PATHV="$W/stubs:$P" scan "plain"
  silent
}

@test "gitleaks: gets the prompt on stdin, --redact and a report path of -, writes no file" {
  echo '[]' > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "hello $(rep w 5) there"
  silent
  [ "$(cat "$STUB_STDIN")" = "hello wwwww there" ]
  grep -q -e '--redact' "$STUB_LOG"
  grep -q -e '--report-path -' "$STUB_LOG"
  [ -z "$(ls -A "$W/cwd")" ]
}

@test "a key name with a suffix after secret or password is matched (aws secret access key)" {
  each_blocked \
    "aws_sec""ret_access_key=$(SK)" \
    "AWS_SEC""RET_ACCESS_KEY = $(SK)" \
    "\"aws_sec""ret_access_key\": \"$(SK)\"" \
    "db_pass""word_value=$(PW)"
  each_silent \
    'sec''ret_name=my_database_creds' \
    'pass''word_hash = user.pass''word_hash' \
    'the secret_access_key is stored elsewhere, see the wiki page'
}

@test "identifier chains are code, but dotted tokens, JWTs and glued indexes are still blocked" {
  each_blocked \
    'sec''ret=abc.DEF123ghi' \
    'pass''word=Ab1.Cd2.Ef3.Gh4' \
    "sec""ret=eyJ$(rep a 20).eyJ$(rep b 20).$(rep c 20)" \
    'pass''word=abc[0]Qwerty99'
  each_silent \
    'pass''word = request.form["pass''word"]' \
    'pass''word = self.pass''word_hash_value' \
    'const sec''ret = this.config.secretKey;' \
    'pass''word=args.pass''word' \
    "sec""ret=os.environ['APP_SECRET']" \
    'pass''word=cfg.db[0].pass''word' \
    'sec''ret=settings.SECRET_KEY'
}

@test "only code shapes are skipped; a value that merely starts with a symbol is blocked" {
  each_blocked \
    'pass''word=Ab1(xyzQwerty99' \
    'pass''word=$Ab1xyz!Qwerty99' \
    'pass''word=*Ab1xyzQwerty99' \
    'pass''word=%Ab1xyzQwerty99' \
    'pass''word=[Ab1xyzQwerty99' \
    'pass''word={Ab1xyzQwerty99'
  each_silent \
    'pass''word=$DB_PASSWORD' \
    'pass''word=${DB_PASSWORD}' \
    'pass''word=$(cat /run/sec''ret)' \
    'pass''word = os.getenv("DB_PASSWORD_LONG")' \
    'sec''ret=foo.bar(baz_9_long)' \
    '"pass''word": "<your-pass''word>"' \
    'pass''word={{ .Values.dbPass''word }}' \
    'pass''word=%(db_pass''word)s' \
    'pass''word=************' \
    'sec''ret=process.env.MY_SECRET_VALUE' \
    'pass''word=<some-value-here-x'
  # A $ plus a plain identifier cannot be told from a shell variable, so it passes.
  each_silent 'pass''word=$Ab1xyzQwerty99'
}

@test "placeholder words and paths: only a word at the start or in a value with no digit, only a real path" {
  each_blocked \
    'pass''word=MyYourPass2024' \
    'sec''ret=Kd83yourPq92xZ' \
    'pass''word=Example2024!x' \
    "sec""ret=/$(rep a 8)/K7M$(rep 4 5)+bPx$(rep Q 6)" \
    'sec''ret=/aB3dE5gH7jK9mN1pQ'
  each_silent \
    'SEC''RET=your-secret-here-please' \
    'api_sec''ret=EXAMPLE_SECRET_VALUE' \
    'pass''word=changeme-long-value' \
    'DB_PASS''WORD=/run/secrets/db_password' \
    'pass''word=~/secrets/db.txt' \
    'pass''word=./config/dev.pw'
  # The one sample only the placeholder-word rule lets through: it has a digit, so
  # no other rule skips it. Removing that rule makes this test fail.
  each_silent 'pass''word=your-pass''word-123'
  # And the one only the no-digit word rule lets through: a symbol, so not letters only.
  each_silent 'pass''word=my-your-pass''word-here!'
}

@test "Slack refresh (xoxe) and app-level (xapp) tokens are blocked; placeholders pass" {
  each_blocked \
    "t $(printf 'xox%s-1-' e)$(rep a 12)$(rep 7 12) end" \
    "t $(printf 'xapp-1-A%s-123456-' 01BC)$(rep a 6)$(rep 9 6) end" \
    "t $(printf 'xox%s-%s-%s-%s' p "$(rep 1 12)" "$(rep 2 12)" "$(rep a 8)")"
  [ "$(kinds)" = "a Slack token" ]
  each_silent \
    "xapp-your-app-token" \
    "$(printf 'xox%s-1-' e)$(rep x 24)" \
    "$(printf 'xapp-1-A%s-123456-' 01BC)$(rep z 12)"
}

# timed FILE: run the hook on the prompt in FILE and fail when the hook alone takes over 5 s.
timed() {
  jq -nc --rawfile p "$1" '{hook_event_name:"UserPromptSubmit", prompt:$p}' > "$W/in.json"
  local t0=$SECONDS
  cd "$W/cwd" && run env PATH="$P" "$HOOK" < "$W/in.json"
  echo "elapsed: $((SECONDS - t0))s" >&3
  [ $((SECONDS - t0)) -le 5 ]
}

@test "a 1 MB prompt with a token at the end is blocked quickly" {
  local chunk big
  chunk="The quick brown fox jumps over the lazy dog, password reset secret; line of a log. "
  big="$chunk"
  while [ "${#big}" -lt 100000 ]; do big="$big$big"; done
  big="$(for _ in 1 2 3 4 5 6 7 8 9 10; do printf '%s' "$big"; done) $(GH)"
  [ "${#big}" -gt 1000000 ]
  printf '%s' "$big" > "$W/big.txt"
  timed "$W/big.txt"
  blocked
}

@test "many matches do not make the scan slow: 20000 assignments, literal or not, finish in 5 s" {
  local v
  for v in 'pass''word=aaaaaaaaaaaa1 ' 'pass''word=aaaaaaaaaaaaaaaa ' 'pass''word=your-pass''word-123 '; do
    yes "$v" | head -n 20000 | tr -d '\n' > "$W/many.txt"
    [ "$(wc -c < "$W/many.txt")" -gt 400000 ]
    timed "$W/many.txt"
    case "$v" in *1" ") blocked ;; *) silent ;; esac
  done
  # 20000 different values, none literal
  awk 'BEGIN { for (i = 0; i < 20000; i++) printf "pass""word=your-pass-%d-x ", i }' > "$W/many.txt"
  timed "$W/many.txt"
  silent
  # a literal token after the decoys is still found
  printf ' %s' "$(GH)" >> "$W/many.txt"
  timed "$W/many.txt"
  blocked
}

@test "a token or assignment at a scan window boundary is still found" {
  local off pad gh
  gh="$(GH)"
  for off in 3860 3925 3968 3980 4030 4096 7900 7936 7950 8060; do
    pad="$(printf '%*s' "$off" '')"
    scan "${pad}${gh} end"; blocked || { echo "missed token at $off"; return 1; }
    scan "${pad}pass""word=$(PW) end"; blocked || { echo "missed password at $off"; return 1; }
    scan "${pad}$(KEY) end"; blocked || { echo "missed key at $off"; return 1; }
  done
}

@test "gitleaks: a relative GITLEAKS_CONFIG is resolved against the session folder, absolute and unset stay as they are" {
  echo '[]' > "$STUB_JSON"
  GITLEAKS_CONFIG="conf/gl.toml" PATHV="$W/stubs:$P" scan "plain text"
  silent
  [ "$(cat "$STUB_CFG")" = "$W/cwd/conf/gl.toml" ]
  : > "$STUB_CFG"
  GITLEAKS_CONFIG="/etc/gl.toml" PATHV="$W/stubs:$P" scan "plain text"
  [ "$(cat "$STUB_CFG")" = "/etc/gl.toml" ]
  : > "$STUB_CFG"
  unset GITLEAKS_CONFIG
  PATHV="$W/stubs:$P" scan "plain text"
  [ "$(cat "$STUB_CFG")" = "unset" ]
}

@test "gitleaks: at most 50 rule ids are named, however many the report holds" {
  local i ids=""
  for i in $(seq -w 1 60); do ids="$ids{\"RuleID\":\"rule-$i\"},"; done
  echo "[${ids%,}]" > "$STUB_JSON"
  PATHV="$W/stubs:$P" scan "just text"
  blocked
  [ "$(kinds | grep -o 'gitleaks rule' | wc -l)" -eq 50 ]
  case "$(kinds)" in *rule-50*) ;; *) return 1 ;; esac
  case "$(kinds)" in *rule-51*) return 1 ;; esac
}
