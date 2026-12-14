#!/usr/bin/env bash
#
# revert-proof
#
# Proves one narrow property of a pull request: that the tests it adds or
# changes actually fail when the change under test is removed.
#
# It does not judge whether the change is correct, only whether the tests
# depend on it. It never edits history, never pushes, never comments. It
# rewrites source files in the working tree and restores them afterwards.
#
# Environment (set by action.yml, or export by hand for local use):
#   INPUT_BASE_SHA           commit to diff against and revert to (required)
#   INPUT_TEST_COMMAND       command that runs the project's tests (required)
#   INPUT_BUILD_COMMAND      command run before every test run (bundle, tsc)
#   INPUT_TEST_PATHS         ERE matching test file paths (override)
#   INPUT_FAIL_ON            none | uncovered | any        (default none)
#   INPUT_WORKING_DIRECTORY  directory to run commands in    (default .)
#   GITHUB_STEP_SUMMARY      markdown summary destination    (optional)
#   GITHUB_OUTPUT            step output destination         (optional)
#
# Exit: 0 verdict reported, 1 fail-on triggered, 2 check could not run.

set -uo pipefail

err()  { printf '::error::%s\n' "$*" >&2; }
warn() { printf '::warning::%s\n' "$*" >&2; }

script_dir=$(cd "$(dirname "$0")" && pwd)
. "$script_dir/counts.sh"

base=${INPUT_BASE_SHA:-}
test_command=${INPUT_TEST_COMMAND:-}
build_command=${INPUT_BUILD_COMMAND:-}
test_re=${INPUT_TEST_PATHS:-}
fail_on=${INPUT_FAIL_ON:-none}
retries=${INPUT_RETRIES:-1}
workdir=${INPUT_WORKING_DIRECTORY:-.}

[ -n "$base" ] || { err "base-sha is required"; exit 2; }
[ -n "$test_command" ] || { err "test-command is required"; exit 2; }
case $fail_on in
  none|uncovered|any) ;;
  *) err "fail-on must be none, uncovered or any"; exit 2 ;;
esac
case $retries in
  ""|*[!0-9]*) err "retries must be a whole number"; exit 2 ;;
esac

repo=$(git rev-parse --show-toplevel 2>/dev/null) || { err "not inside a git repository"; exit 2; }
cd "$repo" || exit 2

if ! git rev-parse --verify "$base^{commit}" >/dev/null 2>&1; then
  err "base commit not found: $base — check out with fetch-depth: 0"
  exit 2
fi

# Comparing against the merge base is the honest question: what would this
# branch look like without its own changes? A shallow clone cannot answer it,
# and a silent fallback changes what is being compared, so say so.
if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
  warn "shallow clone: the comparison is only meaningful with fetch-depth: 0"
fi
mb=$(git merge-base "$base" HEAD 2>/dev/null) || mb=""
if [ -z "$mb" ]; then
  warn "could not compute a merge base with $base; comparing against that commit directly"
  mb=$base
fi

run_dir=$repo/$workdir
if [ ! -d "$run_dir" ]; then err "working-directory not found: $workdir"; exit 2; fi

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  err "tracked files have uncommitted changes; refusing to rewrite them"
  exit 2
fi

# ---------------------------------------------------------------- classify
# Paths are relative to the repository root, as git reports them.
default_test_re='(^|/)(tests?|__tests__|spec|testdata|e2e)/'
default_test_re="$default_test_re"'|(^|/)(test_[^/]+|conftest)\.py$'
default_test_re="$default_test_re"'|_test\.(py|go|rb|rs|ex|exs|c|cc|cpp|cs|java|kt|php|dart)$'
default_test_re="$default_test_re"'|(Test|Tests|Spec)\.(java|kt|cs|swift|php)$'
default_test_re="$default_test_re"'|\.(test|spec)\.[cm]?[jt]sx?$'
default_test_re="$default_test_re"'|_spec\.rb$'
test_re=${test_re:-$default_test_re}

