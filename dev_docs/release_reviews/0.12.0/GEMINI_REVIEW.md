# Release review: 0.12.0

- **Reviewed:** 2026-12-27, everything from `0.11.0` to `087c9c1`, on phoenix_kit 3.14.0
- **Verdict:** ready to release with the improvements below, all in `da6e70f`.

## Checked

- **Core 3.14 mailer contract (`DeliveryWorker`):** every error shape returned by
  `PhoenixKit.Mailer.deliver_email/2`, `deliver_via_integration/3`,
  `SmtpTransport.config/1`, `SmtpEndpointPolicy.enforce/3`, and
  `Integrations.get_credentials/2` is accounted for. `{:not_sent, _}` retries and
  ends uncounted and resendable; `:swoosh_api_client_disabled` cancels immediately,
  uncounted and resendable; `{:delivery_exception, _}` cancels with
  `Delivery.unknown_outcome_error/0`, uncounted and excluded from resend.
- **Core 3.14 CSP & MDEx:** `Web.CSP` delegates cleanly to `PhoenixKitWeb.CSP`
  (including `stamp_styles/1`, `live_session/1`, `on_mount/4`); `Content` uses
  `MDEx.to_html/2` + `HtmlSanitizer.sanitize/1` cleanly on MDEx 0.16 + `mdex_native`
  0.5; no direct `Jason` calls remain.
- **Removed compatibility shims:** `BroadcastEditor` and `LayoutEditor` call
  `LayoutWrapper.app_layout` directly without spreads; `UserGroupSource.confirmed?/2`
  matches `Auth.unsolicited_mail_allowed?/1` while reading the setting once per batch.
- **Packaging & i18n:** `mix hex.build` includes the expected files (`lib`, `priv`,
  `.formatter.exs`, `mix.exs`, `README.md`, `CHANGELOG.md`, `LICENSE`), `source_ref`
  matches `@version` (`0.12.0`), `mix docs --warnings-as-errors` builds cleanly, and
  `mix gettext.extract --check-up-to-date` passes with `en`/`et`/`ru` translations for
  `"Edit %{name}"` and `"Untitled"`.
- **`AGENTS.md` review-files wording:** the condensed list keeps every rule from the
  previous table-based section (PRs-only in `pull_requests/{year}/`, version-keyed
  `release_reviews/{version}/` without `v`, dated `reviews/{YYYY-MM-DD}-{topic}/`,
  per-agent files, `FOLLOW_UP.md`, commit naming, severities). Note that `AGENTS.md`
  sits at 32,766 bytes (2 bytes under its 32 KiB limit), so any future addition will
  need trimming.

## Findings

### IMPROVEMENT - MEDIUM: declare `encrypted_columns/0` for core 3.14's key rotation (fixed)

Core 3.14's `mix phoenix_kit.integrations.rotate_key` checks
`function_exported?(mod, :encrypted_columns, 0)` on every non-core module and warns
and pauses for interactive confirmation (`"Rotate anyway?"`) when a module omits it.
Newsletters stores no `enc:v1:` columns in its own tables (send credentials live in
core's integrations table; unsubscribe/preference tokens are stateless signed tokens).
`PhoenixKit.Newsletters.encrypted_columns/0` now returns `[]`, covered by a unit test
and noted in `CHANGELOG.md`.

### IMPROVEMENT - MEDIUM: missing end-to-end tests for 0.12.0 behaviour (fixed)

- `DeliveryWorkerTest` checked `permanent_failure?(:swoosh_api_client_disabled)` only
  as a predicate; added a `perform/1` test proving immediate `{:cancel, _}`, `"failed"`
  status, `bounced_count: 0`, broadcast finalization, and resendability.
- `DeadRenderTest` checked edit pages only for the record's name anywhere in HTML
  (which the form `<input>` already contains). Strengthened both edit-page tests to
  verify core 3.14's `LayoutWrapper.app_layout` `#pk-header-title` rendering,
  accessible `"Edit <name>"` labels (`aria-label` / `sr-only`), and the broadcast
  details link.

### NITPICK: stale `README.md` snippet and resend description (fixed)

- Updated the installation snippet from `~> 0.7` to `~> 0.12`.
- Updated the "Broadcast Sending Pipeline" resend paragraph so it mentions both
  jobs that ended without a result and sends whose provider stopped answering after
  hand-over.

## Tests

1,168 tests, 0 failures. `mix precommit` (compile `--warnings-as-errors`,
`deps.unlock --check-unused`, `hex.audit`, `format --check-formatted`,
`credo --strict`, `dialyzer`), `mix gettext.extract --check-up-to-date`,
`mix docs --warnings-as-errors`, and `mix hex.build` all pass. The pages were not
opened in a real browser.
