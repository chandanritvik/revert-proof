# fails-without-fix

A GitHub Action that answers one question about a pull request:

> Do the tests this PR adds or changes actually fail when its source change is removed?

Review time is dominated by re-deriving what the author asserted. This turns one of those assertions into a fact: revert the non-test source files the PR touched, rerun the project's own test command, and report what happens.

It is a small, readable shell script. You can read the whole thing in a couple of minutes before putting it in your CI, which is the point.

## Verdicts

| Verdict | Meaning |
|---|---|
| `COVERED` | The suite fails after the source is reverted, and the failure names the changed tests. |
| `UNCOVERED` | The suite still passes after reverting. The new tests do not exercise the change. |
| `NO_TESTS` | Source changed, no test added or changed. |
| `BROKEN` | The suite fails *with* the change, so there is no passing baseline to compare against. |
| `UNVERIFIED` | The reverted run failed, but not visibly in the changed tests. Usually a build or import error. Worth a human look, not proof. |
| `SKIP` | No source changed: docs, manifests, lockfiles only. |

`UNVERIFIED` exists because a build error also exits non-zero. Treating that as proof is how tools manufacture false confidence; this one refuses to.

## Usage

```yaml
name: fails-without-fix
on: pull_request

permissions:
  contents: read

jobs:
  proof:
    runs-on: ubuntu-latest
    steps:
      # Required: the check compares against the merge base.
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0

      - uses: actions/setup-node@v4
        with:
          node-version: 22

      - run: npm ci

      - uses: chandanritvik/fails-without-fix@v1
        with:
          test-command: npm test
          # fail-on: uncovered
```

The report is written to the job summary. Nothing is posted to the PR.

## Inputs

| Input | Required | Default | Meaning |
|---|---|---|---|
| `test-command` | yes | | Runs the project's tests, e.g. `npm test`, `pytest -q`, `go test ./...`. |
| `build-command` | no | empty | Run before **every** test run when the project bundles or compiles. Without it, a stale artifact makes a correct result look wrong. |
| `base-sha` | no | PR base commit | Commit to diff against and revert to. |
| `test-paths` | no | built-in list | Extended regex matching test file paths, replacing the default. |
| `fail-on` | no | `none` | `none`, `uncovered`, or `any`. Report-only by default. |
| `working-directory` | no | `.` | Directory to run commands in, if the tests live in a subdirectory. |

## Outputs

| Output | Values |
|---|---|
| `verdict` | One of the six above. |
| `tests-depend-on-change` | `true` only for `COVERED`. |

## What it deliberately does not do

- **No authorship detection.** No AI detector is reliable, and a false accusation against a real contributor costs more than the spam it would catch. This measures artifacts, not people.
- **No commenting, no pushing, no history rewriting.** It reports into the summary and exits.
- **No judgement of correctness.** A `COVERED` verdict says the tests depend on the change, not that the change is right, or that the issue was real.
- **No magic test command.** It runs what you tell it to run.

## Safety

The check rewrites tracked source files in the working tree for the duration of the run, then restores them byte-for-byte with `git show HEAD:path > path`. It touches only files the PR changed and only non-test ones.

- It refuses to start if **tracked** files have uncommitted changes. Untracked files — `node_modules`, caches, build output — are allowed.
- It never writes to the git index, so a failed or interrupted run cannot leave staged changes behind.
- If the tree does not come back clean, it warns loudly.

Because it mutates the working tree while running, do not run it concurrently with other steps that read those files. Run it as its own job or after everything else in a job.

## Validation

- **Fixture harness:** `tests/run.sh` covers all six verdicts, both `fail-on` modes, the side notes, the restore guarantee, the dirty-tree refusal, and the generic-filename guard. 18 checks.
- **A real pull request:** a fix whose suite is data-driven (`test/index.html` case table). With the change: 318 tests pass. Source reverted: 4 fail. Verdict: `UNVERIFIED`, because the runner prints case names and not the changed file. That is the correct answer — a human still has to read it — and it is the reason this tool reports instead of blocking.

## Known limits

- **Test file detection is heuristic** (path patterns for the common ecosystems). Override with `test-paths` if your layout is unusual.
- **Renames** are reported by their new path only, so the old path is not reverted. Rare in small fixes.
- **Fixture-driven suites** (data tables, snapshot files, JSON case lists) often produce `UNVERIFIED` rather than `COVERED`, because the test runner reports the case, not the file that contains it. The verdict stays honest; you just have to look.
- **`fetch-depth: 0` is required** for the merge-base comparison to be meaningful.
- **Cached compiled artifacts can lie.** Python bytecode, cached bundles and stale build output are not invalidated by rewriting the source. In testing, a same-length edit (`a + b` → `a - b`) made Python reuse its `.pyc` and report `UNCOVERED` for a test that does fail. Use `build-command` to clear or rebuild them; for Python, `PYTHONDONTWRITEBYTECODE=1` in the test command is enough:
  ```yaml
  test-command: PYTHONDONTWRITEBYTECODE=1 pytest -q
  ```
- **One test command per run.** A monorepo that needs per-package commands needs either `working-directory` per job or a wrapper script.

## Development

```bash
bash tests/run.sh
```

Creates throwaway repositories in a temp directory and asserts every verdict, both `fail-on` modes, the lockfile/version notes, the restore guarantee, and the dirty-tree refusal. 18 checks. Shell code is written for bash 3.2 so it also runs on a stock macOS shell.

## Status and maintenance

Maintained by one person, with no SLA. `v1` is a moving tag; releases are cut as `v1.x.y`. If it stops being maintained it will be archived with a notice rather than left to rot, because an action referenced from someone else's workflow is a supply-chain dependency.

## Licence

MIT.