deps_re='(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb|poetry\.lock|uv\.lock|Pipfile\.lock|Cargo\.lock|go\.sum|Gemfile\.lock|composer\.lock|mix\.lock|pubspec\.lock|flake\.lock|packages\.lock\.json)$'
deps_re="$deps_re"'|(^|/)requirements[^/]*\.txt$'

other_re='(^|/)(docs?|examples?|\.github)/'
other_re="$other_re"'|\.(md|markdown|rst|adoc)$'
other_re="$other_re"'|(^|/)(LICENSE|COPYING|NOTICE|AUTHORS|CODEOWNERS)(\.[a-z]+)?$'

# Manifests and config are neither source nor tests: changing them should not
# make an otherwise test-less PR look like it has an untested code change.
meta_re='(^|/)(package\.json|pyproject\.toml|setup\.py|setup\.cfg|Cargo\.toml|composer\.json|go\.mod|tsconfig[^/]*\.json|Makefile|Justfile|Dockerfile|tox\.ini|noxfile\.py|MANIFEST\.in)$'
meta_re="$meta_re"'|(^|/)\.[^/]+(rc|config)(\.(json|js|yml|yaml|toml))?$'

changed=$(git diff --name-only --diff-filter=ACMRD "$mb"...HEAD)

src_list=""; test_list=""; dep_list=""; other_list=""
n_src=0; n_test=0; n_dep=0; n_other=0

while IFS= read -r f; do
  [ -z "$f" ] && continue
  if printf '%s' "$f" | grep -Eq "$test_re"; then
    test_list="$test_list$f"$'\n'; n_test=$((n_test + 1))
  elif printf '%s' "$f" | grep -Eq "$deps_re"; then
    dep_list="$dep_list$f"$'\n'; n_dep=$((n_dep + 1))
  elif printf '%s' "$f" | grep -Eq "$meta_re"; then
    other_list="$other_list$f"$'\n'; n_other=$((n_other + 1))
  elif printf '%s' "$f" | grep -Eq "$other_re"; then
    other_list="$other_list$f"$'\n'; n_other=$((n_other + 1))
  else
    src_list="$src_list$f"$'\n'; n_src=$((n_src + 1))
  fi
done <<< "$changed"

# ---------------------------------------------------------------- revert
# `git show ref:path > path` is deliberate: redirecting bytes never touches
# the index, and never silently no-ops the way a stash can.
reverted=0

revert_sources() {
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    if git cat-file -e "$mb:$p" 2>/dev/null; then
      git show "$mb:$p" > "$p"     # file existed before: restore old content
    else
      rm -f "$p"                   # file is new in the PR: it should not exist
    fi
  done <<< "$src_list"
  reverted=1
}

restore_sources() {
  [ "$reverted" -eq 1 ] || return 0
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    if git cat-file -e "HEAD:$p" 2>/dev/null; then
      mkdir -p "$(dirname "$p")"
      git show "HEAD:$p" > "$p"
    else
      rm -f "$p"
    fi
  done <<< "$src_list"
  reverted=0
}

log_with=$(mktemp)
log_without=$(mktemp)
report=$(mktemp)

cleanup() {
  restore_sources
  rm -f "$log_with" "$log_without" "$report"
}
trap cleanup EXIT

# ---------------------------------------------------------------- run
# Echoes the exit status of the suite. Build first when one is configured:
# a stale artifact makes a correct result look wrong in either direction.
RUN_RC=0
RUN_PHASE=ok   # ok | build | tests

# Sets RUN_RC and RUN_PHASE instead of echoing, so a build failure is
# distinguishable from a test failure. That distinction is the difference
# between "the tests exercise the change" and "nothing even compiled".
run_suite() {
  local log=$1
  RUN_RC=0
  RUN_PHASE=ok
  if [ -n "$build_command" ]; then
    if ! ( cd "$run_dir" && eval "$build_command" ) >"$log" 2>&1; then
      RUN_PHASE=build
      RUN_RC=1
      return 0
    fi
  fi
  if ! ( cd "$run_dir" && eval "$test_command" ) >>"$log" 2>&1; then
    RUN_PHASE=tests
    RUN_RC=1
    return 0
  fi
}

