#!/usr/bin/env bash
# Black-box tests for the shell hooks in .claude/hooks/.
#
# Each test builds a throwaway git project under a temp directory, copies the
# hooks into it, feeds the hook a JSON payload on stdin (the same shape Claude
# Code sends), and checks the exit code and output. The real repository is never
# written to.
#
# Usage: bash tests/hooks/run-hook-tests.sh
# Exit:  0 when every check passes, 1 otherwise.
#
# Runs on Linux and macOS. It uses only POSIX tools plus bash; jq and python are
# optional and the no-jq path is exercised explicitly.

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOKS_SRC="$REPO_ROOT/.claude/hooks"

PASS=0
FAIL=0
FAILED_NAMES=""
SB=""          # current sandbox project
NOJQ_BIN=""    # PATH directory that hides jq

say_pass() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
say_fail() {
  FAIL=$((FAIL + 1))
  FAILED_NAMES="$FAILED_NAMES
  - $1"
  printf '  FAIL  %s\n        %s\n' "$1" "$2"
}

# check NAME CONDITION_RESULT DETAIL
check() {
  if [ "$2" = "1" ]; then say_pass "$1"; else say_fail "$1" "$3"; fi
}

# new_sandbox: a git repo with the hooks, a project.yaml and the folders the
# hooks write to.
new_sandbox() {
  SB="$(mktemp -d "${TMPDIR:-/tmp}/ccgs-hooks.XXXXXX")"
  mkdir -p "$SB/.claude" "$SB/production/session-state" "$SB/design/gdd" \
           "$SB/src" "$SB/assets/data" "$SB/.claude/skills/demo"
  cp -R "$HOOKS_SRC" "$SB/.claude/hooks"
  cp "$REPO_ROOT/project.yaml" "$SB/project.yaml" 2>/dev/null || \
    printf 'engine:\n  name: Godot\n' > "$SB/project.yaml"
  (
    cd "$SB" || exit 1
    git init -q
    git config user.email "test@example.invalid"
    git config user.name "hook-test"
    git config commit.gpgsign false
    git commit -q --allow-empty -m "chore: init"
    git checkout -q -b feature-x
  )
  # Every fixture write below is relative, so the test shell must sit in the
  # sandbox. Without this, fixtures were written into the real repository.
  cd "$SB" || exit 1
}

cleanup_sandbox() {
  cd "$REPO_ROOT" || exit 1
  [ -n "$SB" ] && rm -rf "$SB"
  SB=""
}

# run_hook HOOK_FILE PAYLOAD [ENV...]
# Sets RC, OUT, ERR. Runs from the sandbox root, as Claude Code does.
run_hook() {
  local hook="$1" payload="$2"
  local errf="$SB/.stderr.$$" outf="$SB/.stdout.$$"
  ( cd "$SB" && printf '%s' "$payload" | timeout 30 bash ".claude/hooks/$hook" >"$outf" 2>"$errf" )
  RC=$?
  OUT="$(cat "$outf" 2>/dev/null)"
  ERR="$(cat "$errf" 2>/dev/null)"
  rm -f "$outf" "$errf"
}

# Build a PATH directory with every tool except jq, for the no-jq fallback.
make_nojq_bin() {
  NOJQ_BIN="$(mktemp -d "${TMPDIR:-/tmp}/ccgs-nojq.XXXXXX")"
  local d f b
  for d in /usr/bin /bin /usr/local/bin; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      b="$(basename "$f")"
      [ "$b" = "jq" ] && continue
      [ -e "$NOJQ_BIN/$b" ] || ln -s "$f" "$NOJQ_BIN/$b" 2>/dev/null
    done
  done
}

commit_payload() {
  printf '{"tool_name":"Bash","tool_input":{"command":"%s"}}' "$1"
}

