defmodule PhoenixKitNewsletters.MigrationsVersionTest do
  @moduledoc """
  How the chain reads its installed version, through core's
  `PhoenixKit.Migrations.ModuleChain`: a missing table, each marker form, and a
  table without a marker. These are the answers the module's own reader gave
  before it moved to core, so an installed site reads the same version. What did
  change: a catalog that cannot be read raises, where the old reader said `0`.
  """
  use PhoenixKitNewsletters.DataCase, async: false

  alias PhoenixKit.Migrations.ModuleChain
  alias PhoenixKitNewsletters.Migrations, as: Chain
  alias PhoenixKitNewsletters.Test.Repo, as: VersionRepo

  @moduletag :integration

  @prefix "pk_mc_version_test"
  @table "phoenix_kit_newsletters_broadcasts"

  defmodule FailingRepo do
    def query(_sql, _params, _opts),
      do: {:error, %DBConnection.ConnectionError{message: "down"}}
  end

  setup do
    VersionRepo.query!("CREATE SCHEMA #{@prefix}")
    :ok
  end

  defp create_version_table(comment) do
    VersionRepo.query!("CREATE TABLE #{@prefix}.#{@table} (id integer)")

    if comment do
      VersionRepo.query!("COMMENT ON TABLE #{@prefix}.#{@table} IS '#{comment}'")
    end
  end

  test "a schema without the version table reads 0" do
    assert Chain.migrated_version_runtime(prefix: @prefix) == 0
    assert Chain.migrated_version_runtime(%{prefix: @prefix}) == 0
  end

  for {comment, expected} <- [
        {nil, 0},
        {"pknl_schema:3", 3},
        {"pknl_schema:0", 0},
        {"pknl_schema:-1", 0},
        {"pknl_schema:3 ", 0},
        {"3", 0},
        {"not a version", 0}
      ] do
    test "a version table commented #{inspect(comment)} reads #{expected}" do
      create_version_table(unquote(comment))
      assert Chain.migrated_version_runtime(prefix: @prefix) == unquote(expected)
    end
  end

  test "the test database's own install reads the current version" do
    assert Chain.migrated_version_runtime() == Chain.current_version()
  end

  test "an invalid prefix raises instead of reading 0" do
    assert_raise ArgumentError, fn -> Chain.migrated_version_runtime(prefix: "bad prefix") end
  end

  # `0` means "not installed", and the updater answers it with a migration.
  test "an unreadable catalog raises instead of reading 0" do
    repo = Application.get_env(:phoenix_kit, :repo)
    Application.put_env(:phoenix_kit, :repo, FailingRepo)
    on_exit(fn -> Application.put_env(:phoenix_kit, :repo, repo) end)

    assert_raise ModuleChain.UnreadableError, fn -> Chain.migrated_version_runtime() end
  end
end
