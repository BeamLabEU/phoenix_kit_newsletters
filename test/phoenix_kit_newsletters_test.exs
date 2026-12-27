defmodule PhoenixKitNewslettersTest do
  use ExUnit.Case, async: true

  alias PhoenixKit.Newsletters

  describe "behaviour implementation" do
    test "implements PhoenixKit.Module" do
      behaviours =
        Newsletters.__info__(:attributes)
        |> Keyword.get_values(:behaviour)
        |> List.flatten()

      assert PhoenixKit.Module in behaviours
    end

    test "has @phoenix_kit_module attribute for auto-discovery" do
      attrs = Newsletters.__info__(:attributes)
      assert Keyword.get(attrs, :phoenix_kit_module) == [true]
    end
  end

  describe "required callbacks" do
    test "module_key/0 returns a non-empty string" do
      key = Newsletters.module_key()
      assert is_binary(key)
      assert key != ""
    end

    test "module_name/0 returns a non-empty string" do
      name = Newsletters.module_name()
      assert is_binary(name)
      assert name != ""
    end

    test "enabled?/0 returns a boolean" do
      assert is_boolean(Newsletters.enabled?())
    end

    test "enable_system/0 and disable_system/0 are exported" do
      assert Code.ensure_loaded?(Newsletters)
      assert function_exported?(Newsletters, :enable_system, 0)
      assert function_exported?(Newsletters, :disable_system, 0)
    end

    test "required_modules includes emails" do
      assert "emails" in Newsletters.required_modules()
    end
  end

  describe "permission_metadata/0" do
    test "returns a map with required fields" do
      meta = Newsletters.permission_metadata()
      assert is_map(meta)
      assert Map.has_key?(meta, :key)
      assert Map.has_key?(meta, :label)
      assert Map.has_key?(meta, :icon)
      assert Map.has_key?(meta, :description)
    end

    test "key matches module_key" do
      assert Newsletters.permission_metadata().key == Newsletters.module_key()
    end

    test "icon is a non-empty string" do
      icon = Newsletters.permission_metadata().icon
      assert is_binary(icon)
      assert icon != ""
    end
  end

  describe "admin_tabs/0" do
    test "returns a non-empty list of Tab structs" do
      assert [_ | _] = Newsletters.admin_tabs()
    end

    test "admin_tabs contains expected tab IDs" do
      tab_ids = Newsletters.admin_tabs() |> Enum.map(& &1.id)
      assert :admin_newsletters in tab_ids
      assert :admin_newsletters_broadcasts in tab_ids
      refute :admin_newsletters_lists in tab_ids
    end

    test "the address-verification subtab is visible, after Layouts, behind newsletters.audiences" do
      tabs = Newsletters.admin_tabs()
      layouts = Enum.find(tabs, &(&1.id == :admin_newsletters_layouts))
      tab = Enum.find(tabs, &(&1.id == :admin_newsletters_verification))

      assert tab.path == "newsletters/verification"
      assert tab.parent == :admin_newsletters
      assert tab.permission == "newsletters.audiences"
      assert tab.live_view == {PhoenixKit.Newsletters.Web.Verification, :index}
      assert tab.visible != false
      assert tab.priority > layouts.priority
    end

    test "first tab has id :admin_newsletters" do
      first = hd(Newsletters.admin_tabs())
      assert first.id == :admin_newsletters
    end

    test "first tab has correct label" do
      first = hd(Newsletters.admin_tabs())
      assert first.label == "Newsletters"
    end

    test "first tab is a navigation section without live_view" do
      first = hd(Newsletters.admin_tabs())
      assert first.live_view == nil
    end

    test "admin tab IDs are namespaced with admin_newsletters" do
      for tab <- Newsletters.admin_tabs() do
        assert tab.id |> to_string() |> String.starts_with?("admin_newsletters"),
               "Tab #{inspect(tab.id)} is not namespaced"
      end
    end

    test "visible child tabs have live_view set" do
      [_parent | children] = Newsletters.admin_tabs()

      for tab <- children, tab.visible != false do
        assert tab.live_view != nil,
               "Visible tab #{inspect(tab.id)} has no live_view — auto-routing won't work"
      end
    end

    test "tab paths use hyphens not underscores" do
      for tab <- Newsletters.admin_tabs() do
        path = tab.path || ""
        static_part = path |> String.split(":") |> List.first()

        refute String.contains?(static_part, "_"),
               "Tab path #{path} uses underscores — use hyphens"
      end
    end
  end

  describe "user_dashboard_tabs/0" do
    test "returns a non-empty list of Tab structs" do
      assert [_ | _] = Newsletters.user_dashboard_tabs()
    end

    test "preferences tab has the expected id, absolute path, and group" do
      [tab] = Newsletters.user_dashboard_tabs()
      assert tab.id == :dashboard_newsletters_preferences
      assert tab.path == "/newsletters/preferences"
      assert tab.group == :account
    end

    test "preferences tab has no live_view — it's registered by Web.Routes' own live_session" do
      # Not one of user_dashboard_tabs/0's auto-registered (authenticated)
      # routes: the preference center must stay reachable by a signed
      # token with no login at all (spec §7), which the auto-registered
      # dashboard live_session can't offer.
      [tab] = Newsletters.user_dashboard_tabs()
      assert tab.live_view == nil
    end

    test "preferences tab is visible once CRM is available" do
      [tab] = Newsletters.user_dashboard_tabs()
      assert is_function(tab.visible, 1)
      assert tab.visible.(%{})
    end
  end

  describe "version/0" do
    test "returns a valid semver string" do
      version = Newsletters.version()
      assert is_binary(version)
      assert version =~ ~r/^\d+\.\d+\.\d+/
    end

    test "is single-sourced from mix.exs" do
      assert Newsletters.version() == Mix.Project.config()[:version]
    end
  end

  describe "optional callbacks have defaults" do
    test "get_config/0 returns a map" do
      config = Newsletters.get_config()
      assert is_map(config)
    end

    test "get_config/0 map has :enabled field" do
      config = Newsletters.get_config()
      assert Map.has_key?(config, :enabled)
    end

    test "settings_tabs/0 returns empty list" do
      assert Newsletters.settings_tabs() == []
    end

    test "children/0 returns empty list" do
      assert Newsletters.children() == []
    end

    test "route_module/0 returns Newsletters.Web.Routes" do
      assert Newsletters.route_module() == PhoenixKit.Newsletters.Web.Routes
    end

    test "encrypted_columns/0 explicitly declares no encrypted columns" do
      assert function_exported?(Newsletters, :encrypted_columns, 0)
      assert Newsletters.encrypted_columns() == []
    end
  end

  describe "enabled?" do
    test "returns false when DB unavailable" do
      refute Newsletters.enabled?()
    end
  end
end
