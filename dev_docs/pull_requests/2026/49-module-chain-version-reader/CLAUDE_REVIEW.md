# PR #49: Read the migration version through core's ModuleChain

- Author: mdon
- State when reviewed: open (`7212b1b5`, based on `992821c`)
- Reviewer: Claude
- Date: 2026-12-30

## Verdict

The code is right. **Do not merge yet**: it needs a core release that does not
exist, and the PR needs the changes under findings 1 to 3 when that release is out.

## What was checked

- `ModuleChain` was read at core's merge of #1162 (`088fd8d2`). It keeps this
  chain's marker format and reads every marker as the old reader did: absent,
  unmarked, foreign and unparsable are all `0`. The `COMMENT ON TABLE` statements
  come out the same, which the frozen-statement tests confirm.
- The new raise is safe for core's callers. `Migrations.Modules.describe/2` turns
  a raising coordinator into `:error`, and `pending/1` never migrates an `:error`.
- `up/1` and `down/1` still re-read the version inside the migration.
- Against core `main` (`5d9f5d1f6`), with `needs_unreleased_core` included, all
  1180 tests of the PR ran. The one failure is `CorePinConformanceTest`, which
  rejects the local `path:` dependency used for the run.
- The unprivileged-role case was checked by reading the query (`pg_class` lists
  every table), not by running it: the test database user cannot create roles.

## Findings

### 1. BUG - HIGH: on any released core this breaks the build and every host's update (open)

`PhoenixKit.Migrations.ModuleChain` is in core `main` but not in 3.14.1, the newest
release, and the requirement here still admits 3.14.1. Run on the current lock:

- `mix compile --warnings-as-errors` fails, so `mix precommit` does too.
- `mix test` reports 32 failures and excludes 855 tests. The test helper runs the
  chain, the chain raises `UndefinedFunctionError`, and the helper takes that for
  "no database".
- A host on 3.14.1 would get the same error from `up/1`, so a fresh install could
  not create its tables.

The PR description says to merge after the core release and raise the floor then.
Nothing in the code enforces that, and GitHub shows the PR as mergeable. When core
is released, in this PR and before merging: raise the floor in `mix.exs`, update
`mix.lock`, `CorePinConformanceTest` and the version named in `AGENTS.md`. Core
`main` still says `3.14.1`, so the floor has to be the next version, not that one.

### 2. IMPROVEMENT - MEDIUM: the one behaviour change has no test (open)

The PR exists so that an unreadable catalog raises instead of reading `0`. The new
test file covers only the answers that did not change, and passes against the old
reader too, as the description says. Putting `rescue _ -> 0` back would pass every
test. This test passes on the PR branch and belongs in `migrations_version_test.exs`:

```elixir
defmodule FailingRepo do
  def query(_sql, _params, _opts),
    do: {:error, %DBConnection.ConnectionError{message: "down"}}
end

test "an unreadable catalog raises instead of reading 0" do
  repo = Application.get_env(:phoenix_kit, :repo)
  Application.put_env(:phoenix_kit, :repo, FailingRepo)
  on_exit(fn -> Application.put_env(:phoenix_kit, :repo, repo) end)

  assert_raise PhoenixKit.Migrations.ModuleChain.UnreadableError, fn ->
    Chain.migrated_version_runtime()
  end
end
```

### 3. IMPROVEMENT - MEDIUM: `needs_unreleased_core` does not do what it says (open)

The tag skips 10 tests on a released core, but every test that touches the chain
needs `ModuleChain`, starting with the test helper (finding 1). Once the floor is
raised the tag only hides 10 tests that would pass. The comment also gives a
command with `PHOENIX_KIT_PATH`, which this repo does not support (`AGENTS.md`: no
`pk_dep/3`). Remove the tag, the exclusion and the comment with the floor change.

### 4. NITPICK: the description overstates the old risk for this module (no change needed)

It says a wrong `0` leads to a migration "whose rollback drops the tables". That is
true of some modules, but `down/1` here never drops a table, for any target. A
wrong `0` cost a redundant migration file and a replay of idempotent statements.
The docs in the code are accurate.

## Second look, 2027-01-01: merged on core 3.15.0

Core 3.15.0 was released on 2026-12-31 with `PhoenixKit.Migrations.ModuleChain`, so
the PR was merged (`4307945`), right after the commit that raises the floor
(`fa2faac`). The PR branch itself had not changed since the review above.

`ModuleChain` was read again as released: one `pg_catalog` query, the marker parsed
as before, and every failure raised as `UnreadableError`.

- Finding 1: resolved. The requirement is `>= 3.15.0 and < 4.0.0` in `mix.exs`,
  `README.md`, `AGENTS.md` and `CorePinConformanceTest`, which now also rejects 3.14.1.
- Finding 2: resolved. The test for an unreadable catalog is in
  `migrations_version_test.exs`.
- Finding 3: resolved. The `needs_unreleased_core` tag, its exclusion and its comment
  are gone, so the PR's 10 tests run by default.

What else changed for core 3.15.0:
`dev_docs/reviews/2027-01-01-core-3.15.0/CLAUDE_REVIEW.md`.
