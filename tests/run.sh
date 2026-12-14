#!/usr/bin/env bash
#
# tests/run.sh — exercises every verdict path against throwaway repositories.
#
# Bash 3.2 compatible on purpose: it has to run on a stock macOS shell.

set -uo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
script=$here/scripts/revert-proof.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

ok=0
bad=0

pass() { printf 'ok   %s\n' "$1"; ok=$((ok + 1)); }
fail() { printf 'FAIL %s\n' "$1"; bad=$((bad + 1)); }

expect() { # name needle haystack
  if printf '%s' "$3" | grep -q -- "$2"; then pass "$1"; else
    fail "$1"
    printf '     expected to find: %s\n' "$2"
    printf '%s\n' "$3" | sed 's/^/     | /'
  fi
}

expect_clean() { # name dir
  if [ -z "$(git -C "$2" status --porcelain --untracked-files=no)" ]; then pass "$1"; else
    fail "$1"
    git -C "$2" status --short | sed 's/^/     | /'
  fi
}

newrepo() {
  local d=$work/$1
  mkdir -p "$d"
  git -C "$d" init -q -b main
  git -C "$d" config user.email test@example.com
  git -C "$d" config user.name test
  echo "$d"
}

commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }
sha() { git -C "$1" rev-parse HEAD; }

run() { # dir base command [extra env...]
  local d=$1 b=$2 c=$3
  shift 3
  ( cd "$d" && env INPUT_BASE_SHA="$b" INPUT_TEST_COMMAND="$c" "$@" bash "$script" ) 2>&1
}

unittest_cmd='PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -t . -q'

# ------------------------------------------------------------ 1. covered
d=$(newrepo covered)
mkdir -p "$d/src" "$d/tests" && : > "$d/tests/__init__.py"
printf 'def add(a, b):\n    return a - b\n' > "$d/src/mathx.py"
commit "$d" "buggy add"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n' > "$d/src/mathx.py"
printf 'import unittest\nfrom src.mathx import add\n\n\nclass TestAdd(unittest.TestCase):\n    def test_add(self):\n        self.assertEqual(add(2, 3), 5)\n' > "$d/tests/test_math.py"
commit "$d" "fix add and cover it"
out=$(run "$d" "$base" "$unittest_cmd")
expect "covered: verdict is COVERED" "COVERED" "$out"
expect "covered: names the reverted run" "suite with change reverted | exit" "$out"
expect "covered: evidence is the named file" "evidence | named" "$out"
expect_clean "covered: working tree restored" "$d"

# ------------------------------------------------------------ 2. uncovered
d=$(newrepo uncovered)
mkdir -p "$d/src" "$d/tests" && : > "$d/tests/__init__.py"
printf 'def add(a, b):\n    return a + b\n\n\ndef unused(a, b):\n    return a + b\n' > "$d/src/mathx.py"
commit "$d" "broken add"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n\n\ndef unused(a, b):\n    return b + a\n' > "$d/src/mathx.py"
printf 'import unittest\n\n\nclass TestNothing(unittest.TestCase):\n    def test_always_true(self):\n        self.assertTrue(True)\n' > "$d/tests/test_math.py"
commit "$d" "change a helper, add a test that asserts nothing"
out=$(run "$d" "$base" "$unittest_cmd")
expect "uncovered: verdict is UNCOVERED" "UNCOVERED" "$out"
expect_clean "uncovered: working tree restored" "$d"

out=$(run "$d" "$base" "$unittest_cmd")
if [ $? -eq 0 ]; then pass "uncovered: default fail-on does not fail the step"; else fail "uncovered: default fail-on does not fail the step"; fi

out=$(run "$d" "$base" "$unittest_cmd" INPUT_FAIL_ON=uncovered)
if [ $? -eq 1 ]; then pass "uncovered: fail-on=uncovered fails the step"; else fail "uncovered: fail-on=uncovered fails the step"; fi

# ------------------------------------------------------------ 3. no tests
d=$(newrepo notests)
mkdir -p "$d/src"
printf 'def add(a, b):\n    return a - b\n' > "$d/src/mathx.py"
commit "$d" "buggy add"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n' > "$d/src/mathx.py"
commit "$d" "fix without a test"
out=$(run "$d" "$base" "$unittest_cmd")
expect "no-tests: verdict is NO_TESTS" "NO_TESTS" "$out"

out=$(run "$d" "$base" "$unittest_cmd" INPUT_FAIL_ON=any)
if [ $? -eq 1 ]; then pass "no-tests: fail-on=any fails the step"; else fail "no-tests: fail-on=any fails the step"; fi

