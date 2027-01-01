# phoenix_kit_newsletters

Newsletters module for PhoenixKit — email broadcasts and subscription management.

## Installation

Add to your `mix.exs`:

```elixir
def deps do
  [
    {:phoenix_kit_newsletters, "~> 0.13"}
    # During development (before Hex publish):
    # {:phoenix_kit_newsletters, github: "BeamLabEU/phoenix_kit_newsletters"}
  ]
end
```

## Oban Setup

PhoenixKit Newsletters uses Oban for background email delivery, in the
`newsletters_delivery` queue. `mix phoenix_kit.install` and `mix phoenix_kit.update`
add it to your Oban configuration, and `mix phoenix_kit.doctor` reports it missing.
By hand, it looks like this:

```elixir
# In config/config.exs:
config :my_app, Oban,
  repo: MyApp.Repo,
  queues: [newsletters_delivery: 10]
```

The queue name must be exactly `newsletters_delivery` — that is the queue
`PhoenixKit.Newsletters.Workers.DeliveryWorker` enqueues into. A host that
names it anything else enqueues jobs nothing drains and never sends a single
email.

Queue concurrency is the delivery-rate ceiling. Per-broadcast pacing is
configured separately, on the send profile (`rate_per_hour`, `rate_per_day`,
`pause_seconds`), and applies to one broadcast at a time.

See the [Oban documentation](https://oban.hexdocs.pm) for full configuration options.

## How It Works

PhoenixKit Newsletters auto-registers with PhoenixKit on startup.

1. Run `mix deps.get`
2. Create the tables: `mix phoenix_kit.update`, then `mix ecto.migrate`
3. Recompile PhoenixKit routes: `mix deps.compile phoenix_kit --force`
4. Restart your server
5. Enable the module in **Admin > Modules > Newsletters**

The module asks for PhoenixKit's Emails module (`phoenix_kit_emails`), for delivery
tracking. Sending works without it, but the module list then shows it as missing.

This module owns its 3 tables (`phoenix_kit_newsletters_broadcasts`,
`phoenix_kit_newsletters_deliveries`, `phoenix_kit_newsletters_layouts`) through
its own migration chain, `PhoenixKitNewsletters.Migrations`, and builds them on a
fresh install. On a host where core's older migrations already created the first
two, `V1` adopts that shape (verbatim, including the later core migrations that
layered send profiles, CRM-sourced recipients and `attachments` on top) and stamps
a version marker; it changes nothing else. `V2` adds the layouts table.
A host that once renamed these tables from their earlier `mailing` name and kept
the old primary key, foreign key and index names gets them renamed to the current
ones by `V3` (nothing is created or dropped), so `mix phoenix_kit.repair` finds
them where they are instead of proposing a second copy of each.
`mix phoenix_kit.update` in the host discovers and drives this chain the
same way it drives core's own.

## Requirements

| Dependency | Version |
|---|---|
| Elixir | `~> 1.18` |
| PhoenixKit | `>= 3.15.0 and < 4.0.0` |
| Phoenix LiveView | `~> 1.1` |
| Oban | `~> 2.20` |
| MDEx | `~> 0.13` |

### Content-Security-Policy

The pages work under a host policy that allows inline code by nonce only.
This needs the host's `csp_nonce_assign_key` setting (core's
`guides/content-security-policy.md`); nothing is configured here. Without it
the pages render as before, without nonces.

The editors' e-mail previews are covered too: the `<style>` blocks of a
previewed message get the page's nonce, in the preview only, never in mail
that is sent. A message containing `<script`, `<svg`, `<math`, `<iframe`,
`<frame`, `<object`, `<embed`, `<select` or `<template` previews without its
`<style>` blocks under such a policy; the sent mail is not affected. Style
sheets and fonts from origins the policy does not allow stay blocked in the
preview.

## Architecture

PhoenixKit Newsletters implements the `PhoenixKit.Module` behaviour and plugs into the host PhoenixKit app. It depends on the host for Repo, Mailer, Endpoint, Users, and Settings.

### Core Schemas

All schemas use UUIDv7 primary keys.

