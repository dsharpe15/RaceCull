#!/usr/bin/env bash
# Trim secrets copied from a text file, mask them, and republish them for later steps.
# Values are never printed. FASTLANE_KEY keeps its internal newlines.
set -euo pipefail

trim_ends() {
  local value="$1"
  value="${value//$'\r'/}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

# Drop leading and trailing blank lines. Keep every newline between the first and last content line.
sanitize_p8() {
  local value="${1//$'\r'/}"
  local line
  local -a kept=()
  local started=0
  local pending=0
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ ! "$line" =~ [^[:space:]] ]]; then
      if [ "$started" -eq 1 ]; then
        pending=$((pending + 1))
      fi
      continue
    fi
    if [ "$started" -eq 1 ]; then
      local i
      for ((i = 0; i < pending; i++)); do
        kept+=("")
      done
    fi
    pending=0
    started=1
    kept+=("$line")
  done <<< "$value"
  if [ "${#kept[@]}" -eq 0 ]; then
    printf ''
    return
  fi
  local out=""
  local index
  for index in "${!kept[@]}"; do
    if [ "$index" -gt 0 ]; then
      out+=$'\n'
    fi
    out+="${kept[$index]}"
  done
  printf '%s\n' "$out"
}

escape_workflow_command() {
  local value="$1"
  value="${value//%/%25}"
  value="${value//$'\r'/%0D}"
  value="${value//$'\n'/%0A}"
  printf '%s' "$value"
}

publish_secret() {
  local name="$1"
  local value="$2"
  if [ -n "$value" ]; then
    local line
    while IFS= read -r line || [ -n "$line" ]; do
      if [ -n "$line" ]; then
        echo "::add-mask::$(escape_workflow_command "$line")"
      fi
    done <<< "$value"
    echo "::add-mask::$(escape_workflow_command "$value")"
  fi
  local delim
  delim="RACECULL_$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  {
    printf '%s<<%s\n' "$name" "$delim"
    printf '%s\n' "$value"
    printf '%s\n' "$delim"
  } >> "$GITHUB_ENV"
}

self_test() {
  local failed=0
  assert_eq() {
    local label="$1" actual="$2" expected="$3"
    if [ "$actual" = "$expected" ]; then
      echo "ok $label"
    else
      echo "FAIL $label"
      printf 'expected: %q\n' "$expected"
      printf 'actual:   %q\n' "$actual"
      failed=1
    fi
  }

  assert_eq "pat newline" "$(trim_ends $'ghp_abcdefghijklmnopqrstuvwxyz0123456789\n')" "ghp_abcdefghijklmnopqrstuvwxyz0123456789"
  assert_eq "pat spaces" "$(trim_ends '  ghp_abc  ')" "ghp_abc"
  assert_eq "pat crlf" "$(trim_ends $'ghp_abc\r\n')" "ghp_abc"
  assert_eq "team id" "$(trim_ends $' ABCDE12345 \n')" "ABCDE12345"
  assert_eq "password internal space" "$(trim_ends $' hello world \n')" "hello world"
  assert_eq "empty" "$(trim_ends $' \n\t')" ""

  local raw_key=$'\n\n-----BEGIN PRIVATE KEY-----\r\nLINE1\r\n\r\nLINE2\r\n-----END PRIVATE KEY-----\r\n\r\n'
  local expected_key=$'-----BEGIN PRIVATE KEY-----\nLINE1\n\nLINE2\n-----END PRIVATE KEY-----\n'
  # Command substitution drops trailing newlines, so keep a sentinel.
  local actual_key
  actual_key="$(sanitize_p8 "$raw_key"; printf x)"
  actual_key="${actual_key%x}"
  assert_eq "p8 blank lines" "$actual_key" "$expected_key"
  assert_eq "p8 empty" "$(sanitize_p8 $'\n\n')" ""

  exit "$failed"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
fi

if [ -z "${GITHUB_ENV:-}" ]; then
  echo "GITHUB_ENV is not set. This script is for GitHub Actions." >&2
  exit 1
fi

pat="$(trim_ends "${GH_PAT:-}")"
publish_secret GH_PAT "$pat"
publish_secret GH_TOKEN "$pat"
publish_secret TEAMID "$(trim_ends "${TEAMID:-}")"
publish_secret FASTLANE_ISSUER_ID "$(trim_ends "${FASTLANE_ISSUER_ID:-}")"
publish_secret FASTLANE_KEY_ID "$(trim_ends "${FASTLANE_KEY_ID:-}")"
publish_secret MATCH_PASSWORD "$(trim_ends "${MATCH_PASSWORD:-}")"
publish_secret FASTLANE_KEY "$(sanitize_p8 "${FASTLANE_KEY:-}")"
