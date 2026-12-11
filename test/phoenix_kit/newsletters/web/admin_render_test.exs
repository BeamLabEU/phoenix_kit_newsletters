defmodule PhoenixKit.Newsletters.Web.AdminRenderTest do
  @moduledoc """
  Renders the admin list templates to HTML. The LiveView client refuses a
  `phx-change` on an input outside a `<form>` — and callback-level tests
  (`handle_event/3` called directly) cannot see markup — so the shape of
  the markup is pinned here.
  """

  use PhoenixKitNewsletters.DataCase, async: false

  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias PhoenixKit.Newsletters.Layout
  alias PhoenixKit.Newsletters.Layouts
  alias PhoenixKit.Newsletters.Web.Broadcasts
  alias PhoenixKit.Newsletters.Web.LayoutsIndex
  alias PhoenixKitNewsletters.Test.Repo
  alias PhoenixKitNewsletters.Test.UrlStateHarness

  setup do
    PhoenixKit.Settings.update_boolean_setting("newsletters_enabled", true)
    :ok
  end

  defp render_page(module, params) do
    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}

    {:noreply, socket} =
      if Code.ensure_loaded?(module) and function_exported?(module, :__phoenix_kit_url_state__, 0) do
        {:ok, socket} = UrlStateHarness.mount(module, params, socket)
        UrlStateHarness.handle_params(module, params, "/", socket)
      else
        {:ok, socket} = module.mount(params, %{}, socket)
        module.handle_params(params, "/", socket)
      end

    socket.assigns
    |> Map.merge(%{url_path: "/admin/newsletters", phoenix_kit_current_scope: nil})
    |> module.render()
    |> rendered_to_string()
  end

  # The status <select> sits inside the form that carries phx-change, and
  # carries no phx-change of its own. (No HTML parser among this package's
  # deps; the rendered markup is regular enough for these patterns.)
  defp assert_filter_in_form(html, form_id) do
    assert [_, form_body] =
             Regex.run(
               ~r{<form[^>]*id="#{form_id}"[^>]*phx-change="filter_status"[^>]*>(.*?)</form>}s,
               html
             ),
           "no form##{form_id} with phx-change=\"filter_status\""

    assert form_body =~ ~r{<select[^>]*name="status"}
    refute html =~ ~r{<select[^>]*phx-change}
  end

  # A `{...}` spread on a component turns LiveView's change tracking off for the
  # call. On the layout that sends the whole admin chrome again on every event,
  # and the editors have one per keystroke.
  test "no admin page passes the layout a spread" do
    layouts =
      for path <- Path.wildcard("lib/**/*.heex"),
          [tag] <-
            Regex.scan(
              ~r/^<(?:PhoenixKitWeb\.[\w.]+\.app_layout|\.edit_layout)\b.*?^>/ms,
              File.read!(path)
            ),
          do: {path, tag}

    assert Enum.count(layouts, fn {_path, tag} -> tag =~ "page_heading" end) == 2

    assert [] == for({path, tag} <- layouts, tag =~ ~r/^\s*\{/m, do: path)
  end

  test "the layouts status filter is a form" do
    assert_filter_in_form(render_page(LayoutsIndex, %{}), "layouts-status-filter")
  end

  test "the broadcasts status filter is a form, with and without results" do
    {:ok, _} =
      PhoenixKit.Newsletters.create_broadcast(%{
        subject: "Listed",
        source_type: "user_group",
        source_params: %{"role_uuids" => [Ecto.UUID.generate()]}
      })

    assert_filter_in_form(render_page(Broadcasts, %{}), "broadcasts-status-filter")

    # A filter that matches nothing keeps the filter on screen.
    html = render_page(Broadcasts, %{"status" => "failed"})
    assert_filter_in_form(html, "broadcasts-status-filter")
    assert html =~ "No broadcasts with this status"
  end

  test "a carried-over system email is badged and has no Restore button" do
    system =
      Repo.insert!(%Layout{
        name: "test_email",
        status: "archived",
        html_body: %{"en" => "<p>core email</p>"},
        metadata: %{"email_is_system" => true}
      })

    {:ok, operator} =
      Layouts.create_layout(%{
        "name" => "old_layout",
        "status" => "archived",
        "html_body" => %{"en" => "{{{content}}}"}
      })

    html = render_page(LayoutsIndex, %{"status" => "archived"})

    # Any attribute order: core's menu button writes these from its `rest` map, and
    # a small map's atom keys come out in the order the VM created the atoms (OTP
    # 28 here), which follows module load order and so differs between runs.
    restore_for = fn uuid ->
      for [button] <- Regex.scan(~r{<button[^>]*>}, html),
          button =~ ~s(phx-click="restore"),
          button =~ ~s(phx-value-uuid="#{uuid}"),
          do: button
    end

    assert [] = restore_for.(system.uuid)
    assert [_] = restore_for.(operator.uuid)

    # One badge, in the system email's own row.
    assert [_] =
             Regex.scan(
               ~r{<span[^>]*class="[^"]*badge[^"]*"[^>]*>\s*System email\s*</span>},
               html
             )

    [system_row] = Regex.run(~r{<tr[^>]*>(?:(?!</tr>).)*test_email(?:(?!</tr>).)*</tr>}s, html)
    assert system_row =~ "System email"
  end
end
