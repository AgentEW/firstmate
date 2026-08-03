#!/usr/bin/env bash
# Regression coverage for the API_URL extraction one-liner in
# .agents/skills/pull-que/SKILL.md step "1. Read API config".
#
# The original `sed "s/.*'//;s/'.*//"` was greedy: `.*'` matches through the
# LAST single quote on the line (the closing quote of the JS string literal),
# deleting everything up to and including it and leaving an empty string.
# That made API_URL always resolve empty and every downstream curl call fail
# with `curl: (3) URL rejected`, even though the source line was well-formed.
# The fix anchors the first substitution to the start of the line
# (`s/^[^']*'//`) so it stops at the FIRST quote instead of the last.
#
# This test extracts the real `API_URL=...` line straight out of SKILL.md and
# evaluates it against a fixture, so it exercises the actual sed/grep
# pipeline the skill runs rather than asserting on the markdown source bytes.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SKILL="$ROOT/.agents/skills/pull-que/SKILL.md"
TMP_ROOT=$(fm_test_tmproot fm-pull-que-api-url)

# extract_api_url_line: pull the `API_URL=...` assignment out of the skill's
# "1. Read API config" code block. Fails loudly if the skill's structure
# changes so the assignment can no longer be found.
extract_api_url_line() {
  local line
  line=$(sed -n '/^### 1\. Read API config/,/^### 2\./p' "$SKILL" | sed -n '/^API_URL=/p')
  [ -n "$line" ] || fail "could not find API_URL= assignment under '### 1. Read API config' in $SKILL"
  printf '%s\n' "$line"
}

# run_extraction <html-body>: writes <html-body> to a fixture
# projects/whiteboard/index.html, evaluates the skill's real extraction
# pipeline against it in that directory, and echoes the resulting API_URL.
run_extraction() {
  local body dir line result
  body=$1
  dir="$TMP_ROOT/run-$RANDOM"
  mkdir -p "$dir/projects/whiteboard"
  printf '%s\n' "$body" >"$dir/projects/whiteboard/index.html"
  line=$(extract_api_url_line)
  result=$(cd "$dir" && eval "$line" && printf '%s' "$API_URL")
  printf '%s' "$result"
}

test_extracts_url_with_padded_spacing() {
  local got want
  want='https://b9rsgzzvue.execute-api.ap-southeast-1.amazonaws.com/prod'
  got=$(run_extraction "<script>
      const API     = '$want';
</script>")
  [ "$got" = "$want" ] \
    || fail "expected API_URL='$want', got '$got' (padded-spacing fixture, regression for greedy sed bug)"
  pass "pull-que: extracts API_URL from a padded 'const API = ...' line"
}

test_extracts_url_with_tight_spacing() {
  local got want
  want='https://example.com/prod'
  got=$(run_extraction "const API = '$want';")
  [ "$got" = "$want" ] \
    || fail "expected API_URL='$want', got '$got' (tight-spacing fixture)"
  pass "pull-que: extracts API_URL from a tightly-spaced 'const API = ...' line"
}

test_extracts_url_when_line_has_trailing_js() {
  local got want
  want='https://example.com/prod'
  got=$(run_extraction "  const API = '$want'; // prod endpoint")
  [ "$got" = "$want" ] \
    || fail "expected API_URL='$want', got '$got' (trailing JS/comment after the closing quote)"
  pass "pull-que: extracts API_URL even with trailing JS after the closing quote"
}

test_extracts_url_with_padded_spacing
test_extracts_url_with_tight_spacing
test_extracts_url_when_line_has_trailing_js