# ------------------------------------------------------------ 4. broken
d=$(newrepo broken)
mkdir -p "$d/src" "$d/tests" && : > "$d/tests/__init__.py"
printf 'def add(a, b):\n    return a - b\n' > "$d/src/mathx.py"
commit "$d" "buggy add"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n' > "$d/src/mathx.py"
printf 'import unittest\nfrom src.mathx import add\n\n\nclass TestAdd(unittest.TestCase):\n    def test_add(self):\n        self.assertEqual(add(2, 3), 9)\n' > "$d/tests/test_math.py"
commit "$d" "wrong expectation"
out=$(run "$d" "$base" "$unittest_cmd")
expect "broken: verdict is BROKEN" "BROKEN" "$out"

# ------------------------------------------------------------ 5. unverified
d=$(newrepo unverified)
mkdir -p "$d/src" "$d/tests" && : > "$d/tests/__init__.py"
printf 'def add(a, b):\nreturn a + b\n' > "$d/src/mathx.py"
commit "$d" "syntax error"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n' > "$d/src/mathx.py"
printf 'import unittest\nfrom src.mathx import add\n\n\nclass TestAdd(unittest.TestCase):\n    def test_add(self):\n        self.assertEqual(add(2, 3), 5)\n' > "$d/tests/test_math.py"
commit "$d" "fix syntax and cover it"
out=$(run "$d" "$base" "$unittest_cmd" INPUT_BUILD_COMMAND='python3 -c "import src.mathx"')
expect "unverified: verdict is UNVERIFIED" "UNVERIFIED" "$out"
expect_clean "unverified: working tree restored" "$d"

# ------------------------------------------------------------ 6. skip
d=$(newrepo skipdocs)
printf 'hello\n' > "$d/README.md"
git -C "$d" add -A && git -C "$d" commit -qm "readme"
base=$(sha "$d")
printf 'hello world\n' > "$d/README.md"
commit "$d" "docs only"
out=$(run "$d" "$base" "$unittest_cmd")
expect "skip: verdict is SKIP" "SKIP" "$out"

# ------------------------------------------------------------ 7. side notes
d=$(newrepo meta)
printf '{\n  "name": "x",\n  "version": "1.0.0"\n}\n' > "$d/package.json"
git -C "$d" add -A && git -C "$d" commit -qm "manifest"
base=$(sha "$d")
printf '{\n  "name": "x",\n  "version": "1.1.0"\n}\n' > "$d/package.json"
printf '{}\n' > "$d/package-lock.json"
commit "$d" "bump everything"
out=$(run "$d" "$base" "$unittest_cmd")
expect "meta: report lists the lock file" "package-lock.json" "$out"
expect "meta: report flags the version bump" "bumped in" "$out"
expect "meta: does not invent a source change" "SKIP" "$out"

# ------------------------------------------------------------ 8. dirty tree
d=$(newrepo dirty)
mkdir -p "$d/src"
printf 'x = 1\n' > "$d/src/x.py"
commit "$d" "one"
base=$(sha "$d")
printf 'x = 2\n' > "$d/src/x.py"
commit "$d" "two"
printf 'scratch\n' > "$d/scratch.txt"
printf 'x = 2\n\n# uncommitted edit\n' > "$d/src/x.py"
run "$d" "$base" "$unittest_cmd" >/dev/null 2>&1
if [ $? -eq 2 ]; then pass "dirty: refuses to rewrite an unclean tree"; else fail "dirty: refuses to rewrite an unclean tree"; fi

# ------------------------------------------------------------ 9. generic fixture
# A changed fixture named test/index.json must not make the word "index"
# appearing anywhere in the log count as proof. This mirrors data-driven
# suites (HTML tables, snapshot files) where the runner prints case names.
d=$(newrepo generic)
mkdir -p "$d/src" "$d/test"
cat > "$d/src/mathx.py" <<'PY'
def add(a, b):
    return a - b
PY
cat > "$d/run_cases.py" <<'PY'
import json
import sys

from src.mathx import add

cases = json.load(open("test/index.json"))
cases = cases if isinstance(cases, list) else [cases]
for case in cases:
    if add(case["a"], case["b"]) != case["want"]:
        print("FAIL: %s" % case["name"])
        sys.exit(1)
PY
commit "$d" "buggy add, with a case runner"
base=$(sha "$d")
cat > "$d/src/mathx.py" <<'PY'
def add(a, b):
    return a + b
PY
cat > "$d/test/index.json" <<'JSON'
{"name": "index case", "a": 2, "b": 3, "want": 5}
JSON
commit "$d" "fix, plus a generically named fixture"
out=$(run "$d" "$base" 'PYTHONDONTWRITEBYTECODE=1 python3 run_cases.py')
expect "generic: a common fixture name is not treated as proof" "UNVERIFIED" "$out"

# ------------------------------------------------------------ 10. summary counts
# The case that matters for fixture-driven suites: the changed file is a data
# table, the runner prints only counts, and the tests still demonstrably depend
# on the change. Evidence should be labelled "summary", not "named".
d=$(newrepo tap)
mkdir -p "$d/src" "$d/test"
cat > "$d/src/mathx.py" <<'PY'
def add(a, b):
    return a - b
