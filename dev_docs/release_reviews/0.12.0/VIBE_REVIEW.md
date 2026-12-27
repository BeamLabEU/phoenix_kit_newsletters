# Release review: 0.12.0

- **Reviewed:** 2026-12-27, everything from `0.11.0` to `f7edbf8` plus the fix below, on phoenix_kit 3.14.0
- **Verdict:** ready to release with the fix below.

Prior reviews (CLAUDE_REVIEW.md, GEMINI_REVIEW.md) covered the core 3.14
mailer contract, the CSP delegation, the removed compatibility shims, packaging
and i18n. This review independently re-checked those areas and looked at the
edit-page title feature end to end, including navigation paths the earlier
reviews did not exercise.

## Findings

### BUG - MEDIUM: browser Back after "Send now" left the edit titles on the new page (fixed)

`BroadcastEditor.send_now/1` saves the draft, calls `assign_edit_titles/2`
(setting `page_title`, `page_heading`, `page_heading_path`), then `push_patch`es
from `/new` to `/edit`. `push_patch` adds a history entry, so browser Back
re-runs `handle_params/3` with no `id` on the same LiveView process. The
catch-all clause for the `:new` action never reset the title assigns, so the
"New broadcast" page would render the previous draft's "Edit <subject>" title
and heading.

The catch-all now calls `assign_new_titles/1`, which restores the mount defaults
(`page_title` "New broadcast", `page_heading`/`page_heading_path` nil,
`page_crumbs` `[]`). `LayoutEditor`'s catch-all got the same treatment
(`page_title` "New layout", `page_heading`/`page_subtitle` nil); it is not
reachable today — the layout editor navigates away after a save rather than
patching — but the same stale-assign pattern would bite the moment a patch is
introduced. Both fixes are covered by new tests.

## Checked (no issues found)

- **DeliveryWorker error taxonomy:** `{:not_sent, _}` retries and ends uncounted
  and resendable (`handle_failure/4` skips the counter); `:swoosh_api_client_disabled`
  and `{:delivery_exception, _}` cancel immediately via `permanent_failure?/1`;
  `{:delivery_exception, _}` records `Delivery.unknown_outcome_error/0`, which
  `resendable_query/1` now excludes alongside `@no_result_error`. The
  `error_text/1` indirection preserves the old `masked(reason)` behaviour for
  every other permanent-failure reason.
- **`Web.CSP` delegation:** `stamp_styles/1`, `nonce/1`, `live_session/1` and
  `on_mount/4` all delegate directly to `PhoenixKitWeb.CSP` with no feature
  detection. Both template callers pass a single argument; `@preview_html` is
  always a binary (never nil), so the `is_binary(html)` guard is safe. Core's
  `stamp_styles` intentionally re-stamps already-nonced `<style>` tags (HTML
  keeps the first attribute), which differs from the old wrapper's skip — this
  is the documented fix for the CHANGELOG entry.
- **`encrypted_columns/0`:** correctly declared with `@impl PhoenixKit.Module`,
  returning `[]`; the callback is in core's `@optional_callbacks`.
- **Edit-page titles:** `assign_edit_titles/2` in both editors sets the expected
  assigns; `app_layout` handles a nil `page_heading_path` (plain text, not a
  link) for the layout editor, which has no detail page. Gettext `en`/`et`/`ru`
  translations for "Edit %{name}" and "Untitled" are present and non-identity.
- **Packaging:** `mix.exs` version `0.12.0`, core floor `>= 3.14.0 and < 4.0.0`,
  README version snippet and core floor updated.

## Tests

1,170 tests, 0 failures (2 new). `mix precommit` (compile `--warnings-as-errors`,
`deps.unlock --check-unused`, `hex.audit`, `format --check-formatted`,
`credo --strict`, `dialyzer`), `mix gettext.extract --check-up-to-date` all pass.
The pages were not opened in a real browser.
