# Changelog

## 0.13.0 - 2027-01-01

No migration of its own. Requires PhoenixKit core 3.15.0 or later (`>= 3.15.0 and < 4.0.0`); hosts on an older core stay on 0.12. Read core's 3.15 changelog before updating: its vendored JavaScript has to be reloaded.

### Added

- **Ukrainian (`uk`).** The admin pages, the unsubscribe pages and the preference center are translated.

### Changed

- **An installed version that cannot be read is an error, no longer "not installed".** `mix phoenix_kit.update` took a failed read of this module's version, or a database role without rights on its tables, for a missing install, and wrote a migration for it. The version is now read through core 3.15's `PhoenixKit.Migrations.ModuleChain`: a failed read raises, and a role without rights gets the real version.
- **Delivery errors are shorter.** The text stored with a failed delivery is cut at 300 characters, and some exceptions are stored by name only. Core's log line for the same failure keeps more.
- The core floor is 3.15.0, the ecosystem-wide minimum.

### Fixed

- **On a host whose Oban tables are older than schema version 14, one broadcast still sending stopped every scheduled broadcast.** The check for stuck broadcasts named a job state those tables do not have, so the periodic run failed before it reached anything scheduled.
- **A credential quoted in a provider's error was stored and shown.** It could reach the log, the error on the broadcast's page and Oban's job errors, where only addresses were masked. Credentials are now hidden too. Errors stored by earlier versions are not rewritten.
- **AM and PM were always in English** on a site with a 12-hour clock. They now follow the page's language.

## 0.12.0 - 2026-12-27

No migration of its own. Requires PhoenixKit core 3.14.1 or later (`>= 3.14.1 and < 4.0.0`); hosts on an older core stay on 0.11. Core 3.14 has migrations and upgrade notes: read its changelog and run `mix phoenix_kit.update` before the new code serves traffic.

### Changed

- **The broadcast and layout edit pages are named by what they edit.** The header shows the broadcast's subject, linked to its details page, or the layout's name; the browser tab reads "Edit <name>". Both were just "Edit".
- **`mix phoenix_kit.integrations.rotate_key` no longer warns about this module.** Newsletters stores no encrypted columns of its own, and now declares that through core 3.14's `encrypted_columns/0`, so key rotation runs without pausing for confirmation on its account.
- The core floor is 3.14.1, the ecosystem-wide minimum (`mix deps.get` fails on 3.14.0 in a host that has `credo` as a dev/test dependency); compatibility code for older cores is gone.

### Fixed

- **A send whose outcome is unknown was retried, so one person could get the same email up to three times.** When the mail server took the message and then stopped answering, core cannot tell whether it went out. Such a delivery now ends as failed with a text that says so. It is not retried, not counted as a bounce, and left out of "Resend failed", because a second copy cannot be taken back.
- **A crash before the mail reached the provider would have counted as a bounce** under core 3.14, which reports it as an error instead of raising. It is retried, and if it never succeeds the delivery fails without touching the bounce count and can be resent.
- **On a host with Swoosh's API client switched off, every email through an API provider was tried three times and counted as a bounce.** It now fails at once, uncounted, and can be resent once the configuration is fixed.
- **Large messages could lose their styles in the editors' previews under a nonce Content-Security-Policy**, as did a `<style>` with a nonce of its own. The preview now uses core's own reading of the markup.

## 0.11.0 - 2026-11-29

No migration. Nothing changes for a host without a nonce Content-Security-Policy.

### Added

- **The pages work under a Content-Security-Policy that allows inline code by nonce only.** This needs PhoenixKit core 3.10.0 or later and its `csp_nonce_assign_key` setting; nothing is configured in this module. The preference center keeps the page's nonce after its socket connects, as the admin pages do through core. On an older core the pages render as before, without nonces.

### Fixed

- **The e-mail previews in the broadcast and layout editors lost their `<style>` blocks under a nonce policy.** A preview frame inherits the page's policy, which refused the styles of the previewed message. They now carry the page's nonce, in the preview only: mail that is sent or stored never does. A message containing `<script`, `<svg`, `<math`, `<iframe`, `<frame`, `<object`, `<embed`, `<select` or `<template` still previews without its `<style>` blocks under such a policy, and a style sheet or font from an origin the policy does not allow stays blocked there. The sent mail is not affected.

## 0.10.0 - 2026-11-15

No migration. The admin lists now show 25 rows by default instead of 50, and the verification page writes its roles differently in the URL.

### Changed

- **The broadcasts, deliveries and verification lists remember how many rows to show.** Their footer is core's: how many rows are shown, the pages, and a picker for 10, 25, 50, 100 or Auto (as many as fit the screen). A choice is kept for the person and applies to every admin list that offers it, core's own included. The default is 25 rows, as on core's lists; it was 50.
- **A list's filters, page and size are in its address**, so a filtered page can be bookmarked, shared and reloaded, and Back returns to the previous view. This covers the broadcasts, deliveries, verification and layouts lists. A page past the end moves to the last real page, and a value the list does not offer falls back to its default.
- **The verification page writes its roles as one comma-separated value** (`roles=a,b`) instead of repeated `roles[]` keys, which did not survive a change of page size. An address in the old form moves once to the new one, keeping the audience, the filter, the page and the size.

### Fixed

