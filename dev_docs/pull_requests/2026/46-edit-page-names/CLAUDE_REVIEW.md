# PR #46 — Name the broadcast and layout edit pages by their record

Author: mdon. **Open** at review (`650f7f5`), 2026-12-11. Reviewed in a worktree
with `main` merged in; nothing was pushed to the PR's branch.

Follows core's edit-page convention (BeamLabEU/phoenix_kit#1105, also open).

## Verdict

Correct. One performance regression to fix before merging. No bugs.

## What holds up

- Titles are set in `handle_params/3`, as core's guide asks: core clears
  `page_heading` on every patch. `send_now`, the only save that stays on the
  page, re-titles; on `/new` its patch to `/edit` reloads them.
- The blank-subject case never yields `Edit `. `et` and `ru` are translated.
- The author could not run integration tests. Run here, merged with `main`: 1181
  tests, 0 failures. Format clean.

## Findings

### IMPROVEMENT - MEDIUM: the attribute spread turns off the layout's change tracking

`broadcast_editor.html.heex:10`, `layout_editor.html.heex:10`

    {%{page_heading: assigns[:page_heading], page_heading_path: assigns[:page_heading_path]}}

A spread that reads assigns makes LiveView compile the call with
`__changed__: nil` (`Phoenix.LiveView.Engine.to_component_tracking`), so the
admin chrome re-renders in full on every event. Both pages handle an event per
keystroke. Measured as the diff for one `validate` (single runs, so read the
times loosely):

| Editor | main | PR | with the fix below |
|---|---|---|---|
| Layout | 7.3 KB, 8 ms | 10.5 KB, 13 ms | 7.3 KB, 5 ms |
| Broadcast | 10.3 KB, 5 ms | 13.5 KB, 14 ms | 10.3 KB, 6 ms |

The form inside keeps its tracking (`TagEngine.__assigns__/3`), so this is chrome
only, not the media picker.

Fix: go through an undeclared local component. It has no `attr`s, so a core
without `page_heading` raises no warning, and being a plain function call it
passes `__changed__` on:

```elixir
# A plain call: a core before `page_heading` would warn about the attribute, and
# a `{...}` spread would turn off change tracking.
defp edit_layout(assigns), do: PhoenixKitWeb.Components.LayoutWrapper.app_layout(assigns)
```

```heex
<.edit_layout
  ...
  page_heading={assigns[:page_heading]}
  page_heading_path={assigns[:page_heading_path]}
>
```

Tried here: compiles with `--warnings-as-errors` on core 3.11.0, 413 web tests
pass. Once the core floor has `page_heading`, both go back to a plain
`app_layout` call.

### IMPROVEMENT - MEDIUM: on released core the editor loses its link to the broadcast

Core 3.11.0, the newest release, has no `page_heading`, so the bar shows "Edit
<subject>" and the dropped crumb was the only link to the broadcast's details
page. Core's guide accepts this for older cores, so it does not block, but
merging after the core release that has #1105 avoids shipping it.

### NITPICK: the layout editor's "Untitled" cannot be reached

`Layout.display_name/2` falls back to `layout.name`, which is required and
format-checked. Harmless.
