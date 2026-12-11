# PR #45 — Fix e-mail previews under a nonce Content-Security-Policy

Author: timujinne. Merged 2026-11-27 (`397fc6c`). Reviewed 2026-12-11 against
locked core 3.11.0, which ships `PhoenixKitWeb.CSP`; the PR and
`CODEX_REVIEW.md` were tested on cores without it.

## What holds up

- Both previews, and only they, are stamped; assigns, stored and sent HTML are
  not. Both frames keep `sandbox="allow-same-origin"` without `allow-scripts`.
- The preference center's `session:` MFA and `on_mount` match the arities core
  3.11 exports, and the hook runs before the auth hook. The connected render
  gets the nonce of the document it patches, reconnects included.
- The suite passes with core's real CSP module loaded, so the feature-detected
  branch is now the one exercised (it was the fallback until this lock).
- Core's standard e-mail wrapper has no `<style>` and none of the tags that stop
  the stamp, so what matters here is the layout author's own HTML.

## Findings

### IMPROVEMENT - HIGH: a fork of core's stamper that had already drifted — fixed

Core 3.11 exports `stamp_styles/1,2`, the same tokenizer with later fixes. The
copy here had two faults core's does not:

- **Large messages.** The lazy `.*?` spends PCRE's match limit per byte. After a
  comment or `<style>` of 5 MB the styles that follow stayed unstamped (3 MB was
  fine). Core's reading passes at 10 MB.
- **A style with a nonce of its own** was skipped, so it previewed unstyled
  although a mail client, which has no policy, shows it. That nonce can never
  match the page's. Core writes the page's first, and HTML keeps the first.

This is security-sensitive markup reading (a nonce on the wrong element would
authorize it), so it should live once. `Web.CSP.stamp_styles/1` now calls core
through the same feature-detecting door as the rest; the local tokenizer is gone.

Evidence: this package's 27 stamp tests run against core's function gave 26
passes; the one difference is the own-nonce case above.

Cost: core 3.10.0 has the nonce but no stamp, so a host on exactly that release
with a nonce policy previews unstyled until it upgrades. Cosmetic, and 3.11
replaced it eight days later. The core floor is not raised.

### NITPICK: the tests keyed on the wrong thing — fixed

`preview_csp_test.exs` expected a stamp wherever `PhoenixKitWeb.CSP` is loaded;
that is true of 3.10, which cannot stamp. It now asks for the function. The
tokenizer's tests went with the tokenizer (core tests its own); `csp_test.exs`
keeps the promises the previews rely on: stamped under a nonce, unchanged without
one, never in a message that holds a script or in text that only looks like a
tag, and reached after 6 MB of text.

## Not changed

- `test/csp_inline_tags_test.exs` scans JS bundles although this module ships
  none (`@bundles []`). Harmless, and it fails if a script is added unlisted.
- `nonce/1` has no caller in `lib/` now. Kept: it is the documented door for the
  first inline tag someone adds.
