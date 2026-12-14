#!/usr/bin/env bash
#
# counts.sh — extract "how many tests passed / failed" from common test output.
#
# Sourced by revert-proof.sh and by tests/formats.sh. Kept separate so the
# parsers can be tested directly, without building throwaway repositories for
# every framework's summary format.
#
# Sets two globals, each empty when the format was not recognised:
#   C_PASS  number of passing tests
#   C_FAIL  number of failing tests
#
# A count is weaker evidence than a failure that names the test file, and much
# stronger than a log that only proves something crashed. The caller decides
# what to do with that difference; this file only reports what it can see.

C_PASS=""
C_FAIL=""

count_of() { # regex, line
  printf '%s' "$2" | grep -Eo "$1" | grep -Eo '[0-9]+' | tail -1
}

parse_counts() {
  local log=$1 line v
  C_PASS=""
  C_FAIL=""

  # TAP. Watch the whitespace: tape prints "# pass  314" with two spaces.
  line=$(grep -E '^# pass[[:space:]]+[0-9]+' "$log" 2>/dev/null | tail -1)
  [ -n "$line" ] && C_PASS=$(printf '%s' "$line" | grep -Eo '[0-9]+')
  line=$(grep -E '^# fail[[:space:]]+[0-9]+' "$log" 2>/dev/null | tail -1)
  [ -n "$line" ] && C_FAIL=$(printf '%s' "$line" | grep -Eo '[0-9]+')

  # Jest, vitest: "Tests:       4 failed, 314 passed, 318 total"
  line=$(grep -E '^Tests:' "$log" 2>/dev/null | tail -1)
  if [ -n "$line" ]; then
    v=$(count_of '[0-9]+ failed' "$line"); [ -n "$v" ] && [ -z "$C_FAIL" ] && C_FAIL=$v
    v=$(count_of '[0-9]+ passed' "$line"); [ -n "$v" ] && [ -z "$C_PASS" ] && C_PASS=$v
  fi

  # pytest: "===== 4 failed, 314 passed in 0.53s ====="
  line=$(grep -E '=+ .*(passed|failed|error).* in [0-9.]+s' "$log" 2>/dev/null | tail -1)
  if [ -n "$line" ]; then
    v=$(count_of '[0-9]+ failed' "$line"); [ -n "$v" ] && [ -z "$C_FAIL" ] && C_FAIL=$v
    v=$(count_of '[0-9]+ passed' "$line"); [ -n "$v" ] && [ -z "$C_PASS" ] && C_PASS=$v
  fi

  # unittest: "FAILED (failures=4, errors=1)"
  line=$(grep -E '^FAILED \(' "$log" 2>/dev/null | tail -1)
  if [ -n "$line" ] && [ -z "$C_FAIL" ]; then
    v=$(printf '%s' "$line" | grep -Eo '(failures|errors)=[0-9]+' | grep -Eo '[0-9]+' \
      | awk '{s += $1} END {print s + 0}')
    [ "$v" -gt 0 ] && C_FAIL=$v
  fi

  # Mocha prints the two counts on separate lines.
  v=$(grep -Eo '[0-9]+ failing' "$log" 2>/dev/null | tail -1 | grep -Eo '[0-9]+')
  [ -n "$v" ] && [ -z "$C_FAIL" ] && C_FAIL=$v
  v=$(grep -Eo '[0-9]+ passing' "$log" 2>/dev/null | tail -1 | grep -Eo '[0-9]+')
  [ -n "$v" ] && [ -z "$C_PASS" ] && C_PASS=$v

  # go test: "--- FAIL: TestX" / "--- PASS: TestY"
  if [ -z "$C_FAIL" ]; then
    v=$(grep -cE '^--- FAIL' "$log" 2>/dev/null)
    [ "$v" -gt 0 ] && C_FAIL=$v
    v=$(grep -cE '^--- PASS' "$log" 2>/dev/null)
    [ "$v" -gt 0 ] && [ -z "$C_PASS" ] && C_PASS=$v
  fi

  # RSpec: "4 examples, 1 failure"
  line=$(grep -E '[0-9]+ examples?, [0-9]+ failures?' "$log" 2>/dev/null | tail -1)
  if [ -n "$line" ]; then
    v=$(count_of '[0-9]+ examples?' "$line"); [ -n "$v" ] && [ -z "$C_PASS" ] && C_PASS=$v
    v=$(count_of '[0-9]+ failures?' "$line"); [ -n "$v" ] && [ -z "$C_FAIL" ] && C_FAIL=$v
  fi

  # cargo test: "test result: FAILED. 3 passed; 1 failed; 0 ignored"
  line=$(grep -E 'test result: (ok|FAILED)\.' "$log" 2>/dev/null | tail -1)
  if [ -n "$line" ]; then
    v=$(count_of '[0-9]+ passed' "$line"); [ -n "$v" ] && [ -z "$C_PASS" ] && C_PASS=$v
    v=$(count_of '[0-9]+ failed' "$line"); [ -n "$v" ] && [ -z "$C_FAIL" ] && C_FAIL=$v
  fi
}
