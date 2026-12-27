# Review of PR #47: a send that may have gone out is not retried

- **Author:** mdon
- **Reviewed:** 2026-12-27, head `e3612574d`
- **Verdict:** merge. No bug found.

Core answers `{:delivery_exception, _}` when it handed a mail over and lost the answer.
The worker retried that, up to three copies, and then counted a bounce. It now cancels
the job, marks the delivery failed with a fixed text and leaves every counter alone; the
broadcast still finishes.

## Checked

- `Delivery.resendable_query/1` leaves these rows out by that text, and the text is
  written unmasked, so the comparison holds.
- Both send paths pass `skip_queue: true`, so phoenix_kit_emails #65, which lets core
  queue sends made on a chosen connection, does not change what this worker is told.

## Findings

### NITPICK: the translation template's line numbers were out of date (fixed)

`mix gettext.extract --check-up-to-date` failed; no string was missing.

## Left as it is

An adapter that raises on its own configuration answers the same shape, so such a
broadcast's failures cannot be resent with the button although nothing went out. Core
cannot tell the two apart, and a second copy cannot be taken back.

## Tests

1,163 tests, 0 failures, on phoenix_kit 3.13.0 and on its `main`. Compile with warnings
as errors, format, credo, gettext and dialyzer pass.
