defmodule PhoenixKit.Newsletters.I18nTest do
  @moduledoc """
  Smoke test for the per-module i18n wiring.

  Confirms that:
    * Every admin tab registered by `PhoenixKit.Newsletters.admin_tabs/0`
      carries `gettext_backend: PhoenixKit.Newsletters.Gettext`.
    * Locale switching on the module's own backend produces translated
      labels for at least one well-known msgid (regression guard for
      the `priv/gettext/<locale>/LC_MESSAGES/default.po` shipping with
      the package).
    * Falls back to the raw msgid for an unknown locale.
  """

  use ExUnit.Case, async: true

  alias PhoenixKit.Dashboard.Tab
  alias PhoenixKit.Newsletters
  alias PhoenixKit.Newsletters.Broadcast
  alias PhoenixKit.Newsletters.Delivery
  alias PhoenixKit.Newsletters.Gettext, as: NewslettersGettext
  alias PhoenixKit.Newsletters.Web.BroadcastDetails
  alias PhoenixKit.Newsletters.Web.Broadcasts

  setup do
    original = Gettext.get_locale(NewslettersGettext)
    on_exit(fn -> Gettext.put_locale(NewslettersGettext, original) end)
    :ok
  end

  # An unknown status falls through to the raw value, so a status added to a
  # schema without a label shows up untranslated instead of failing.
  describe "status labels (drift guard)" do
    test "every broadcast status has a label on both broadcast pages" do
      for status <- Broadcast.valid_statuses(), page <- [Broadcasts, BroadcastDetails] do
        refute page.status_label(status) == status,
               "#{inspect(page)}.status_label/1 has no clause for #{inspect(status)}"
      end
    end

    test "every delivery status has a label" do
      for status <- Delivery.valid_statuses() do
        refute BroadcastDetails.delivery_label(status) == status,
               "BroadcastDetails.delivery_label/1 has no clause for #{inspect(status)}"
      end
    end
  end

  describe "admin_tabs/0 wiring" do
    test "every tab carries the module's own gettext backend" do
      for tab <- Newsletters.admin_tabs() do
        assert tab.gettext_backend == NewslettersGettext,
               "Tab #{inspect(tab.id)} is missing or wrong gettext_backend " <>
                 "(got #{inspect(tab.gettext_backend)})"

        assert tab.gettext_domain == "default"
      end
    end

    test "every tab label has a non-identity ru and uk translation (drift guard)" do
      for locale <- ["ru", "uk"], tab <- Newsletters.admin_tabs() do
        Gettext.put_locale(NewslettersGettext, locale)
        translated = Tab.localized_label(tab)

        refute translated == tab.label,
               "Tab #{inspect(tab.id)} label #{inspect(tab.label)} has no #{locale} " <>
                 "translation in priv/gettext/#{locale}/LC_MESSAGES/default.po. " <>
                 "Add the msgid to default.pot and run `mix gettext.merge priv/gettext`."
      end
    end
  end

  describe "catalogue parity" do
    @locales ["en", "et", "ru", "uk"]

    defp msgids(path) do
      path
      |> File.read!()
      |> then(&Regex.scan(~r/^msgid "(.+)"$/m, &1))
      |> Enum.map(fn [_, msgid] -> msgid end)
      |> MapSet.new()
    end

    # A new gettext call reaches the .pot the moment someone runs the
    # extractor, but the .po files only follow if the merge is run too —
    # and a msgid missing from a locale renders as raw English with no
    # error anywhere. Compare the sets instead of waiting for a translator
    # to notice.
    test "every msgid in default.pot exists in every locale's catalogue" do
      template = msgids("priv/gettext/default.pot")

      for locale <- @locales do
        path = "priv/gettext/#{locale}/LC_MESSAGES/default.po"
        missing = MapSet.difference(template, msgids(path))

        assert MapSet.size(missing) == 0,
               "#{path} is missing #{MapSet.size(missing)} msgid(s) present in " <>
                 "default.pot: #{inspect(MapSet.to_list(missing))}. " <>
                 "Run `mix gettext.merge priv/gettext` and translate them."
      end
    end

    # Merging leaves a new entry with an empty msgstr, which gettext
    # silently renders as the raw msgid — so a merged-but-untranslated
    # catalogue looks exactly like a translated one at runtime. The header
    # entry (empty msgid) is excluded by requiring a non-empty msgid.
    test "no locale carries an untranslated entry" do
      for locale <- @locales do
        path = "priv/gettext/#{locale}/LC_MESSAGES/default.po"

        untranslated =
          ~r/^msgid "(.+)"\nmsgstr ""$/m
          |> Regex.scan(File.read!(path))
          |> Enum.map(fn [_, msgid] -> msgid end)

        assert untranslated == [],
               "#{path} has #{length(untranslated)} msgid(s) with an empty " <>
                 "translation: #{inspect(untranslated)}"
      end
    end
  end

  describe "Ukrainian catalogue" do
    @pot "priv/gettext/default.pot"
    @uk "priv/gettext/uk/LC_MESSAGES/default.po"

    defp messages(path), do: Expo.PO.parse_file!(path).messages

    defp key(message) do
      {message.msgctxt && IO.iodata_to_binary(message.msgctxt),
       IO.iodata_to_binary(message.msgid)}
    end

    defp translations(%Expo.Message.Singular{msgstr: msgstr}), do: [IO.iodata_to_binary(msgstr)]

    defp translations(%Expo.Message.Plural{msgstr: forms}),
      do: Enum.map(forms, fn {_index, msgstr} -> IO.iodata_to_binary(msgstr) end)

    defp placeholders(text) do
      ~r/%\{\w+\}|\{\{\{?\w+\}?\}\}/ |> Regex.scan(text) |> List.flatten() |> Enum.sort()
    end

    test "has exactly the msgids of default.pot" do
      assert MapSet.new(messages(@uk), &key/1) == MapSet.new(messages(@pot), &key/1)
    end

    test "has no empty or fuzzy entry" do
      for message <- messages(@uk) do
        refute Expo.Message.has_flag?(message, "fuzzy"), "fuzzy: #{inspect(key(message))}"
        refute "" in translations(message), "empty: #{inspect(key(message))}"
      end
    end

    test "keeps the placeholders of every msgid, in every plural form" do
      for message <- messages(@uk) do
        {_context, msgid} = key(message)

        expected =
          case message do
            %Expo.Message.Plural{msgid_plural: plural} ->
              placeholders(IO.iodata_to_binary(plural))

            _ ->
              placeholders(msgid)
          end

        for translation <- translations(message) do
          assert placeholders(translation) == expected,
                 "#{inspect(msgid)} -> #{inspect(translation)}"
        end
      end
    end

    test "fills in all three plural forms" do
      for message <- messages(@uk), match?(%Expo.Message.Plural{}, message) do
        assert length(translations(message)) == 3, inspect(key(message))
      end

      for {count, text} <- [
            {1, "1 адреса для надсилання"},
            {3, "3 адреси для надсилання"},
            {11, "11 адрес для надсилання"},
            {21, "21 адреса для надсилання"}
          ] do
        assert Gettext.with_locale(NewslettersGettext, "uk", fn ->
                 Gettext.dngettext(
                   NewslettersGettext,
                   "default",
                   "%{count} sendable address",
                   "%{count} sendable addresses",
                   count
                 )
               end) == text
      end
    end

    test "translates what a recipient reads" do
      Gettext.put_locale(NewslettersGettext, "uk")

      for {msgid, text} <- [
            {"Unsubscribe", "Відписатися"},
            {"Email preferences", "Налаштування розсилок"},
            {"Resubscribe", "Підписатися знову"}
          ] do
        assert Gettext.dgettext(NewslettersGettext, "default", msgid) == text
      end
    end

    test "resolves the parent tab to 'Розсилки'" do
      Gettext.put_locale(NewslettersGettext, "uk")

      parent = Enum.find(Newsletters.admin_tabs(), &(&1.id == :admin_newsletters))
      assert Tab.localized_label(parent) == "Розсилки"
    end
  end

  describe "address verification messages" do
    alias PhoenixKit.Newsletters.Web.Verification

    test "the gave-up reason is translated" do
      for {locale, text} <- [
            {"en", "Verification failed, will need a re-run"},
            {"et", "Kontroll ebaõnnestus, vaja uuesti käivitada"},
            {"ru", "Проверка не удалась, нужен повторный запуск"},
            {"uk", "Перевірка не вдалася, потрібен повторний запуск"}
          ] do
        Gettext.put_locale(NewslettersGettext, locale)
        assert Verification.reason_label("job_failed") == text, locale
      end
    end

    test "the SMTP stage labels are translated into Russian" do
      Gettext.put_locale(NewslettersGettext, "ru")

      assert Verification.status_label(:smtp_pending) == "Ждёт SMTP"
      assert Verification.status_label(:mx_ok) == "Домен OK (без SMTP)"
      assert Verification.reason_label("catch_all") == "Catch-all"

      for reason <- ~w(smtp_pending mailbox_unknown mailbox_full greylisted smtp_blocked
                       smtp_timeout smtp_connect_failed mail_from_rejected smtp_ok smtp_reset) do
        assert Verification.reason_label(reason) =~ ~r/\p{Cyrillic}/u, reason
      end
    end

    test "the SMTP stage labels are translated into Estonian" do
      reasons =
        ~w(smtp_pending mailbox_unknown mailbox_full greylisted smtp_blocked
           smtp_timeout smtp_connect_failed mail_from_rejected smtp_ok smtp_reset)

      Gettext.put_locale(NewslettersGettext, "en")
      english = Map.new(reasons, &{&1, Verification.reason_label(&1)})
      Gettext.put_locale(NewslettersGettext, "et")

      for reason <- reasons do
        assert Verification.reason_label(reason) != english[reason], reason
      end

      assert Verification.status_label(:smtp_pending) != "Waiting for SMTP"
    end

    test "an unknown reason is shown as it is, and no reason as nothing" do
      assert Verification.reason_label("something_new") == "something_new"
      assert Verification.reason_label(nil) == ""
    end
  end

  describe "Tab.localized_label/1 against the module's catalogue" do
    test "ru locale resolves the parent 'Newsletters' tab to 'Рассылки'" do
      Gettext.put_locale(NewslettersGettext, "ru")

      parent = Enum.find(Newsletters.admin_tabs(), &(&1.id == :admin_newsletters))
      assert Tab.localized_label(parent) == "Рассылки"
    end

    test "et locale resolves the parent 'Newsletters' tab to 'Uudiskirjad'" do
      Gettext.put_locale(NewslettersGettext, "et")

      parent = Enum.find(Newsletters.admin_tabs(), &(&1.id == :admin_newsletters))
      assert Tab.localized_label(parent) == "Uudiskirjad"
    end

    test "unknown locale falls back to the raw msgid" do
      Gettext.put_locale(NewslettersGettext, "zz")

      parent = Enum.find(Newsletters.admin_tabs(), &(&1.id == :admin_newsletters))
      assert Tab.localized_label(parent) == "Newsletters"
    end
  end
end