# ---------------------------------------------------------------- verdict
verdict=SKIP
detail="no test or source files changed"
evidence=none
with_rc=-1
without_rc=-1
with_phase=-
without_phase=-
with_pass=""
with_fail=""
without_pass=""
without_fail=""

if [ "$n_test" -eq 0 ] && [ "$n_src" -eq 0 ]; then
  verdict=SKIP
  detail="no test or source files changed"
elif [ "$n_test" -eq 0 ]; then
  verdict=NO_TESTS
  detail="source changed but no test was added or changed"
elif [ "$n_src" -eq 0 ]; then
  verdict=SKIP
  detail="tests changed but no source changed"
else
  # Retries exist so a single intermittent failure is not mistaken for
  # evidence, in either direction.
  attempt=0
  while :; do
    run_suite "$log_with"
    with_rc=$RUN_RC
    with_phase=$RUN_PHASE
    [ "$with_rc" -eq 0 ] && break
    [ "$attempt" -ge "$retries" ] && break
    attempt=$((attempt + 1))
  done
  parse_counts "$log_with"
  with_pass=$C_PASS
  with_fail=$C_FAIL

  if [ "$with_rc" -ne 0 ]; then
    verdict=BROKEN
    if [ "$with_phase" = build ]; then
      detail="the build fails with the change applied, so there is no passing baseline"
    else
      detail="the suite fails with the change applied, so there is no passing baseline"
    fi
  else
    revert_sources
    attempt=0
    while :; do
      run_suite "$log_without"
      without_rc=$RUN_RC
      without_phase=$RUN_PHASE
      [ "$without_rc" -eq 0 ] && break
      [ "$attempt" -ge "$retries" ] && break
      attempt=$((attempt + 1))
    done
    restore_sources
    parse_counts "$log_without"
    without_pass=$C_PASS
    without_fail=$C_FAIL

    if [ "$without_rc" -eq 0 ]; then
      if [ "$attempt" -gt 0 ]; then
        verdict=FLAKY
        detail="the suite failed once without the change and passed on retry: the result is not deterministic, so it proves nothing"
      else
        verdict=UNCOVERED
        detail="the suite still passes with the source change reverted: the new tests do not exercise it"
      fi
    elif [ "$without_phase" = build ]; then
      verdict=UNVERIFIED
      detail="the build fails once the change is reverted, so the tests never ran; a build error is not proof"
    else
      # A PR that *adds* the source file its tests import fails after the
      # revert with nothing collected. That proves the tests need the file to
      # exist, not that they exercise what it does.
      import_hint=0
      if grep -Eq 'ModuleNotFoundError|ImportError|No module named|Cannot find module|ERR_MODULE_NOT_FOUND|Cannot resolve module|error TS2307' "$log_without" 2>/dev/null; then
        import_hint=1
      fi

      # Strongest evidence: the failure names the test file the PR changed.
      tokens=""
      while IFS= read -r p; do
        [ -z "$p" ] && continue
        b=$(basename "$p")
        stem=$(printf '%s' "${b%.*}" | tr '[:upper:]' '[:lower:]')
        # The full path is distinctive enough to match on. The bare stem is
        # not, unless it is long and not a generic file name: matching "index"
        # or "utils" anywhere in a test log would be a false COVERED.
        tokens="$tokens$p
