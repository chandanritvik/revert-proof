#!/usr/bin/env bash
#
# tests/wrapper-setup.sh CASE
#
# Builds a two-commit fixture inside the current repository so the action can
# be exercised through its own action.yml in CI. The first commit is the "base"
# state; the second is a PR-shaped change. Prints the base commit to
# GITHUB_OUTPUT so the workflow can pass it as base-sha.
#
# Cases: covered, broken, uncovered, no-tests

set -euo pipefail

case_name=${1:?usage: wrapper-setup.sh CASE}

git config user.email "smoke@example.com"
git config user.name "smoke"

mkdir -p smoke/tests
: > smoke/tests/__init__.py

# ---- base state -------------------------------------------------------------
case $case_name in
  covered|broken|no-tests)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a - b
PY
    ;;
  uncovered)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a + b


def helper(a, b):
    return a + b
PY
    ;;
  *)
    echo "unknown case: $case_name" >&2
    exit 2
    ;;
esac

git add -A
git commit -qm "smoke base: $case_name"
base=$(git rev-parse HEAD)

# ---- the change -------------------------------------------------------------
case $case_name in
  covered)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a + b
PY
    cat > smoke/tests/test_math.py <<'PY'
import unittest

from mathx import add


class TestAdd(unittest.TestCase):
    def test_add(self):
        self.assertEqual(add(2, 3), 5)
PY
    ;;
  broken)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a + b
PY
    cat > smoke/tests/test_math.py <<'PY'
import unittest

from mathx import add


class TestAdd(unittest.TestCase):
    def test_add(self):
        self.assertEqual(add(2, 3), 9)
PY
    ;;
  uncovered)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a + b


def helper(a, b):
    return b + a
PY
    cat > smoke/tests/test_math.py <<'PY'
import unittest


class TestNothing(unittest.TestCase):
    def test_always_true(self):
        self.assertTrue(True)
PY
    ;;
  no-tests)
    cat > smoke/mathx.py <<'PY'
def add(a, b):
    return a + b
PY
    ;;
esac

git add -A
git commit -qm "smoke change: $case_name"

echo "base=$base" >> "${GITHUB_OUTPUT:-/dev/null}"
