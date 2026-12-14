#!/usr/bin/env bash
#
# tests/formats.sh — parser-level tests for scripts/counts.sh.
#
# End-to-end fixtures are good at proving the verdict logic, and bad at
# covering every framework's summary format: each one would need a throwaway
# repository plus a fake runner. These feed sample logs straight to the parser.

set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/scripts/counts.sh"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ok=0
bad=0

check() { # name pass fail
  if [ "$C_PASS" = "$2" ] && [ "$C_FAIL" = "$3" ]; then
    printf 'ok   %s\n' "$1"
    ok=$((ok + 1))
  else
    printf '%s: FAIL %s — expected pass=%s fail=%s, got pass=%s fail=%s\n' \
      "${0##*/}" "$1" "$2" "$3" "${C_PASS:-<empty>}" "${C_FAIL:-<empty>}"
    bad=$((bad + 1))
  fi
}

log() { # name, then stdin -> file
  cat > "$work/$1"
  echo "$work/$1"
}

# tape prints two spaces after the label; a single-space regex misses it.
parse_counts "$(log tap <<'EOF'
1..318
ok 1 should be equal
not ok 2 should be equal
# tests 318
# pass  314
# fail  4
EOF
)"
check "tap with two spaces" 314 4

parse_counts "$(log pytest <<'EOF'
FAILED tests/test_api.py::test_one - AssertionError
FAILED tests/test_api.py::test_two - AssertionError
=========== 4 failed, 314 passed in 0.53s ===========
EOF
)"
check "pytest summary" 314 4

parse_counts "$(log jest <<'EOF'
Tests:       4 failed, 314 passed, 318 total
EOF
)"
check "jest summary" 314 4

parse_counts "$(log unittest <<'EOF'
FAILED (failures=4, errors=1)
EOF
)"
check "unittest failures plus errors" "" 5

parse_counts "$(log mocha <<'EOF'
  314 passing (2s)
  4 failing
EOF
)"
check "mocha, counts on separate lines" 314 4

parse_counts "$(log go <<'EOF'
--- PASS: TestAdd (0.00s)
--- PASS: TestSub (0.00s)
--- FAIL: TestMul (0.00s)
FAIL
EOF
)"
check "go test lines" 2 1

parse_counts "$(log rspec <<'EOF'
4 examples, 1 failure
EOF
)"
check "rspec summary" 4 1

parse_counts "$(log build <<'EOF'
src/mathx.py:3: SyntaxError: invalid syntax
EOF
)"
check "a build error reports no counts" "" ""

parse_counts "$(log empty <<'EOF'
nothing here looks like a summary
EOF
)"
check "unrecognised output reports no counts" "" ""

parse_counts "$(log cargo <<'EOF'
running 4 tests
test add ... ok
test sub ... FAILED

failures:

---- sub stdout ----
thread 'sub' panicked at 'assertion failed'

test result: FAILED. 3 passed; 1 failed; 0 ignored; 0 measured; 0 filtered out
EOF
)"
check "cargo test summary" 3 1

printf '\n%d passed, %d failed\n' "$ok" "$bad"
[ "$bad" -eq 0 ]
