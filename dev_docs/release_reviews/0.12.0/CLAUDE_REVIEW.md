# Release review: 0.12.0

- **Reviewed:** 2026-12-27, everything from `0.11.0` to `8b155bd`, on phoenix_kit 3.14.0
- **Verdict:** ready to release with the fixes below, all in `00413f5`.

PRs 45, 46 and 47 have reviews of their own; this one looks at them together and
at the direct commits, above all the move of the core floor to 3.14.

## Findings

### BUG - MEDIUM: a crash before the hand-over counted as a bounce (fixed)

Core 3.14 answers `{:error, {:not_sent, _}}` where its mailer used to raise. The
worker took it for an ordinary refusal: retried, which is right, then counted in
`bounced_count`, which is not, since no provider saw the mail. The raise it replaced
was recorded without a counter. One test failed on the new lock and showed it.
`handle_failure/4` now leaves the counter alone for that answer; the row stays
resendable.

### BUG - MEDIUM: Swoosh's API client switched off was retried and counted (fixed)

`:swoosh_api_client_disabled` is a host configuration fault. It now cancels the job
like the other unusable-connection reasons.

### IMPROVEMENT - MEDIUM: compatibility code the new floor made dead (fixed)

- The editors' `edit_layout` shim: both call `app_layout` directly again, as the
  review of PR #46 asked for once the floor had `page_heading`.
- `Web.CSP`'s feature detection and the test branches for cores without it. The
  module stays as the one door to core's.
- `UserGroupSource.confirmed?/2` stays, for another reason than its comment gave: it
  reads the setting once per batch, and `preflight/1` counts with it.

### NITPICK (fixed)

- `core_pin_conformance_test.exs` was not formatted, which fails `mix precommit`.
- `AGENTS.md` had grown past its own 32 KiB limit; condensed, rules kept.
- Translation line references refreshed; no string changed.

## Tests

1,166 tests, 0 failures. `mix precommit` and the gettext check pass. The pages were
not opened in a real browser.
