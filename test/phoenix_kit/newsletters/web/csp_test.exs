defmodule PhoenixKit.Newsletters.Web.CSPTest do
  @moduledoc """
  `Web.CSP.stamp_styles/1`: the door to core's nonce stamp. Core tests how the
  markup is read; this holds the promises the previews here rely on.
  """

  use ExUnit.Case, async: true

  alias PhoenixKit.Newsletters.Web.CSP

  # Core before 3.11 has no stamp: a preview is then left as it is.
  @stamps? Code.ensure_loaded?(PhoenixKitWeb.CSP) and
             function_exported?(PhoenixKitWeb.CSP, :stamp_styles, 1)

  # Sets the page's nonce the way core's `on_mount` does, in this test's process.
  defp put_nonce(_context) do
    session = %{"phoenix_kit_csp_nonces" => %{"style" => "n0nce", "script" => "s-nonce"}}
    {:cont, _socket} = CSP.on_mount(:default, %{}, session, %Phoenix.LiveView.Socket{})
    :ok
  end

  # `html` as its preview carries it.
  defp stamped(html),
    do: if(@stamps?, do: String.replace(html, "<style", ~s(<style nonce="n0nce")), else: html)

  describe "stamp_styles/1 without a page nonce" do
    test "leaves the HTML as it is" do
      html = "<style>a{}</style><p>x</p>"
      assert CSP.stamp_styles(html) == html
      assert CSP.stamp_styles("") == ""
    end
  end

  describe "stamp_styles/1 under a page nonce" do
    setup :put_nonce

    test "puts the style nonce, not the script's, on every <style>" do
      html = ~s(<style>a{}</style><p>x</p><style media="print">b{}</style>)

      assert CSP.stamp_styles(html) == stamped(html)
    end

    # A nonce on a script element would run it. No script means no stamp at all.
    test "leaves a message that holds a script wholly unstamped" do
      for html <- [
            "<style>a{}</style><script>x()</script>",
            "<SCRIPT src=x.js></SCRIPT><style></style>",
            ~s(<script x=<style src=//evil.example/a.js></script>)
          ] do
        assert CSP.stamp_styles(html) == html
      end
    end

    # Here it would land on another element's attributes, or break them.
    test "leaves text that only looks like a tag as it was" do
      for html <- [
            ~s(<a title="<style>">x</a>),
            "<!-- <style>a{}</style> -->",
            "<textarea><style></textarea>",
            ~s(<link z='">' title="<style href=//e/a.css>">)
          ] do
        assert CSP.stamp_styles(html) == html
      end
    end

    # A long e-mail must not exhaust the pattern's match limit, after which the
    # styles that follow would stay unstamped.
    test "reaches a <style> after megabytes of text" do
      html = "<style>" <> String.duplicate("a", 6_000_000) <> "</style><style>b{}</style>"

      assert String.ends_with?(CSP.stamp_styles(html), stamped("<style>b{}</style>"))
    end
  end
end