PY
cat > "$d/run_cases.py" <<'PY'
import json
import sys

from src.mathx import add

cases = json.load(open("test/cases.json"))
passed = failed = 0
for case in cases:
    if add(case["a"], case["b"]) == case["want"]:
        passed += 1
        print("ok %d %s" % (passed + failed, case["name"]))
    else:
        failed += 1
        print("not ok %d %s" % (passed + failed, case["name"]))
print("1..%d" % (passed + failed))
print("# pass  %d" % passed)
print("# fail  %d" % failed)
sys.exit(1 if failed else 0)
PY
commit "$d" "buggy add, with a TAP-style runner"
base=$(sha "$d")
cat > "$d/src/mathx.py" <<'PY'
def add(a, b):
    return a + b
PY
cat > "$d/test/cases.json" <<'JSON'
[{"name": "add three", "a": 2, "b": 3, "want": 5}]
JSON
commit "$d" "fix, plus a data-table fixture"
out=$(run "$d" "$base" 'PYTHONDONTWRITEBYTECODE=1 python3 run_cases.py')
expect "summary: fixture change proven by the failure count" "COVERED" "$out"
expect "summary: evidence is labelled as a summary" "evidence | summary" "$out"
expect "summary: reports the failure count" "failures after revert | 1 of 1" "$out"
expect_clean "summary: working tree restored" "$d"

# ------------------------------------------------------------ 11. flaky
# A run that fails once and passes on retry must not be reported as proof.
d=$(newrepo flaky)
mkdir -p "$d/src"
cat > "$d/flaky_tests.sh" <<'SH'
#!/usr/bin/env bash
n=$(cat .counter 2>/dev/null || echo 0)
n=$((n + 1))
echo "$n" > .counter
if [ $((n % 2)) -eq 0 ]; then echo "FAIL attempt $n"; exit 1; fi
echo "PASS attempt $n"
SH
printf 'x = 1\n' > "$d/src/one.py"
commit "$d" "a source file, and a runner that alternates"
base=$(sha "$d")
printf 'x = 2\n' > "$d/src/one.py"
printf 'assert True\n' > "$d/behaviour_test.py"
commit "$d" "change the source, add a test"
rm -f "$d/.counter"
out=$(run "$d" "$base" 'bash flaky_tests.sh')
expect "flaky: retry turns a one-off failure into FLAKY" "FLAKY" "$out"
if printf '%s' "$out" | grep -q "COVERED"; then fail "flaky: must not claim COVERED"; else pass "flaky: must not claim COVERED"; fi

rm -f "$d/.counter"
out=$(run "$d" "$base" 'bash flaky_tests.sh' INPUT_RETRIES=0)
expect "flaky: retries=0 leaves the result unproven" "UNVERIFIED" "$out"

rm -f "$d/.counter"
out=$(run "$d" "$base" 'bash flaky_tests.sh' INPUT_FAIL_ON=any)
if [ $? -eq 1 ]; then pass "flaky: fail-on=any fails the step"; else fail "flaky: fail-on=any fails the step"; fi

# ------------------------------------------------------------ 12. added module
# A PR that adds the module its tests import fails after the revert with
# nothing collected. That is not evidence that the tests exercise the change.
d=$(newrepo addedmodule)
mkdir -p "$d/src" "$d/tests" && : > "$d/tests/__init__.py" && : > "$d/src/__init__.py"
printf 'placeholder = True\n' > "$d/src/__init__.py"
commit "$d" "package without the module"
base=$(sha "$d")
printf 'def add(a, b):\n    return a + b\n' > "$d/src/mathx.py"
printf 'import unittest\nfrom src.mathx import add\n\n\nclass TestAdd(unittest.TestCase):\n    def test_add(self):\n        self.assertEqual(add(2, 3), 5)\n' > "$d/tests/test_math.py"
commit "$d" "add the module and its test"
out=$(run "$d" "$base" "$unittest_cmd")
expect "added module: import failure is not proof" "UNVERIFIED" "$out"
expect "added module: says why" "could not be collected" "$out"

# ------------------------------------------------------------ 13. shallow clone
d=$(newrepo shallow)
printf 'x = 1\n' > "$d/one.py"
commit "$d" "one"
printf 'x = 2\n' > "$d/one.py"
commit "$d" "two"
git clone -q --depth 1 "file://$d" "$work/shallow-clone"
out=$(run "$work/shallow-clone" "$(sha "$work/shallow-clone")" "$unittest_cmd")
expect "shallow: warns that the comparison is degraded" "shallow clone" "$out"

# ------------------------------------------------------------ summary
printf '\n%d passed, %d failed\n' "$ok" "$bad"
[ "$bad" -eq 0 ]