- **A role unsubscribe left other accounts at the same inbox subscribed.** It opted out only the account the link was for, so a managed organization delivering to the same address kept receiving role broadcasts there. It now opts out every account delivering to that address, as "unsubscribe from all" already did.
- **A crashed delivery job could store the email itself in Oban's job errors and logs.** The address in the error message was already masked, but the stack trace kept function arguments, which can hold the whole message: recipient, body and unsubscribe token. Arguments are now reduced to their count.

## 0.9.0 - 2026-11-15

No migration. Requires PhoenixKit core 3.5.0 or later (`>= 3.5.0 and < 4.0.0`); hosts on core 2.x stay on 0.8.

### Changed

- **A role broadcast no longer mails accounts that never confirmed their address.** Such an address may be a typo or made up, and every newsletter to it is a bounce or a complaint against the sender. This is core 3.6's rule for mail nobody asked for (`Auth.unsolicited_mail_allowed?/1`), applied on core 3.5 too: a confirmed account, a managed organization (its managers set its address), or anyone on a site with `require_email_confirmation` off. The check runs again just before each email, so a queued send records such an account as `blocked`. The editor's role summary counts the accounts left out. CRM-list audiences are unchanged.
- **Roles are shown by their translated label** (core 3.5's `Roles.display_name/2`) in the editor's and the verification page's role pickers, and on a broadcast's details page. A role deleted since shows the name it was saved with.
- **The verification page uses core's pager**, with "Showing 1 to 50 of N addresses", like the broadcast and delivery lists.
- The core floor is 3.5.0, the ecosystem-wide minimum; compatibility code for older cores is gone. `phoenix_kit_templates` 0.2.5.

### Fixed

- **"Unsubscribe from all newsletters" missed accounts sharing the address.** It opted out only the account linked to the contact, or the one whose login matched, so role mail kept reaching a managed organization delivering to the same inbox. It now reaches every account delivering there, and opting back in clears them all.
- **A delivery's status could be walked back by concurrent provider events.** Each event judged the change on its own copy of the row; the change is now decided on the locked row, so a late "delivered" cannot undo an "opened" or a bounce.
- **Deleting a broadcast trusted the page's copy of it**, so a stale tab could delete a broadcast that had since been scheduled or sent. Only a row that is still a draft is deleted.
- **A crashed delivery job could store the recipient's address in Oban's job errors and logs.** The error is masked before it leaves the worker, as `delivery.error` already was.

## 0.8.0 - 2026-11-08

No migration. Admin pages draw core's components, so they look a little different, and times follow the site's date and time formats.

### Fixed

- **A send profile's signature broke the plain-text unsubscribe link.** It was appended to the finished email: in the text part it ran on from the unsubscribe address (`…?token=XYZBest, Acme`), and in HTML it landed after `</html>`, outside the layout. It is now part of the body, inside the layout's `{{{content}}}` and above the unsubscribe line, on lines of its own in the text part, and its placeholders are filled in. The editor preview shows it.
- **Send now on a new broadcast could mail the audience twice.** A large audience can take longer to enqueue than the browser waits for an answer, after which it reloaded to an empty form while the send went on, and a second click sent a second broadcast. The page now saves the draft, moves to its edit address and only then sends; a reload reopens the same draft, which refuses a second send. Retry and Resend on the details page answer first and send afterwards too.
- **A reconnect lost unsaved work:** a broadcast's attachments, and the layout editor's edits on every tab but the open one. Both now travel with the form.
- **The preference page wrote consent from the tab's copy of the contact**, which could overwrite an opt-out an email link had recorded since. Every write reads the contact again, and a list already switched the way the visitor clicked is no longer an error.
- **A crafted Retry on the details page started a draft or scheduled broadcast at once.** Retry sends only a broadcast that is still `failed`, with permissions checked on that row.
- **No notifications bell on any Newsletters page,** because the admin layout was never given the socket; it now gets the socket and the current locale.
- The details page's message panel closed on every refresh.
- Send now kept a draft's old schedule time, which then showed on a broadcast that went out at once. A new broadcast now records its author.
- "(1 addresses)" on the verification page, and Russian and Estonian wording: a broadcast's status "Sent" has a context of its own, so delivery counters read correctly in Russian, and Estonian addresses the reader one way throughout.
- Crafted filter and form values no longer crash the broadcast list, the layouts list or the layout editor.

### Changed

- **Times follow the site's date and time formats** (Settings' `date_format`, or the viewer's country format, and `time_format`). The defaults show what was shown before.
- **Admin pages use core's components:** confirm dialog, accordion, card-capable tables and row links on the broadcast pages; table, ⋮ row menu and status badge on the layouts list; core's input, select, checkbox, textarea and form footer in both editors. Broadcast rows are real links, the editor's audience choice is reachable by keyboard, and the preference page's toggles are labelled by their list's name.

## 0.7.1 - 2026-11-06

### Added

- **Every email gives its reader a visible way to unsubscribe.** When the finished HTML does not hold the reader's `{{unsubscribe_url}}`, a small Unsubscribe line goes at the end of the body, in the reader's language, and the address goes at the end of the text part. This covers a broadcast with no layout, a whole-document body and a layout without the link, so existing layouts without one start showing it. A link from the author, the layout or a host's `_footer-newsletters` file counts, so nothing is doubled. A link inside an HTML comment does not count, nor does a `{{preferences_url}}` link, as that token expires. The broadcast and layout editor previews show the line.

## 0.7.0 - 2026-11-06

Run `mix phoenix_kit.update` after upgrading, in a quiet window: chain V3 renames constraints under a 5 s `lock_timeout`. A host using address verification must now configure its engine (see below).

### Changed

- **The address verification engine is configured by the host:** `config :phoenix_kit_newsletters, :email_verification_engine, MyApp.AddressVerification`. There is no default any more, so without this the page says verification is not available. The contract is `PhoenixKit.Newsletters.VerificationEngine`, described in the README. (#42)
- **Unsubscribe links no longer expire, and preference links last 30 days instead of 7.** The age is checked when a link is opened, so this also reaches mail already sent. Before, a mail client's one-click unsubscribe after 7 days reported success while the mail kept coming.
- **An opt-out reaches the person, not one row:** every CRM contact at the address and the account holding it. Resubscribing reverses all of that.
- **Only a confirmed address links an account to a CRM contact** on the preference page. An unconfirmed account sees a message instead of its subscriptions.
- **A send to nobody, or with a blank body, is refused.** A scheduled broadcast in that state ends `failed`, where it used to end `sent`.
- **A schedule time in the past is refused.** It used to send at once.
- **`{{name}}` is a person's name:** a contact's name or a user's full name, no longer an address or login.
- **Recipients are checked again right before sending,** so an opt-out, removal or deactivation stops mail still queued in a long throttled send, recorded as `blocked`. Trashed CRM contacts leave audiences.
- Failed deliveries retry after 5 and then 30 minutes.
- The details page's Sent, Delivered and Opened are cumulative, matching the list, with a Pending tile added.
- Unsubscribe results render on the page, in the recipient's language, with no redirect to `/`.
- A CRM list the picker does not offer can no longer be chosen, except the one a draft already has.
- `phoenix_kit_templates` is now `~> 0.2.4`. Test-only: `phoenix_kit_crm` is `~> 0.19` and `phoenix_kit_emails` is gone. Core's range is unchanged.

### Added

- **Resend failed deliveries** on a sent broadcast, for a connection that failed every recipient. Only deliveries with no sign a provider took them are resent, and the page says how many cannot be.
- **Back to draft** for a scheduled broadcast, and scheduled broadcasts can be cancelled. The details page shows the message, and the cancel dialog says that cancelling is final.
- **Chain V3** renames the primary keys, foreign keys and indexes a pre-rename host kept under old names, so `mix phoenix_kit.repair` finds them. An object is renamed only for exactly one full match with a free target name; otherwise a WARNING names what was found. Nothing is created, dropped or rewritten. (#43)
- `oban_queues/0` and `reserved_route_prefixes/0`, so core can see what this module needs.
- Pagination on the broadcast list and deliveries.
- `{{subject}}` and the site variables now work in subjects, bodies without a layout and the text part, and a host's `_footer-newsletters` file can place recipient variables such as `{{unsubscribe_url}}`.
- A preferences route under `/:locale/`, as core's sidebar localizes the dashboard tab.

### Fixed

- **Sends and unsubscribe pages crashed on hosts without an `:endpoint` key.** Tokens fell back to an endpoint no host starts. They now use the host's endpoint.
- **A mouse-pasted body never reached the server,** so Send now could mail an empty message, or the old body on an edit. The editor now reads the body from the form.
- **Emailed unsubscribe and preference links gave a 404 on multilingual sites.**
- **A reconnect could save one language's layout text over another's.**
- **Links such as New layout and each row's Edit had a doubled URL prefix.**
- **The send start runs in one transaction,** so the sweep cannot finish a broadcast before its deliveries exist, and concurrent sends of one draft cannot all succeed.
- **A job never fails after the provider accepted the mail,** which would have sent it twice. Core's suppressed answers are recorded as `blocked`, not `sent`.
- Queued mail stays on its send profile, and pending deliveries whose jobs are gone no longer hold a broadcast in `sending`.
- Edits and cancels are decided on the row, not on the page's copy of it, and the editor redirects unless the row is a draft.
- Broadcast attachments are protected from core's orphan check.
- Late provider events no longer walk a delivery's status backwards.
- Placeholders in Markdown links survive rendering, the text part keeps link addresses, and task lists keep their state as text.
- A send rate above one per second is honoured.
- Two accounts sharing an address get one copy.
- The editor no longer queries the audience on every keystroke, and Save draft keeps a typed time.
- Public 500s on malformed `token` and `status` parameters are gone, and page order is stable across equal timestamps.
- Addresses are masked in logs, delivery errors and job errors.
- Starting a verification batch no longer blocks the page, double subscriptions are gone, and a batch answering after the audience changed is no longer shown for the new one.
- V1 no longer fails where the email-templates table does not exist, as with a host file pinned to V1 on core 3.x. (#44)
- Form errors and send refusals read as sentences, permission labels and statuses are translated, and counts use plural forms.

## 0.6.0 - 2026-10-27

### Changed

- **Core pin widened to `>= 2.65.0 and < 4.0.0`:** works with core 3.x (core 3.0 stops creating the module tables; this module's own chain builds its tables). The floor is the first core with the `file_references/0` and `expected_schema/0` callbacks, which now carry `@impl PhoenixKit.Module`.

### Added

- **The module supplies the manifest of its 3 tables** (`expected_schema/0`, `PhoenixKit.Newsletters.ExpectedSchema`), so `mix phoenix_kit.repair` and `mix phoenix_kit.doctor` check and repair them again, now from the module's own chain instead of core's manifest. Generated from `PhoenixKitNewsletters.Migrations` by core's `dev_docs/squash/generate_module_manifest.exs`, never edited by hand. Core uses it from the first release after 2.64.1; before that nothing reads it. Repair is additive (it creates what is missing and reports the rest) and checks the tables only while the database is at the chain's current version. No migration.

## 0.5.0 - 2026-10-24

### Added

- **Address verification page** (Newsletters → Address verification,
  `/admin/newsletters/verification`). Pick a broadcast audience, a CRM list
  or a set of roles, resolved with the same functions the sender uses, and
  see each address with its stored verdict, including the SMTP stage. Filter
  by status, page through the addresses, and start a verification batch with
  live progress. The start is guarded against a batch already running. The
  picker offers every active CRM list, not only subscribable ones, since
  verification sends nothing. Verdicts come from the Emails module's
  verification engine (`PhoenixKit.Modules.Emails.Verification`) through a
  soft bridge, so there is no runtime dependency on `phoenix_kit_emails`.
  Without the module, or with verification switched off, the page says what
  is missing, and a missing `email_verification` Oban queue gets its own
  warning. Addresses are masked in log lines. (#40)
- `CrmSource.list_active_lists/0` and `Paths.verification_index/1`.

### Changed

- `phoenix_kit_emails ~> 0.5` is a new **test-only** dependency for the
  verification tests. The engine needs an Emails release newer than 0.5.5.
- Locked dependencies refreshed (`phoenix_kit` 2.64.1). The runtime
  requirements are unchanged (`phoenix_kit ~> 2.52`, `phoenix_kit_templates
  ~> 0.2.2`).

## 0.4.2 - 2026-10-06

### Fixed

- **Layout editor language tabs matched the site's languages, not the layout's
  stored translations.** A site that spells languages with a dialect (`en-US`)
  over a layout storing base keys (`en`) got duplicate tabs, opened on an
  empty one and saved a dialect key beside the base key. `Layout.language_tabs/2`
  now gives one tab per site language that reads and writes, per field, the key
  the layout already stores that language under; stored keys no site language
  claims get their own tab, and a subject stored where a send never reads it is
  flagged rather than hidden. The subject is saved under the tab's HTML key,
  where a send reads it. (#39)
- The tab's "has HTML" badge no longer shows for whitespace-only HTML.

### Added

- The name field suggests a slug made from the display name, and the invalid
  name error states the rule. (#39)

## 0.4.1 - 2026-10-04

### Fixed

- **Layout editor crashed on first load.** `/layouts/new` and
  `/layouts/:id/edit` raised a `CaseClauseError` in the browser because the
  editor assigned the edited record as `:layout`, which a dead render reads as
  the page layout. It is now `:edited_layout`. (#38)

### Added

- A dead-render test that GETs every LiveView (admin pages and the public
  preference center) through a test endpoint and router, the path the
  callback-level tests never reach. (#38)

## 0.4.0 - 2026-10-04

### Added

- **Module-owned broadcast layouts.** Migration V2 creates
  `phoenix_kit_newsletters_layouts` and copies the operator-authored rows of
  core's `phoenix_kit_email_templates` into it under their own uuids (plus any
  system email a broadcast or the default setting still points at, archived).
  `broadcasts.template_uuid` becomes a foreign key to the new table. The
  import runs once per install and gives a colliding name a unique suffix
  instead of aborting. New Layouts admin pages (list, archive/restore,
  default layout, per-language editor with preview). (#37)
- **Per-recipient language.** Each email is rendered in the reader's language
  (user locale, CRM contact or list locale, else the site's): the layout's
  translation, its subject pattern and core's header/footer. A layout places
  the broadcast with `{{{content}}}` and can use `{{{header}}}`,
  `{{{footer}}}`, `{{logo_url}}`, `{{accent_color}}`, `{{site_name}}`,
  `{{site_url}}` and `{{subject}}`. A broadcast without a layout is wrapped in
  core's standard layout. The broadcast editor previews in any site language. (#37)

### Changed

- Requires `phoenix_kit ~> 2.52` (was `~> 2.0`) and declares
  `phoenix_kit_templates ~> 0.2.2`. Core 2.52 no longer audits
  `fk_newsletters_broadcasts_template`, which V2 re-targets, so `mix
  phoenix_kit.doctor` and `repair` stay clean.
- A subject always loses line breaks, and a layout's subject pattern applies
  only when its HTML translation places the body.

### Fixed

- Layout changes reject malformed translation values instead of silently
  dropping them; the layout editor clears an error once its field is fixed.
- The warning for a layout without `{{{content}}}` keeps one cache entry per
  layout instead of one per edit.

## 0.3.0 - 2026-09-17

### Added

- **Module-owned migration chain.** `PhoenixKitNewsletters.Migrations`, wired
  in through `migration_module/0`, now owns the future shape of
  `phoenix_kit_newsletters_broadcasts` and `phoenix_kit_newsletters_deliveries`.
  The next `mix phoenix_kit.update` on a host generates one migration for it.
  V1 is a pure adoption of the shape core's V135–V158 already built: every
  statement is guarded, it changes no column, constraint or index on an
  existing install, and it only stamps a `pknl_schema:1` comment on the
  broadcasts table. `down/1` never drops either table or any rows. (#35)
- The guards match existing primary keys, foreign keys, indexes and CHECKs by
  shape rather than by name. A host that renamed the tables from
  `phoenix_kit_mailing_*` (renaming a table keeps its old constraint and index
  names) therefore adopts cleanly instead of failing with "multiple primary
  keys" or getting duplicate indexes. Expression indexes can't be mistaken for
  plain ones. (#35)
- `Broadcast.column_widths/0` and `Delivery.column_widths/0`: the varchar
  widths the migration DDL reads, so they are defined in one place. (#35)

### Changed

- README rewritten to match the current model: CRM-list / role audiences,
  preference center, send pipeline and migration chain. The removed
  `List`/`ListMember` model is gone from the docs. (#35)
- `index_guard` now escapes its partial-index predicate in the catalog
  comparison as well as in the `EXECUTE` argument. The SQL it generates today
  is unchanged.
- Dependency updates: `phoenix_kit` 2.28.1, `phoenix` 1.8.14,
  `phoenix_live_view` 1.2.12, `swoosh` 1.28.1, `phoenix_kit_crm` 0.14.0 (test).

## 0.2.2 - 2026-09-06

### Changed

- Timezone labels in the broadcast admin pages come from core's
  `PhoenixKit.Settings.get_timezone_label/1` again, and the private copy of
  core's old picker list that `Web.Timezone` carried to avoid the DB cost of
  `Settings.get_setting_options/0` is gone — core's accessor resolves without
  querying roles, so the copy no longer bought anything. The copy had also
  drifted past core's move to IANA identifiers: it labelled a legacy `"2"` with
  cities that are on UTC+2 only half the year, and had no entry at all for an id
  such as `Europe/Warsaw` — the value an account holds once it has touched
  core's picker — which fell through to a raw fallback. (#33)

- **`Web.Timezone.user_tz_offset/1` is now `viewer_tz/1`.** The value has been a
  timezone, not an offset, since core 2.13.9, and the `tz_offset` assigns and
  params across the three broadcast pages are `tz` to match. A caller outside
  this package (the module is a LiveView-internal helper, so there should be
  none) has to follow the rename. (#33)

- `viewer_tz/1` reads `:user_timezone` off the assigned user itself rather than
  handing a possibly-partial map to core's resolver, which raises on a map
  without the column. The old `rescue` answered `"0"` there — UTC, not the
  site's zone — for exactly the partial maps that test scopes and degraded
  embeds carry; a blank value read the same way. Both now resolve to the site
  setting, core's rule. (#33)

- Dependency updates: `phoenix_kit` 2.15.1, `phoenix` 1.8.13,
  `phoenix_live_view` 1.2.11, `oban` 2.24.1, `ecto` 3.14.2 and the transitive
  set they pull.

### Fixed

- Post-merge review of #33: a comment in the timezone tests still described the
  pre-IANA world the PR removes — core's picker and the "use browser timezone"
  button both store an identifier now, not an unsigned offset. Corrected, and
  the test extended to cover an IANA value.

## 0.2.1 - 2026-08-11

### Changed

- Dependency updates: `phoenix_kit` 2.2.0 and the transitive set it pulls
  (`phoenix` 1.8.10, `hackney` 4.7.3). No source changes in this package.

## 0.2.0 - 2026-08-10

### Changed

- **⚠️ Requires `phoenix_kit ~> 2.0`.** The core pin moved to `~> 2.0`, so this
  release no longer resolves against core 1.7.

  Core 2.0.0 squashes the migration chain into a single `V135` baseline and makes
  V135 the chain's floor: `mix ecto.migrate` now *refuses* on a database below it
  rather than migrating. Check `mix phoenix_kit.status` **before** upgrading. A
  host below V135 must install `phoenix_kit 1.7.236` — the migration bridge, the
  last release carrying the full pre-squash chain — migrate until the reported
  version is at least V135, and only then move to 2.0.

  This package does not call migration internals, so the change is the pin
  itself.

- `phoenix_kit_crm` (test-only) raised to `~> 0.6` in step: its 0.6.0 is the
  first release requiring core 2.0.

## 0.1.13 - 2026-07-31

### Added
- A broadcast that failed terminally — the only cause today is a scheduled send whose CRM list was archived — can be sent again from its details page once the cause is fixed. `Broadcaster.send/1` accepts `"failed"` alongside `"draft"`/`"scheduled"` and re-runs the same recipient-source validation, so a retry against a still-archived list fails the same way and the broadcast stays `"failed"`.

### Fixed
- The retry re-reads the broadcast before sending. It previously sent the copy the page loaded, so a click from a tab left open since the broadcast was retried elsewhere passed a stale `"failed"` status through `Broadcaster.send/1`'s guard — dragging an already-sending (or already-sent) broadcast back into `"sending"`, overwriting `sent_at`, and mailing anyone added to the audience in the meantime. A refusal now also refreshes the page, so the operator ends up looking at the broadcast's real status.
- "Send now" in the broadcast editor renders `Broadcaster.send/1`'s refusals as sentences instead of raw Elixir tuples, matching the details page. Both now share `Web.SendError.message/1`, so the two surfaces can't drift.
- The retry button, its confirmation, and the send-error messages are translated. They shipped as untranslated `gettext` calls missing from every catalogue, so Estonian and Russian operators saw raw English with nothing to flag it; `"Edit send profile"` was likewise blank in the `en` catalogue. The i18n test now fails on any msgid that is in `default.pot` but missing — or untranslated — in a locale.

### Added
- Broadcasts can now carry file attachments. The editor gets a media picker (core Storage), removable chips showing each file's name and size, a non-blocking warning once the attachments total more than 7 MB, and a visible "missing file" chip for a file deleted from Storage after it was attached — so a stale reference can still be removed rather than silently riding along. Up to 10 distinct files per broadcast, attached in the order they were picked; the broadcast details page shows the same list read-only. Requires core `>= 1.7.211` (V158).
- `DeliveryWorker` attaches those files to every delivery, on both the send-profile and legacy paths. A file that can't be read (deleted row, missing `original` variant, object unreachable in every bucket) is logged and skipped rather than failing the send — a broadcast with nine good attachments and one broken one still reaches every recipient with the nine.

### Fixed
- Attachment downloads are now genuinely shared across a broadcast's delivery jobs. The cache backing them was an ETS table created inside `perform/1`, so it was owned by whichever Oban job touched it first and was destroyed the moment that job finished — every recipient re-downloaded every attachment, and a job whose `:ets.lookup` landed just after the owner exited crashed with `ArgumentError`. The table is now owned by a supervised process (`PhoenixKit.Newsletters.AttachmentCache`, started by the package's new application module) for the lifetime of the node.
- Cached attachments are swept on a timer instead of only when something reads them again. Nothing re-reads a finished broadcast's attachments, so their bytes previously stayed resident for the life of the node; memory is now bounded by what was actually sent in the last two minutes.
- The editor's media picker now enforces the same 10-file cap the changeset does (`Broadcast.max_attachments/0`), instead of letting a larger selection through to fail as a validation error at save time.
- `DeliveryWorker` message-id extraction now matches Amazon SES over SMTP receipts. The pattern added in 0.1.11 was anchored on a literal `250 `, which `gen_smtp` strips before returning the receipt (`{ok, <<"250 ", Receipt/binary>>} -> Receipt`), so it never matched a real send and SES message ids were silently dropped. Receipts that do still carry the status code keep working.

## 0.1.11 - 2026-07-25

### Changed
- The broadcast editor's CRM list picker now offers only `subscribable` lists. Operational CRM segments (suppliers, imports, internal groupings) are no longer selectable as broadcast targets. The flag gates new selection only — a broadcast already pointing at such a list still resolves it for display and sending.

### Fixed
- A CRM list that fell out of the picker's options (archived, or `subscribable` turned off after the broadcast picked it) left the browser selecting the placeholder, so the next save silently reset `crm_list_uuid` and the broadcast lost its audience with no warning. The current selection now stays visible as a disabled "(no longer selectable)" option.
- `DeliveryWorker` message-id extraction now recognises Exim (`250 OK id=<id>`) and Amazon SES over SMTP (`250 Ok <MessageID>`) receipts alongside the Postfix-family `queued as` form; an unrecognised receipt still degrades to a `nil` message id rather than raising.
- Variable substitution in delivered emails is now a single pass over the whole body. Previously each `{{key}}` was replaced in its own pass, so a variable *value* containing a literal `{{other_key}}` — a crafted username, say — was itself expanded by a later pass. An unknown `{{tag}}` still renders literally.
- The broadcast editor issued two identical CRM `get_list` queries on every keystroke in the editor form (the archived-list warning and the stranded-selection fallback each resolved the same uuid independently); both now share one fetch.
- `CRMSource.list_lists/0` and `list_subscribable_lists/0` had become byte-identical duplicate queries with different callers; `list_lists/0` now delegates, so the filter can't drift between the broadcast picker and the preference center.

## 0.1.10 - 2026-07-24

### Fixed
- "Send now" and "Schedule" in the broadcast editor were `phx-click` buttons carrying no form data, so the params-authoritative role checkbox resolution wiped `role_uuids` to `[]` on every click — failing every `user_group` send with "select at least one role". Both are now `type="submit"` buttons routed through a single `phx-submit`, so the full form (role checkboxes included) always reaches the handler.
- `DeliveryWorker` crashed with `BadMapError` extracting the provider message id when the resolved send profile routed through `Swoosh.Adapters.SMTP`, which returns the server's raw receipt as a string rather than a map — after the SMTP server had already accepted the message. Oban then retried the whole job, resending the same email up to `max_attempts` times. Message-id extraction now handles both the map shape (API adapters) and the SMTP receipt string, and never raises.
- The broadcast's `{{content}}` wrapper email template had its own variables (notably the `{{unsubscribe_url}}` footer link) substituted before the body was wrapped into it, so template-side tags shipped as literal text in the sent email. Variable substitution now runs once, after the body is merged into the wrapper.

## 0.1.9 - 2026-07-22

### Removed
- The legacy list system (companion to core V156, which migrated every legacy newsletters list into CRM and dropped `phoenix_kit_newsletters_lists`, `..._list_members`, and `broadcasts.list_uuid`): the list management admin UI, the `newsletters_list` broadcast source end to end (editor, `Broadcaster`, `DeliveryWorker`, `UnsubscribeController`), and the `List`/`ListMember` schemas. Requires core `>= 1.7.207` (V156); an already-delivered legacy unsubscribe link still resolves to a friendly "invalid or expired" page instead of a crash.

### Added
- The broadcast details page now shows the recipient source for `user_group` (role-sourced) broadcasts too — the frozen role-names snapshot with a "Roles" badge, plus a stale-roles warning when a targeted role has since been deleted. Previously this card rendered blank for role-sourced broadcasts.

### Fixed
- `UserGroupSource.sendable_recipients/1` and `preflight/1` (the latter recomputed on every role-checkbox click in the broadcast editor) now issue one batched CRM contacts query instead of one query per resolved user.
- `Broadcasts`, `BroadcastDetails`, and `PreferenceCenterLive` resolved viewer timezone/contact state from `mount/3` instead of `handle_params/3` — since `mount/3` runs twice per connection (disconnected + connected render), this doubled an uncached settings query in the first two, and in `PreferenceCenterLive` could run the account-linking CRM contact write during a disconnected GET. All three now resolve in `handle_params/3`, matching the existing pattern in `BroadcastEditor`.

## 0.1.8 - 2026-07-21

### Added
- New `user_group` broadcast recipient source — target core users by role (`PhoenixKit.Users.Roles`/`RoleAssignment`) directly, without requiring the CRM module. The broadcast editor gains a "Roles" multi-select alongside "Newsletter list"/"CRM list", with the same sendable/no-email/unsendable preflight breakdown as the other sources.
- A dedicated unsubscribe/opt-out flow for role-sourced recipients: a separately-salted one-click token, a confirm/already-unsubscribed/unsubscribed landing page, and `UserGroupSource.record_opt_out/1`, which writes the user's own opt-out state and (when linked) the corresponding CRM contact's, keeping both consistent.

### Fixed
- A role-sourced (`user_group`) delivery's unsubscribe link previously reused the `newsletters_list` token shape with a `nil` list_uuid, so it verified but silently opted nobody out; it now signs its own token flavor.
- `newsletters_list` sends now exclude deactivated (`is_active: false`) users, matching what `user_group` already excluded — previously a deactivated user with a stale "active" `ListMember` row still received `newsletters_list` broadcasts.
- The broadcast editor's role list is now loaded in `handle_params/3` instead of `mount/3`, avoiding a doubled roles query on every visit to the page (`mount/3` runs once for the disconnected render, once for the connected one) — matches how the newsletter/CRM list options were already loaded.
- The new "Roles" recipient-source UI strings (role picker label, preflight summary, stale-role warning) are now fully translated (en/et/ru); they had shipped without gettext extraction.

## 0.1.7 - 2026-07-20

### Fixed
- The broadcast composer's schedule field now interprets the typed time in the viewer's own timezone (personal profile setting, falling back to the system `time_zone` setting) instead of always assuming UTC — previously scheduling "21:58" always meant 21:58 UTC, firing hours later than intended for anyone ahead of UTC. A "Sends at HH:MM (tz) · HH:MM UTC" hint next to the field makes the interpretation explicit.
- The schedule field is now restored to the broadcast's actual scheduled time (in the viewer's timezone) when editing a scheduled broadcast — previously it was always blank, with no way to verify what was scheduled without retyping it.
- Timezone resolution for the schedule field moved from `mount/3` to `handle_params/3`, avoiding an uncached settings query firing twice per page load (once for the disconnected render, once for the connected one).

## 0.1.6 - 2026-07-19

### Fixed
- `process_scheduled_broadcasts/0` no longer retries a scheduled broadcast against an archived CRM list forever — `Broadcaster.send/1`'s `{:crm_list_not_active, _}` error now transitions the broadcast to a new terminal `"failed"` status instead of leaving it `"scheduled"` for every future scheduler tick to re-fetch and re-fail.
- `Delivery.changeset/2`'s `unique_constraint(:message_id)` now names the constraint after the real DB index (`idx_newsletters_deliveries_message_id`, from core migration V79) instead of Ecto's default naming convention, so a genuine unique violation returns `{:error, changeset}` instead of raising `Ecto.ConstraintError`.
- List-Unsubscribe / List-Unsubscribe-Post headers (RFC 8058) are now added for `newsletters_list` (user) broadcasts too, not just `crm_list` broadcasts — the one-click POST endpoint's controller clause was also extended to handle the `user_uuid`/`list_uuid` token shape, which previously fell through to a silent no-op.
- Added the missing `"failed"` option to the broadcasts admin page's status filter dropdown, so broadcasts that hit the new terminal failed state can be filtered to in the UI.

## 0.1.5 - 2026-07-13

### Security
- Replaced Earmark (retired, `EEF-CVE-2026-48591` — stored XSS via unescaped HTML attribute values) with MDEx for markdown-to-HTML rendering in `Content.render_markdown/1` and `render_markdown_strict/1`. Output now also runs through `PhoenixKit.Utils.HtmlSanitizer.sanitize/1` — newsletter HTML goes out to every list member by email, not just a trusted-admin preview, so it's sanitized unconditionally.

### Changed
- `earmark` dependency replaced with `mdex ~> 0.13` (matches `phoenix_kit` core and `phoenix_kit_publishing`), plus an optional `rustler` pin so the transitive `mdex_native` NIF can source-build on hosts whose precompiled variant doesn't match.
- `render_markdown_strict/1`'s error branch now returns `{:error, reason}` (an `MDEx.DecodeError`/`MDEx.InvalidInputError` struct) instead of Earmark's list of error tuples; no in-repo caller pattern-matched the previous shape.

### Fixed
- Loosened the `phoenix_kit` dependency back to `~> 1.7 and >= 1.7.189` — a prior commit had tightened it to `~> 1.7.189`, which caps consumers below `1.8.0`; the floor-with-open-ceiling form keeps the runtime schema-prefix requirement without blocking future minor releases.
- Added `.dialyzer_ignore.exs` (and wired it into `mix.exs`) for the known upstream `Gettext.Backend`/`Expo.PluralForms` `call_without_opaque` false positive, matching every other `phoenix_kit_*` package — `mix precommit` was failing dialyzer without it.

## 0.1.4 - 2026-05-25

### Added
- Full i18n coverage for the entire newsletters admin panel. Every admin LiveView (Broadcasts, Broadcast Editor, Broadcast Details, Lists, List Editor, List Members) and template now wraps user-facing strings — labels, buttons, table headers, filters, flash messages, status/delivery badges and confirm dialogs — in `gettext`/`ngettext`, backed by `PhoenixKit.Newsletters.Gettext`.
- Complete `en`/`ru`/`et` translations for all new msgids, including plural forms (`nplurals=3` for `ru`, `nplurals=2` for `et`) for the subscriber and "added users" counters.

### Changed
- Normalized all multi-word admin labels (page titles, nav tab labels, buttons, dialogs) on sentence case for consistency: `New broadcast`, `Edit broadcast`, `Broadcast details`, `New list`, `Edit list`, `List members`, `Newsletter lists`.
- Hardened the `precommit` alias to `compile --force --warnings-as-errors`, `deps.unlock --check-unused`, and `quality.ci`; refreshed dependency lockfile.

## 0.1.3 - 2026-05-09

### Added
- Per-module Gettext backend (`PhoenixKit.Newsletters.Gettext`) with `en`/`ru`/`et` catalogues for all admin sidebar tab labels. Requires `phoenix_kit` ≥ 1.7.106 (ships the `gettext_backend` Tab API); older releases render tabs as raw English (graceful degradation).
- Drift-guard test in `i18n_test.exs` asserting every admin tab label has a non-identity ru translation — fails loudly when a new tab is added without updating `priv/gettext/`.

### Changed
- i18n test suite runs `async: true` (Gettext locale is per-process, no shared state).
- Simplified `test/test_helper.exs` to one-line `ExUnit.start()` now that `phoenix_kit` 1.7.106 (with the `gettext_backend` API) is published on Hex.

## 0.1.2 - 2026-04-11

### Fixed
- Add routing anti-pattern warning to AGENTS.md

## 0.1.1 (2026-04-02)

### Improvements

- Migrate select elements to daisyUI 5 label wrapper pattern
- Fix compile warnings for optional Emails dependency
- Add `css_sources/0` for Tailwind CSS scanning of component styles

### Fixes

- Fix remaining code review issues (token keys, catch-all handlers, strip_html)
- Extract `Content` module for better separation of concerns
- Add fallback clause to `UnsubscribeController` for missing token
- Fix duplicate admin route and UUID validation in ListMembers
- Move DB queries from `mount/3` to `handle_params/3` (LiveView best practice)

## 0.1.0 (2026-03-17)

Initial release of PhoenixKit Newsletters as a standalone Hex package, extracted from the PhoenixKit monolith.

### Features

- **Mailing lists** — create and manage newsletter lists with name, slug, and status
- **Broadcasts** — compose emails in Markdown with live preview, save as draft, schedule, or send immediately
- **Batch delivery** — Oban-based pipeline streams list members in batches of 500, creates per-recipient Delivery records, and enqueues individual DeliveryWorker jobs
- **Variable substitution** — `{{name}}`, `{{email}}`, `{{unsubscribe_url}}` replaced per recipient
- **Email templates** — optional integration with PhoenixKit Emails module (soft dependency via `Code.ensure_loaded?`)
- **Delivery tracking** — per-recipient status lifecycle: pending → sent → delivered → opened / bounced / failed
- **Unsubscribe flow** — signed Phoenix.Token links (7-day expiry) for single-list or all-lists unsubscribe
- **Admin UI** — 6 LiveViews: Broadcasts index/editor/details, Lists index/editor, ListMembers
- **Rate limiting** — configurable via `newsletters_rate_limit` setting (default 14/sec)

### Architecture

- Implements `PhoenixKit.Module` behaviour with auto-discovery via `@phoenix_kit_module true`
- UUIDv7 primary keys on all schemas (Broadcast, Delivery, List, ListMember)
- Admin routes auto-generated from `admin_tabs/0`; public routes via `route_module/0`
- Configurable endpoint for token signing/verification (`PhoenixKit.Config.get(:endpoint)`)
- LiveView best practices: all DB queries in `handle_params/3`, not `mount/3`

### Dependencies

- Requires `phoenix_kit ~> 1.7.73`
- Requires Oban `~> 2.20`, Phoenix LiveView `~> 1.1`, Earmark `~> 1.4`
