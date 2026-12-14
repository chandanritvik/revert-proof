# revert-proof

A GitHub Action that answers one question about a pull request:

> Do the tests this PR adds or changes actually fail when its source change is removed?

Review time is dominated by re-deriving what the author asserted. This turns one of those assertions into a fact: revert the non-test source files the PR touched, rerun the project's own test command, and report what happens.

It is a small, readable shell script. You can read the whole thing in a couple of minutes before putting it in your CI, which is the point.

![revert-proof checking a pull request](https://raw.githubusercontent.com/chandanritvik/revert-proof/main/demo.gif)

## Where it fits

There is no model in the loop. It does not read the diff, guess intent, or hold an opinion about style: it runs the suite twice and compares. So it cannot invent a finding, and it cannot be argued with — but it also cannot tell you the change is correct, only that the tests depend on it.

That makes it complementary to AI review bots rather than a competitor. They comment on what the diff looks like; this reports on what the suite does. It never comments on the pull request, adds no notification noise, needs no network round trip, and asks for no permission beyond `contents: read`.

## Verdicts

| Verdict | Meaning |
|---|---|
| `COVERED` | The suite fails after the source is reverted. See *Evidence* for how strong that claim is. |
| `UNCOVERED` | The suite still passes after reverting. The new tests do not exercise the change. |
| `NO_TESTS` | Source changed, no test added or changed. |
| `BROKEN` | The suite fails *with* the change, so there is no passing baseline to compare against. |
| `UNVERIFIED` | The reverted run failed without naming the changed tests or reporting a failure count. Usually a build or import error. Worth a human look, not proof. |
| `FLAKY` | The reverted run failed, then passed on retry. Not deterministic, therefore not proof. |
| `SKIP` | No source changed: docs, manifests, lockfiles only. |

`UNVERIFIED` exists because a build error also exits non-zero. Treating that as proof is how tools manufacture false confidence; this one refuses to.

## Evidence

`COVERED` is reported with the kind of evidence behind it, because two very different signals can justify the same verdict:

| `evidence` | What was seen | Strength |
|---|---|---|
| `named` | The failing output contains the path, or a distinctive name, of a test file the PR changed. | Strongest. The exact test that broke is identifiable. |
| `summary` | The runner reports a failure count that was zero before the revert and non-zero after it. Case tables and snapshots usually only offer this. | Good. Proves tests ran and failed *because* of the revert, but does not name which. |
| `none` | Neither. | Not proof. Reported as `UNVERIFIED`. |

Summary counts are read from TAP (`# pass` / `# fail`), Jest and Vitest (`Tests:`), pytest, unittest, Mocha, Go test, RSpec and cargo test. An unrecognised runner degrades to `UNVERIFIED` rather than guessing.

A failing run is retried once by default (`retries: 1`) before it is treated as evidence. A failure that disappears on a second attempt is intermittent, not proof, and is reported as `FLAKY`.

## Usage

```yaml
name: revert-proof
on: pull_request

permissions:
  contents: read

jobs:
  proof:
    runs-on: ubuntu-latest
    steps:
      # Required: the check compares against the merge base.
      - uses: actions/checkout@v5
        with:
          fetch-depth: 0

      - uses: actions/setup-node@v5
        with:
          node-version: 22

      - run: npm ci

      - uses: chandanritvik/revert-proof@v0.2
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
| `retries` | no | `1` | Extra attempts for a failing run, so a one-off failure is not read as evidence. `0` disables retrying. |
| `working-directory` | no | `.` | Directory to run commands in, if the tests live in a subdirectory. |

## Outputs

| Output | Values |
|---|---|
| `verdict` | One of the seven above. |
| `evidence` | `named`, `summary` or `none`. |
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

- **Fixture harness:** `tests/run.sh` — 30 checks covering every verdict, both `fail-on` modes, the side notes, the restore guarantee, the dirty-tree refusal, the generic-filename guard, and a fixture-driven suite verified by counts alone.
- **Parser harness:** `tests/formats.sh` — 9 checks over the failure-count formats of TAP, pytest, Jest, unittest, Mocha, Go test and RSpec, plus build-error and unrecognised output.
- **The wrapper, per verdict:** the `smoke` workflow builds four PR-shaped fixtures in CI and asserts that `action.yml` returns `COVERED`, `BROKEN`, `UNCOVERED` and `NO_TESTS`. Input mapping, `action_path` and the outputs are exercised there, not assumed.
- **Both suites run in CI** on Linux and macOS, which is also the portability check: macOS ships bash 3.2, so it exercises the older shell target.
- **The wrapper itself:** on 2026-12-14 the action was invoked as `uses: ./` in a real `pull_request` on this repository. Verdict `COVERED`, evidence `named`, reverted run exiting 1. The `smoke` workflow repeats that on every pull request here, so the packaging is exercised rather than assumed.
- **A real pull request elsewhere:** a fix whose suite is data-driven (an HTML case table). With the change: 318 tests pass. Source reverted: 4 fail. Verdict `COVERED`, evidence `summary`, reported as `4 of 318`. Before the count parser existed, the same run produced `UNVERIFIED` — the runner prints case names, not the changed file.

A sample report:

```
### revert-proof

**COVERED** — the suite reports failing tests after the source change is reverted

| |
|---|---|
| source changed | 1 file |
| tests changed | 1 file |
| suite with change | exit 0 |
| suite with change reverted | exit 1 |
| evidence | summary |
| failures after revert | 4 of 318 |
```

## Known limits

- **Test file detection is heuristic** (path patterns for the common ecosystems). Override with `test-paths` if your layout is unusual.
- **Renames** are reported by their new path only, so the old path is not reverted. Rare in small fixes.
- **Count parsing covers common formats only.** A runner with an unusual summary reports no counts, so a fixture-driven suite there degrades to `UNVERIFIED` instead of `COVERED`. That is the intended failure direction.
- **Flakiness is retried, not eliminated.** `retries` (default 1) catches a failure that vanishes on a second attempt and reports `FLAKY`. A test that fails consistently but for an unrelated reason still looks identical to a real one; nothing can tell those apart mechanically.
- **`fetch-depth: 0` is required** for the merge-base comparison to be meaningful.
- **Cached compiled artifacts can lie.** Python bytecode, cached bundles and stale build output are not invalidated by rewriting the source. In testing, a same-length edit (`a + b` → `a - b`) made Python reuse its `.pyc` and report `UNCOVERED` for a test that does fail. Use `build-command` to clear or rebuild them; for Python, `PYTHONDONTWRITEBYTECODE=1` in the test command is enough:
  ```yaml
  test-command: PYTHONDONTWRITEBYTECODE=1 pytest -q
  ```
- **One test command per run.** A monorepo that needs per-package commands needs either `working-directory` per job or a wrapper script.

## Development

```bash
bash tests/run.sh      # verdict logic, end to end, 30 checks
bash tests/formats.sh  # failure-count parsers, 9 checks
```

`tests/run.sh` creates throwaway repositories in a temp directory. `.github/workflows/smoke.yml` builds four fixtures and runs the action through `action.yml` on every pull request, asserting the verdict for each. `tests/formats.sh` feeds sample logs straight to `scripts/counts.sh`, so the summary formats can be covered without a fake repository each. Shell code is written for bash 3.2 and CI runs it on macOS as well as Linux.

## Status and maintenance

Maintained by one person, with no SLA. Pin `v0.2`, which moves within the 0.2 line; exact tags are published too (`v0.2.3` and earlier). There is no moving `v1`: a major tag promises interface stability that a tool this young has not earned. If it stops being maintained it will be archived with a notice rather than left to rot, because an action referenced from someone else's workflow is a supply-chain dependency.

## Licence

MIT.
