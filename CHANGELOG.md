# Changelog

## 0.1.0 — unreleased

First numbered version.

- Six verdicts: `COVERED`, `UNCOVERED`, `NO_TESTS`, `BROKEN`, `UNVERIFIED`, `SKIP`.
- Distinguishes a build failure from a test failure, so a broken revert cannot be reported as proof.
- Evidence is labelled: `named` when the failure identifies a changed test file, `summary` when only a failure count is available, `none` otherwise.
- Failure-count parsing for TAP, Jest, Vitest, pytest, unittest, Mocha, Go test and RSpec, with parser-level tests.
- Report-only by default; no PR comments, no pushes, no history rewriting.
- Restores tracked files with `git show`, never via stash, and refuses to run over uncommitted changes to tracked files.
