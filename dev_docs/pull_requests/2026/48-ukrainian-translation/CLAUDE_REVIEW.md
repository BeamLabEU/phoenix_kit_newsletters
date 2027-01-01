# PR #48: Add Ukrainian (uk) translation

- Author: timujinne
- State when reviewed: open, draft (`1e6a82da`, based on `992821c`)
- Reviewer: Claude
- Date: 2026-12-30

## Verdict

Ready to merge once it leaves draft. No bugs. One point was fixed on `main` so
the merge does not break a repo rule.

## What was checked

- All 281 entries were read against the English. The three plural forms agree in
  case and number, address is formal throughout, and the feminine address
  verdicts ("Дійсна", "Не перевірена") agree with "адреса".
- `broadcasts`, `deliveries` and `addresses` are only used as pagination nouns
  after a count, so the genitive plural is right. It matches `ru`.
- `Sent` keeps its two meanings apart: "Надісланий" for a broadcast status
  (`pgettext`), "Надіслано" for a delivery, a count and a column.
- Form errors render as `Field: message` (`FormErrors.messages/1`), and the
  Ukrainian messages read correctly in that shape.
- Core has a `uk` catalogue, so the pages do not mix languages.
- No list of locales in `lib/`, `config/` or `README.md` needed the new entry.
- Full suite on the PR branch: 1176 tests, 0 failures.
  `mix gettext.extract --check-up-to-date` passes.
- Not checked in a browser.

## Findings

### 1. IMPROVEMENT - MEDIUM: `AGENTS.md` goes over its 32 KiB limit (fixed on `main`)

The file must stay below 32 KiB (32768 bytes). It was 32766 bytes, and adding
`` , `uk` `` makes it 32772. The commit that adds this review shortens the opening
line on `main` by 8 bytes, away from the line the PR edits, so the merged file is
32764 bytes. The PR needs no change.

### 2. NITPICK: "broadcast" is "розсилка" in one string (not changed)

"Check the addresses of a broadcast audience" is "Перевірка адрес аудиторії
розсилки". Everywhere else a broadcast is "випуск" and "розсилки" is the module.
"Перевірка адрес аудиторії випуску" would match. Left to the author: the current
text is understandable.

### 3. NITPICK: the standard layout has two names (not changed)

"Standard email layout" is "Стандартне оформлення листів", but "Use the standard
layout by default" and "New broadcasts now start with the standard layout" say
"стандартний макет". They are the same thing. "Оформлення" is the better word,
because the standard one is not a "макет" the admin can open. Left to the author.

## Second look, 2026-12-30: `fd64f2f1`

The author pushed one more commit after this review. It changes Ukrainian wording
and one sentence of `AGENTS.md`, keeps every placeholder and plural form, and
resolves findings 2 and 3. The date columns now have headers of their own ("Дата
надсилання"), so they no longer repeat the counters'. Merged.

Finding 1 came back: the new `AGENTS.md` sentence is 6 bytes longer, which made the
merged file 32770 bytes. The commit after the merge trims another 8.

## Third look, 2027-01-01: on core 3.15.0

Nothing to change. The catalogue is up to date
(`mix gettext.extract --check-up-to-date`) and `I18nTest` passes. One string on these
pages was still English in Ukrainian: AM/PM on a site with a 12-hour clock. Core
3.15.0 translates it, and the pages now use that
(`dev_docs/reviews/2027-01-01-core-3.15.0/CLAUDE_REVIEW.md`, finding 3).
