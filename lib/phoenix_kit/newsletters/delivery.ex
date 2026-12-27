defmodule PhoenixKit.Newsletters.Delivery do
  @moduledoc """
  Ecto schema for per-recipient delivery tracking.
  """

  use Ecto.Schema
  use PhoenixKit.SchemaPrefix
  import Ecto.Changeset
  import Ecto.Query

  @primary_key {:uuid, UUIDv7, autogenerate: true}

  # "blocked" = the send was correctly refused and no mail left: the recipient
  # is on the suppression list, stopped being a sendable recipient after the
  # audience was resolved, or core suppressed the message. Distinct from
  # "failed"/"bounced" so it never pollutes bounce metrics.
  @valid_statuses ["pending", "sent", "delivered", "opened", "bounced", "failed", "blocked"]

  # The only status meaning "no attempt has finished yet" — a delivery
  # still awaiting an Oban retry (DeliveryWorker.handle_failure/4's
  # non-terminal branch) is deliberately kept "pending" rather than
  # "failed", precisely so it keeps counting as incomplete here. Every
  # other status has a concluded attempt behind it. Broadcast finalization
  # (below) doesn't wait for delivered/opened webhooks once a message is
  # "sent" — but it does wait for every delivery's send attempt (including
  # retries) to actually conclude, otherwise a broadcast could finalize to
  # "sent" (and lose its "Cancel broadcast" button, gated on status ==
  # "sending") while a recipient's send is still queued to run.
  @non_terminal_statuses ["pending"]

  # How far a provider's events have taken a delivery. They arrive in any order
  # and more than once, so a later event may not walk a status back: a late
  # Delivery after an Open, or an Open on mail that has since bounced.
  @provider_progress %{"sent" => 1, "delivered" => 2, "opened" => 3, "bounced" => 4}

  # What the sweep records for a delivery whose job left no result. The mail may
  # have gone out (a node killed after the provider call, a result that could not
  # be written), so this text is also what keeps such a row out of a resend.
  @no_result_error "The delivery job ended without a result"

  # What the worker records when core cannot tell whether the provider took the
  # mail (`{:delivery_exception, _}`: its SMTP deadline expired, or the adapter
  # raised mid-send). Kept out of a resend for the same reason.
  @unknown_outcome_error "The provider stopped answering after the mail was handed over; it may have been sent"

  # `phoenix_kit_newsletters_deliveries` `character varying` column widths,
  # interpolated into `PhoenixKitNewsletters.Migrations`' V1 DDL — the single
  # source of truth so the migration chain and core's `ExpectedSchema`
  # manifest can never independently disagree on a number.
  @column_widths %{status: 20, message_id: 255}

  schema "phoenix_kit_newsletters_deliveries" do
    field(:status, :string, default: "pending")
    field(:sent_at, :utc_datetime)
    field(:delivered_at, :utc_datetime)
    field(:opened_at, :utc_datetime)
    field(:error, :string)
    field(:message_id, :string)
    field(:broadcast_uuid, UUIDv7)
    field(:user_uuid, UUIDv7)
    # Snapshot of the recipient's address, taken when the send is enqueued —
    # the only identifier a CRM-sourced delivery has, since most CRM
    # contacts have no core User row at all. Always set for a CRM-sourced
    # delivery; nil for a newsletters-list delivery (user.email covers it).
    field(:recipient_email, :string)
    # Bare soft reference to a CRM contact (no FK — newsletters must not
    # hard-depend on the CRM module being installed), set alongside
    # recipient_email for a CRM-sourced delivery. Mutually exclusive with
    # user_uuid — see validate_not_both_owners/1 — mirroring the V155 DB
    # CHECK, which is the actual guarantee (insert_all bypasses this
    # changeset).
    field(:crm_contact_uuid, UUIDv7)

    belongs_to(:broadcast, PhoenixKit.Newsletters.Broadcast,
      foreign_key: :broadcast_uuid,
      references: :uuid,
      define_field: false,
      type: UUIDv7
    )

    belongs_to(:user, PhoenixKit.Users.Auth.User,
      foreign_key: :user_uuid,
      references: :uuid,
      define_field: false,
      type: UUIDv7
    )

    timestamps(type: :utc_datetime)
  end

  def changeset(delivery, attrs) do
    delivery
    |> cast(attrs, [
      :broadcast_uuid,
      :user_uuid,
      :recipient_email,
      :crm_contact_uuid,
      :status,
      :sent_at,
      :delivered_at,
      :opened_at,
      :error,
      :message_id
    ])
    |> validate_required([:broadcast_uuid])
    |> validate_recipient()
    |> validate_not_both_owners()
    |> validate_inclusion(:status, @valid_statuses)
    |> unique_constraint(:message_id, name: :idx_newsletters_deliveries_message_id)
  end

  # A delivery must be addressable by at least one of the two recipient
  # identifiers that carry an actual address — a core User's email
  # (newsletters-list path) or a snapshotted email (CRM-list path).
  # `crm_contact_uuid` alone isn't an address by itself (mirrors the V155
  # DB CHECK, which deliberately excludes it from this clause too — see
  # V155's moduledoc). Neither present means nobody to send to.
  defp validate_recipient(changeset) do
    if get_field(changeset, :user_uuid) || get_field(changeset, :recipient_email) do
      changeset
    else
      add_error(changeset, :user_uuid, "either user_uuid or recipient_email is required")
    end
  end

  # A delivery is never claimed by both a core User and a CRM contact at
  # once — mirrors the V155 DB CHECK's mutual-exclusion clause.
  defp validate_not_both_owners(changeset) do
    if get_field(changeset, :user_uuid) && get_field(changeset, :crm_contact_uuid) do
      add_error(changeset, :crm_contact_uuid, "cannot be set together with user_uuid")
    else
      changeset
    end
  end

  def valid_statuses, do: @valid_statuses

  @doc false
  # The status a delivery should have after an event reports `status`.
  def next_status(current, status) do
    case @provider_progress do
      %{^current => from, ^status => to} when to < from -> current
      _progress -> status
    end
  end

  @doc """
  `character varying` column widths for `phoenix_kit_newsletters_deliveries`,
  keyed by field name.

  The single source of truth `PhoenixKitNewsletters.Migrations`' V1 DDL
  interpolates, so the migration chain and core's `ExpectedSchema` manifest
  can never independently disagree on a number.
  """
  @spec column_widths() :: %{atom() => pos_integer()}
  def column_widths, do: @column_widths

  @doc false
  # UUIDs of every broadcast that still has at least one delivery in a
  # non-terminal status — i.e. broadcasts that are NOT yet safe to
  # finalize, for Newsletters.repair_stuck_sending_broadcasts/0's batch
  # statement. Built from `@non_terminal_statuses` (not raw SQL), so it
  # automatically targets this schema's configured `@schema_prefix`.
  def non_terminal_broadcast_uuids_query do
    from(d in __MODULE__,
      where: d.status in ^@non_terminal_statuses,
      select: d.broadcast_uuid,
      distinct: true
    )
  end

  @doc false
  # The same definition for one broadcast, for a `not exists(...)` right after a
  # delivery's status transition (DeliveryWorker.maybe_finalize_broadcast/1).
  def non_terminal_for_broadcast_query(broadcast_uuid) do
    from(d in __MODULE__,
      where: d.broadcast_uuid == ^broadcast_uuid and d.status in ^@non_terminal_statuses,
      select: 1
    )
  end

  @doc false
  def no_result_error, do: @no_result_error

  @doc false
  def unknown_outcome_error, do: @unknown_outcome_error

  @doc false
  # The failed deliveries of one broadcast that can safely go out again, for
  # Broadcaster.resend_failed/1 and the count beside its button. A second copy
  # cannot be retracted, so a row only qualifies if nothing suggests a provider
  # took it: `sent_at` is proof it did, whatever a host's provider events have
  # written since, and the sweep's and the worker's unknown-outcome texts mean
  # nobody knows.
  def resendable_query(broadcast_uuid) do
    unknown = [@no_result_error, @unknown_outcome_error]

    from(d in __MODULE__,
      where: d.broadcast_uuid == ^broadcast_uuid and d.status == "failed",
      where: is_nil(d.sent_at),
      where: is_nil(d.error) or d.error not in ^unknown
    )
  end
end
