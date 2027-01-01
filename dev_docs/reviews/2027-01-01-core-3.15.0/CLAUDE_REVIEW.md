# The module on core 3.15.0

- Scope: PRs 48 and 49, the 3.15.0 changes to the core APIs this module calls, and
  this module's code that those changes show to be wrong or out of date
- Reviewer: Claude
- Date: 2027-01-01

PR reviews: `dev_docs/pull_requests/2026/48-ukrainian-translation/` and
`dev_docs/pull_requests/2026/49-module-chain-version-reader/`. No other PR is open,
and there are no open issues.

## Findings

All are fixed in the commit that adds this file.

### 1. BUG - HIGH: on an older Oban schema, one running send stopped every scheduled broadcast

`DeliveryWorker.jobs_remaining?/1` named the `suspended` job state. Oban's tables have
it from schema version 14 on. Core installs Oban's tables once, so a host can run a
newer Oban on older tables (core's `PhoenixKit.ObanSchema`; core 3.15.0 took the state
out of its own unique workers for this reason). There Postgres answers
`invalid input value for enum oban_job_state: "suspended"`.

The query runs in `repair_stuck_sending_broadcasts/0`, the first step of
`process_scheduled_broadcasts/0`, for every `sending` broadcast with a pending delivery.
It raised, so the tick ended before it reached any scheduled broadcast. A throttled
send can stay in `sending` for days.

The query now asks for jobs that are not `completed`, `discarded` or `cancelled`. A
suspended job still counts as waiting, without being named. The test swaps in a job
table with the old states and runs the tick; it fails on the old code.

The worker's `unique` rule named the state too, through `states: :incomplete`. This
module inserts with `Oban.insert_all/1`, which skips `unique`, so nothing failed here,
but an `Oban.insert/1` of this worker would have. Its states are now written out, as
in core.

### 2. IMPROVEMENT - HIGH: a credential in a provider's error was stored and shown

Core 3.15.0 hides credentials in the delivery errors it logs. This module wrote the
same error with only the addresses masked, to the log, to `delivery.error` (shown on
the broadcast page) and to Oban's job errors. `masked/1` in the worker now goes through
`PhoenixKit.Mailer.describe_delivery_error/1`, then this module's own address mask.

Two effects to know about: text in a stored error is cut at 300 characters, and an
exception that is not a known HTTP or SMTP client error is stored as its name only.
Core's own log line for the same failure keeps up to 500 characters. Errors stored
before this change are not rewritten.

Not changed: a crash inside this worker stores the exception's message with addresses
masked, as before. Core's mailer catches its own failures, so that text comes from
this module's code or the database.

### 3. IMPROVEMENT - MEDIUM: AM/PM was always English

`Web.Timezone.format_datetime/2` joined a date and a time by hand, and core's
`format_time/2` keeps AM/PM in English on purpose. It now calls 3.15.0's
`PhoenixKit.Utils.Date.for_viewer/3`, which translates it. Zone, formats and the `-` for
no date stay the same.

### 4. BUG - MEDIUM: `mix precommit` failed on `main`

`056ecdb` moved `bcrypt_elixir` to 4.0, which no longer uses `comeonin`, and left
`comeonin` in `mix.lock`. `mix deps.unlock --check-unused` refuses that. Entry removed.

## What was checked and needed nothing

- The errors `deliver_email/1` and `deliver_via_integration/3` return. 3.15.0 adds
  `{:delivery_exception, :throw}`, which `permanent_failure?/1` already matches.
- 3.15.0 has no core migration, and `migrations_build_alone_test.exs` passes.

## Validation

- Full suite: 1192 tests, 0 failures, run as four partitions.
- The new tests for findings 1 to 3 were run against the old code and failed there,
  except the one that a suspended job still counts as waiting, which guards the change.
- `mix precommit` and `mix gettext.extract --check-up-to-date` pass.
- Not checked in a browser.