| Schema | Description |
|---|---|
| `Broadcast` | Email content (Markdown → HTML); status lifecycle: `draft → scheduled → sending → sent`, plus `cancelled`/`failed`. Audience is either a CRM contact list (`source_type "crm_list"`, `crm_list_uuid`) or a set of core roles (`source_type "user_group"`, `source_params["role_uuids"]`). Up to 10 Storage file attachments. |
| `Layout` | An operator-authored wrapper a broadcast is sent inside. One row per layout; `display_name`, `subject`, `html_body`, `text_body` are maps keyed by language. Status `active`/`archived`. `Broadcast.template_uuid` is a foreign key to it. |
| `Delivery` | Per-recipient tracking record; status: `pending → sent → delivered / opened / bounced / failed / blocked`. Exactly one owner: `user_uuid` (role recipient) or `crm_contact_uuid` + `recipient_email` (CRM recipient) — enforced by a DB CHECK constraint. |

There is no `List`/`ListMember` model any more — the old newsletters-owned
mailing lists were replaced by CRM contact lists / core roles and dropped
from the schema by core's `V156`.

### Broadcast Sending Pipeline

`Broadcaster` orchestrates sending:

1. Validates the source (a `crm_list` broadcast's list must be `active`)
2. Resolves recipients once (deduplicated; opted-out, inactive and trashed excluded). A role audience also skips an account that has not confirmed its address, unless the site does not require confirmation.
3. In one transaction, checks the status on the locked row, renders Markdown to HTML, flips the broadcast to `sending`, inserts `Delivery` records in batches of 500 via `insert_all`, and enqueues one `DeliveryWorker` Oban job per delivery, paced by the send profile's rate limits. A failure part way leaves the broadcast as it was.

`DeliveryWorker` sends individual emails and tracks delivery status. A throttled send can
run for days, so just before each email it asks the audience again: a recipient who has
since opted out, left the list or role, or been deactivated or trashed is recorded as
`blocked` and gets nothing. A role audience is blocked the same way when the address is no longer confirmed.
A failed attempt is retried after 5, then 30 minutes.

A broadcast can be cancelled while it is `scheduled` or `sending`, and only a draft can be
edited.

Once a broadcast is `sent`, its details page can send the failed deliveries again, for when a
broken connection has been fixed. Only deliveries known not to have reached a provider go out,
so nobody who has the mail gets it twice. A delivery whose job ended without a result, or whose
provider stopped answering after the mail was handed over, may have gone out, so it is left
alone, and the page says how many there are.

Each email is rendered in the recipient's language (`RecipientLanguage`: a user's preferred locale; a
CRM contact's `locale`, else the list's; else the site's content language):

- **With a layout**, the layout's HTML in that language (falling back to the base language,
  the site's language, then any) is the document. The broadcast goes where it places
  `{{{content}}}` (the older `{{content}}` still works), then one pass fills the variables:
  `{{name}}`, `{{email}}`, `{{unsubscribe_url}}`, `{{preferences_url}}`, and core's email
  chrome — `{{{header}}}`, `{{{footer}}}`, `{{logo_url}}`, `{{accent_color}}`, `{{site_name}}`,
  `{{site_url}}`, `{{subject}}`. `{{…}}` values are HTML-escaped; `{{{…}}}` are inserted raw.
- **Without a layout**, the broadcast is wrapped in core's standard email layout for the
  `newsletters` group, so a host's `_layout-newsletters` / `_header-newsletters` /
  `_footer-newsletters` template files (or the shared `_layout`/`_header`/`_footer`) apply.
- A layout's subject, when it contains `{{subject}}`, is a pattern around the broadcast's
  subject. The text part is never wrapped, and keeps each link's address after its text.
- `{{logo_url}}`, `{{accent_color}}`, `{{site_name}}` and `{{site_url}}` also work in a subject
  pattern, in a body without a layout, and in the text part. Placeholders work in Markdown
  links too: `[Unsubscribe]({{unsubscribe_url}})`. An email that does not hold its
  reader's `{{unsubscribe_url}}`, in the body, the layout or a host's footer file, gets a
  small Unsubscribe line at the end of both parts. A `{{preferences_url}}` link does not
  stand in for it, as that link expires.

Layouts are managed under **Newsletters → Layouts** in the admin. Rows created before
this table existed (operator-authored email templates, plus any system email a broadcast or
the default-layout setting still pointed at, as archived) were carried over by migration V2
under their own uuids.

## Modules

| Module | Role |
|---|---|
| `Newsletters` | Main context — CRUD for broadcasts, deliveries, scheduled processing |
| `PhoenixKitNewsletters.Migrations` | This module's own versioned migration chain (`migration_module/0`) |
| `Layouts` | Layout context — list/get/create/update/archive/restore, default layout |
| `Render` | Builds one email's subject, HTML and text (layout, language, core chrome) |
| `Broadcaster` | Validates, renders and sends a broadcast; enqueues Oban jobs |
| `DeliveryWorker` | Oban worker — sends individual emails, tracks delivery status |
| `CRMSource` | Soft-dependency bridge to `phoenix_kit_crm` contact lists |
| `UserGroupSource` | Role-based audience resolution and opt-out |
| `EmailVerification` | Soft bridge to the host-configured address verification engine; neutral values without one |
| `VerificationEngine` | Behaviour an address verification engine implements (see [Address verification engine](#address-verification-engine)) |
| `Paths` | Centralized path helpers — always use instead of hardcoding URLs |
| `Web.Broadcasts` | Admin LiveView — broadcasts index |
| `Web.BroadcastEditor` | Admin LiveView — create/edit broadcast with Markdown editor |
| `Web.BroadcastDetails` | Admin LiveView — delivery stats and recipient list |
| `Web.LayoutsIndex` | Admin LiveView — layouts list, archive/restore, default layout |
| `Web.LayoutEditor` | Admin LiveView — create/edit a layout per language, with preview |
| `Web.Verification` | Admin LiveView — address verification of a broadcast audience |
| `Web.PreferenceCenterLive` | Public LiveView — self-service subscription preferences (token or login) |
| `Web.UnsubscribeController` | Public controller — confirm/unsubscribe/one-click flow |
| `Web.Routes` | Public route definitions via `route_module/0` |

## Settings

| Key | Default | Description |
|---|---|---|
| `newsletters_enabled` | `false` | Enables/disables the module |
| `newsletters_default_template` | — | UUID of the layout new broadcasts start with (set from the Layouts page) |
| `from_email` | `noreply@example.com` | Sender email address (shared with core, used by the legacy send path) |
| `from_name` | `Newsletter` | Sender display name (shared with core, used by the legacy send path) |

## Address verification engine

**Newsletters → Address verification** checks the addresses a broadcast audience
would mail (a CRM list or a set of roles, resolved the same way the sender
resolves them) against an address verification engine. This package does not ship
an engine and does not depend on one: the host names the module that plays that
part, and without one the page says "no engine is configured" and every call
degrades to a neutral value.

```elixir
# In config/config.exs:
config :phoenix_kit_newsletters, :email_verification_engine, MyApp.AddressVerification
```

There is no default engine: a host that expects the page to find one on its own
has to add this line.

The module implements the `PhoenixKit.Newsletters.VerificationEngine` behaviour
(the callbacks are documented there):

| Callback | Purpose |
|---|---|
| `verify/2` | Verifies one address. Its presence marks the module as an engine |
| `enabled?/0` | Whether the engine is switched on; the page shows "switched off" otherwise |
| `queue_configured?/0` | Whether the host runs the Oban queue the engine's batches need |
| `results_for/1`, `summary/1` | Stored verdicts and per-status counts for a list of addresses |
| `start_batch/4`, `latest_batch/2`, `get_batch/1` | Start a background batch for an audience, find its newest batch, read one |
| `subscribe_batch/1` | Subscribes the caller to the batch's progress, delivered as `{:email_verify_batch, %{uuid:, state:, processed:, total:, counts:}}` |
| `max_batch_size/0` | The most distinct addresses one batch can hold |
| `statuses_for/1` *(optional)* | Light status/reason/level maps without step logs; the page falls back to `results_for/1` |
| `smtp_mode/0`, `runner_status/0` *(optional)* | An SMTP stage that waits for a remote runner; read as `"off"` / `nil` when absent |
| `settings_path/0` *(optional)* | Path of the engine's own settings page; the SMTP-runner hint links to it, and is plain text when there is none |

Every call is guarded by `function_exported?/3`, so an engine that lacks a callback
degrades instead of crashing the page, and a failure inside the engine is logged
(with addresses masked) and answered with the neutral value.

## Unsubscribe Flow

Tokens are `Phoenix.Token`, signed with the host's endpoint (or `config :phoenix_kit,
endpoint: ...` if you set one), with three distinct salts — never merge them, a
per-list link must never open the full preference page. An unsubscribe link never
expires, because an opt-out has to keep working however old the mail is. A
preference link lasts 30 days, because it can also resubscribe someone.

Unsubscribing from everything covers the person, not one row: every CRM contact
holding the address, and the account holding it. Resubscribing undoes all of that.
An account has to confirm its address before the preference page links it to a
contact.

| Salt | Payload | Used by |
|---|---|---|
| `"unsubscribe"` | `%{contact_uuid, crm_list_uuid}` | Per-list CRM unsubscribe link |
| `"newsletters_user_optout"` | `%{user_uuid}` | Role-recipient ("user_group") opt-out link |
| `"newsletters_preferences"` | `%{contact_uuid}` | Preference-center link |

| Route | Behaviour |
|---|---|
| `GET /newsletters/unsubscribe?token=` | Confirm page only; never mutates |
| `POST /newsletters/unsubscribe` (`scope=list`) | Removes the contact from that CRM list |
| `POST /newsletters/unsubscribe` (`scope=all`) | Contact-level opt-out across every list |
| `POST /newsletters/unsubscribe` (`scope=role_optout`) | Records the role recipient's opt-out |
| `GET /newsletters/unsubscribe/one-click` | Redirects to the confirm page, never mutates |
| `POST /newsletters/unsubscribe/one-click` | RFC 8058 one-click unsubscribe, always answers 200 |
| `GET /newsletters/preferences[?token=]` | Preference center (token, or an authenticated user's linked contact) |

The `UnsubscribeController` verifies the token and performs the requested
action; only `POST` handlers ever mutate state — a mail client's automatic
link-scanning `GET` never unsubscribes anyone.

These pages answer in the language of the email the link came from: the contact's
language, then the list's, then the site's, or a role recipient's preferred
language. A token visitor to the preference center sees it in the contact's own
language when the contact has one.

## Removing this module

There is deliberately **no automated uninstall**.
`PhoenixKitNewsletters.Migrations.down/1` never drops either table or a row
in them, for any target version — a host that merely removes this
dependency from `mix.exs` has not consented to deleting every broadcast's
history and per-recipient delivery/bounce tracking, and a migration whose
result depended on which packages happen to be compiled in would be
nondeterministic. Removing the data is therefore a deliberate, manual
operator step, in FK-safe order (children before parents):

```sql
-- Only after removing :phoenix_kit_newsletters from mix.exs, and only if
-- you actually want every broadcast and its delivery history gone for
-- good. Does NOT touch phoenix_kit_email_send_profiles — that table
-- belongs to core, not this module.
DROP TABLE phoenix_kit_newsletters_deliveries;
DROP TABLE phoenix_kit_newsletters_broadcasts;
DROP TABLE phoenix_kit_newsletters_layouts;
```

Dropping `phoenix_kit_newsletters_broadcasts` also removes the `pknl_schema:<N>`
version marker, which is a `COMMENT` on that table — no separate step is needed.

If you want to keep the tables (e.g. you plan to reinstall the module
later) but stop this chain from tracking them, clear the version marker
instead:

```sql
COMMENT ON TABLE phoenix_kit_newsletters_broadcasts IS NULL;
```

## Development

```bash
mix deps.get        # Install dependencies
mix test            # Run all tests
mix format          # Format code
mix credo           # Lint / code quality
mix dialyzer        # Static type checking
```
