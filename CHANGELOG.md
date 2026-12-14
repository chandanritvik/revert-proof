# Changelog

## 0.2.0 — 2026-12-14

- `retries` (default 1): a failing run is retried before it is treated as evidence. A failure that passes on retry is reported as the new `FLAKY` verdict, not as proof.
- A PR that adds the module its tests import no longer reads as `COVERED`: when the reverted run collects nothing and shows an import or module error, the result is `UNVERIFIED`.
- `merge_group` base commits are accepted, so the check can run in a merge queue.
- Shallow clones and a missing merge base now warn instead of silently comparing against a different commit.
- The `smoke` workflow now asserts the wrapper's verdict on four fixtures (`COVERED`, `BROKEN`, `UNCOVERED`, `NO_TESTS`) rather than one.

## 0.1.0 — 2026-12-14

First numbered version.

- Six verdicts: `COVERED`, `UNCOVERED`, `NO_TESTS`, `BROKEN`, `UNVERIFIED`, `SKIP`.
- Distinguishes a build failure from a test failure, so a broken revert cannot be reported as proof.
- Evidence is labelled: `named` when the failure identifies a changed test file, `summary` when only a failure count is available, `none` otherwise.
- Failure-count parsing for TAP, Jest, Vitest, pytest, unittest, Mocha, Go test and RSpec, with parser-level tests.
- Report-only by default; no PR comments, no pushes, no history rewriting.
- Restores tracked files with `git show`, never via stash, and refuses to run over uncommitted changes to tracked files.