"
        case $stem in
          index|main|test|tests|spec|utils|util|helper|helpers|data|cases|fixtures|setup|init|app|core|base|common) ;;
          *) [ ${#stem} -ge 6 ] && tokens="$tokens$stem
" ;;
        esac
      done <<< "$test_list"

      if [ "$import_hint" -eq 1 ] && { [ -z "$without_pass" ] || [ "$without_pass" -eq 0 ]; }; then
        evidence=none
        verdict=UNVERIFIED
        detail="the tests could not be collected once the change was reverted (import or module error), so nothing was exercised"
      elif printf '%s' "$tokens" | grep -v '^$' | grep -Fq -f - "$log_without"; then
        evidence=named
        verdict=COVERED
        detail="the suite fails when the source change is reverted, and the failure names the changed tests"
      elif [ -n "$without_fail" ] && [ "$without_fail" -gt 0 ] \
        && { [ -z "$with_fail" ] || [ "$with_fail" -eq 0 ]; }; then
        # Fixture-driven suites report counts, not file names. Tests ran and
        # failed after the revert, and none failed before it, which is what the
        # check is asking. Weaker than a named file, so it is labelled.
        evidence=summary
        verdict=COVERED
        detail="the suite reports failing tests after the source change is reverted"
      else
        evidence=none
        verdict=UNVERIFIED
        detail="the reverted run failed without naming the changed tests or reporting a failure count, so it may be a crash rather than a test failure"
      fi
    fi
  fi
fi

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  warn "tracked files did not return to their original state; restore them before committing"
fi

# ---------------------------------------------------------------- side notes
bumps=""
for m in package.json pyproject.toml Cargo.toml composer.json setup.cfg setup.py; do
  if printf '%s' "$changed" | grep -qx "$m"; then
    if git diff "$mb"...HEAD -- "$m" | grep -Eq '^[+-].*"version"[[:space:]]*:|^[+-]version[[:space:]]*='; then
      bumps="$bumps $m"
    fi
  fi
done

if [ "$n_dep" -gt 0 ]; then
  warn "this PR changes dependency or lock files: $(printf '%s' "$dep_list" | tr '\n' ' ')"
fi
if [ -n "$bumps" ]; then
  warn "this PR appears to bump the version in:$bumps"
fi

# ---------------------------------------------------------------- report
n() { [ "$1" -eq 1 ] && echo "1 file" || echo "$1 files"; }

{
  printf '### revert-proof\n\n'
  printf '**%s** — %s\n\n' "$verdict" "$detail"

  if [ "$n_src" -gt 0 ] || [ "$n_test" -gt 0 ]; then
    printf '| |\n|---|---|\n'
    printf '| source changed | %s |\n' "$(n "$n_src")"
    printf '| tests changed | %s |\n' "$(n "$n_test")"
    [ "$with_rc" -ge 0 ] && printf '| suite with change | exit %s |\n' "$with_rc"
    [ "$without_rc" -ge 0 ] && printf '| suite with change reverted | exit %s |\n' "$without_rc"
    [ "$evidence" != none ] && printf '| evidence | %s |\n' "$evidence"
    if [ -n "$without_fail" ] && [ -n "$without_pass" ]; then
      printf '| failures after revert | %s of %s |\n' \
        "$without_fail" "$((without_pass + without_fail))"
    elif [ -n "$without_fail" ]; then
      printf '| failures after revert | %s |\n' "$without_fail"
    fi
    printf '\n'
  fi

  if [ "$n_dep" -gt 0 ]; then
    printf 'Dependency or lock files touched:\n\n'
    printf '%s' "$dep_list" | sed 's/^/- `/; s/$/`/'
    printf '\n'
  fi
  if [ -n "$bumps" ]; then
    printf 'Version bumped in:%s\n\n' "$bumps"
  fi

  if [ -s "$log_without" ] && [ "$verdict" != SKIP ]; then
    printf '<details><summary>reverted-run output (last 40 lines)</summary>\n\n```\n'
    tail -n 40 "$log_without"
    printf '```\n\n</details>\n'
  fi
} > "$report"

cat "$report"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY" 2>/dev/null || true
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  {
    printf 'verdict=%s\n' "$verdict"
    printf 'evidence=%s\n' "$evidence"
    if [ "$verdict" = COVERED ]; then
      printf 'tests-depend-on-change=true\n'
    else
      printf 'tests-depend-on-change=false\n'
    fi
  } >> "$GITHUB_OUTPUT"
fi

# ---------------------------------------------------------------- exit
do_fail=0
case $fail_on in
  none) : ;;
  uncovered)
    [ "$verdict" = UNCOVERED ] && do_fail=1
    ;;
  any)
    case $verdict in
      NO_TESTS|UNCOVERED|BROKEN|UNVERIFIED|FLAKY) do_fail=1 ;;
    esac
    ;;
esac

if [ "$do_fail" -eq 1 ]; then
  err "fail-on=$fail_on and verdict is $verdict"
  exit 1
fi
exit 0