# ---------------------------------------------------------------------------
echo "== syntax"
for h in "$HOOKS_SRC"/*.sh; do
  n="$(basename "$h")"
  if bash -n "$h" 2>/dev/null; then check "bash -n $n" 1; else check "bash -n $n" 0 "syntax error"; fi
done

# ---------------------------------------------------------------------------
echo "== robustness: every hook survives empty and malformed stdin"
new_sandbox
for h in "$HOOKS_SRC"/*.sh; do
  n="$(basename "$h")"
  case "$n" in yaml-helper.sh) continue ;; esac   # library, has its own tests
  run_hook "$n" ""
  check "empty stdin: $n exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "exit=$RC stderr=$ERR"
  run_hook "$n" "{not json"
  check "malformed stdin: $n exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "exit=$RC stderr=$ERR"
done
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== validate-commit.sh"
new_sandbox
run_hook validate-commit.sh "$(commit_payload 'ls -la')"
check "non-git command is a silent allow" "$([ $RC -eq 0 ] && [ -z "$OUT$ERR" ] && echo 1 || echo 0)" "rc=$RC out=$OUT err=$ERR"

mkdir -p assets/data
printf '{"bad": ' > assets/data/broken.json
git add -f assets/data/broken.json
run_hook validate-commit.sh "$(commit_payload 'git commit -m \"feat: x\"')"
check "commit with invalid staged data JSON is blocked (exit 2)" "$([ $RC -eq 2 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
git reset -q; rm -f assets/data/broken.json

printf '{"ok": 1}\n' > assets/data/good.json
git add -f assets/data/good.json
run_hook validate-commit.sh "$(commit_payload 'git commit -m \"feat: x\"')"
check "commit with valid staged data JSON is allowed" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
git reset -q; rm -f assets/data/good.json

printf 'damage = 42\n// TODO fix later\n' > src/a.gd
git add src/a.gd
run_hook validate-commit.sh "$(commit_payload 'git commit -m \"feat: x\"')"
check "hardcoded value and unowned TODO produce warnings, not a block" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'hardcoded' && echo 1 || echo 0)" "rc=$RC out=$OUT"
git reset -q; rm -f src/a.gd

run_hook validate-commit.sh "$(commit_payload 'cd src && git -C .. commit -m \"x\"')"
check "chained git commit (cd && git -C) is still recognised" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"

make_nojq_bin
printf '{"bad": ' > assets/data/broken.json
git add -f assets/data/broken.json
( cd "$SB" && printf '%s' "$(commit_payload 'git commit -m \"feat: x\"')" | PATH="$NOJQ_BIN" timeout 30 "$NOJQ_BIN/bash" .claude/hooks/validate-commit.sh >"$SB/.o" 2>"$SB/.e" ); RC=$?
check "no-jq fallback still blocks invalid staged JSON" "$([ $RC -eq 2 ] && echo 1 || echo 0)" "rc=$RC err=$(cat "$SB/.e" 2>/dev/null)"
git reset -q; rm -f assets/data/broken.json
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== validate-push.sh"
new_sandbox
run_hook validate-push.sh "$(commit_payload 'git push origin feature-x')"
check "push to a feature branch is silent" "$([ $RC -eq 0 ] && [ -z "$OUT" ] && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-push.sh "$(commit_payload 'git push origin main')"
check "push to main warns (exit 0, systemMessage)" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'protected branch' && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-push.sh "$(commit_payload 'git push origin main:feature-x')"
check "main as a push source (main:feature) stays quiet" "$([ $RC -eq 0 ] && [ -z "$OUT" ] && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-push.sh "$(commit_payload 'git push origin main-fix')"
check "branch named main-fix is not protected" "$([ $RC -eq 0 ] && [ -z "$OUT" ] && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-push.sh "$(commit_payload 'git add -A && git push origin HEAD:master')"
check "chained push to HEAD:master warns" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q "'master'" && echo 1 || echo 0)" "rc=$RC out=$OUT"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== validate-assets.sh"
new_sandbox
printf '{bad' > assets/data/broken.json
run_hook validate-assets.sh '{"tool_input":{"file_path":"'"$SB"'/assets/data/broken.json"}}'
check "invalid JSON in data folder blocks (exit 2)" "$([ $RC -eq 2 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
run_hook validate-assets.sh '{"tool_input":{"file_path":"assets/data/broken.json"}}'
check "relative file_path is handled the same way" "$([ $RC -eq 2 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
printf '{"ok": true}' > assets/data/broken.json
run_hook validate-assets.sh '{"tool_input":{"file_path":"'"$SB"'/assets/data/broken.json"}}'
check "valid JSON passes" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
run_hook validate-assets.sh '{"tool_input":{"file_path":"'"$SB"'/assets/Bad_Name.png"}}'
check "upper-case asset name warns (exit 0)" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q NAMING && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-assets.sh '{"tool_input":{"file_path":"'"$SB"'/src/Whatever.json"}}'
check "file outside asset roots is ignored" "$([ $RC -eq 0 ] && [ -z "$OUT$ERR" ] && echo 1 || echo 0)" "rc=$RC out=$OUT err=$ERR"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== validate-skill-change.sh"
new_sandbox
run_hook validate-skill-change.sh '{"tool_input":{"file_path":"'"$SB"'/.claude/skills/demo/SKILL.md"}}'
check "skill edit names the skill" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'demo' && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook validate-skill-change.sh '{"tool_input":{"file_path":"'"$SB"'/src/main.gd"}}'
check "non-skill edit is silent" "$([ $RC -eq 0 ] && [ -z "$OUT" ] && echo 1 || echo 0)" "rc=$RC out=$OUT"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== logging hooks"
new_sandbox
run_hook log-agent.sh '{"session_id":"s1","agent_type":"gameplay-programmer"}'
check "log-agent writes spawn line" "$(grep -q ' | s1 | Agent invoked: gameplay-programmer' "$SB/production/session-logs/agent-audit.log" 2>/dev/null && echo 1 || echo 0)" "log=$(cat "$SB/production/session-logs/agent-audit.log" 2>/dev/null)"
run_hook log-agent-stop.sh '{"session_id":"s1","agent_type":"gameplay-programmer"}'
check "log-agent-stop writes completion line" "$(grep -q ' | s1 | Agent completed: gameplay-programmer' "$SB/production/session-logs/agent-audit.log" 2>/dev/null && echo 1 || echo 0)" "log=$(cat "$SB/production/session-logs/agent-audit.log" 2>/dev/null)"
run_hook log-agent.sh '{"session_id":"s1","agent_type":"x"}'
check "log-agent exits 0 with the spawn payload" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC"
run_hook log-instructions.sh '{"session_id":"s1","file_path":"'"$SB"'/.claude/rules/gameplay.md","load_reason":"path_glob_match"}'
check "log-instructions records the loaded file" "$(grep -q 'rules/gameplay.md' "$SB/production/session-logs/instructions-loaded.log" 2>/dev/null && echo 1 || echo 0)" "log=$(cat "$SB/production/session-logs/instructions-loaded.log" 2>/dev/null)"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== compaction and session hooks"
new_sandbox
run_hook pre-compact.sh '{"session_id":"s1"}'
check "pre-compact exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
run_hook post-compact.sh '{"session_id":"s1"}'
check "post-compact exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
check "compaction event logged" "$(ls "$SB"/production/session-logs/compaction-log.txt >/dev/null 2>&1 && echo 1 || echo 0)" "no compaction-log.txt"
run_hook session-start.sh '{"session_id":"s1"}'
check "session-start prints the session header" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'Session Context' && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook session-stop.sh '{"session_id":"s1"}'
check "session-stop exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
check "session-stop writes session-log.md" "$(ls "$SB"/production/session-logs/session-log.md >/dev/null 2>&1 && echo 1 || echo 0)" "missing"
run_hook detect-gaps.sh '{"session_id":"s1"}'
check "detect-gaps exits 0" "$([ $RC -eq 0 ] && echo 1 || echo 0)" "rc=$RC err=$ERR"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== notify.sh"
new_sandbox
run_hook notify.sh '{"message":"Needs your input"}'
check "notify echoes the message and exits 0" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'Needs your input' && echo 1 || echo 0)" "rc=$RC out=$OUT"
run_hook notify.sh ''
check "notify falls back to the generic text" "$([ $RC -eq 0 ] && echo "$OUT" | grep -q 'needs your attention' && echo 1 || echo 0)" "rc=$RC out=$OUT"
cleanup_sandbox

# ---------------------------------------------------------------------------
echo "== yaml-helper.sh"
YH_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ccgs-yaml.XXXXXX")"
printf 'engine:\n  name: Godot\n  version: 4.6   # pinned\nmodes:\n  rigor: standard\n' > "$YH_TMP/project.yaml"
# shellcheck disable=SC1091
. "$HOOKS_SRC/yaml-helper.sh"
check "get_yaml_key reads a nested value" "$([ "$(get_yaml_key "$YH_TMP/project.yaml" engine.name)" = "Godot" ] && echo 1 || echo 0)" "got=$(get_yaml_key "$YH_TMP/project.yaml" engine.name)"
check "get_yaml_key strips trailing comments" "$([ "$(get_yaml_key "$YH_TMP/project.yaml" engine.version)" = "4.6" ] && echo 1 || echo 0)" "got=$(get_yaml_key "$YH_TMP/project.yaml" engine.version)"
check "get_yaml_key returns empty for a missing key" "$([ -z "$(get_yaml_key "$YH_TMP/project.yaml" no.such.key)" ] && echo 1 || echo 0)" "non-empty"
printf 'x: 1\r\ny: two\r\n' > "$YH_TMP/crlf.yaml"
check "get_yaml_key handles CRLF line endings" "$([ "$(get_yaml_key "$YH_TMP/crlf.yaml" y)" = "two" ] && echo 1 || echo 0)" "got=$(get_yaml_key "$YH_TMP/crlf.yaml" y | od -c | head -1)"
rm -rf "$YH_TMP"

# ---------------------------------------------------------------------------
[ -n "$NOJQ_BIN" ] && rm -rf "$NOJQ_BIN"
echo
echo "Passed: $PASS   Failed: $FAIL"
if [ "$FAIL" -gt 0 ]; then
  echo "Failed checks:$FAILED_NAMES"
  exit 1
fi
exit 0
