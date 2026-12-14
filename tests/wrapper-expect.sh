#!/usr/bin/env bash
#
# tests/wrapper-expect.sh CASE — the verdict the wrapper must report for a
# fixture built by wrapper-setup.sh.

set -euo pipefail

case ${1:?usage: wrapper-expect.sh CASE} in
  covered) echo COVERED ;;
  broken) echo BROKEN ;;
  uncovered) echo UNCOVERED ;;
  no-tests) echo NO_TESTS ;;
  *) echo "unknown case: $1" >&2; exit 2 ;;
esac
