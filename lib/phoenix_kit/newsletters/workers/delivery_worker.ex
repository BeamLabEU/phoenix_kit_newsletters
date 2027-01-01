defmodule PhoenixKit.Newsletters.Workers.DeliveryWorker do
  @moduledoc """
  Oban worker for sending a single broadcast email to one recipient.

  ## Job Arguments

  - `delivery_uuid` - UUID of the Delivery record
  - `broadcast_uuid` - UUID of the Broadcast record

  ## Queue Configuration

  Add to your Oban config (core's installer does this for you):

      config :my_app, Oban,
        queues: [newsletters_delivery: 10]

  The queue name is fixed by this worker — a host that configures a queue
  under any other name runs no delivery jobs at all.

  Queue concurrency is the only ceiling this module leans on. Per-broadcast
  pacing is separate and lives in `PhoenixKit.Newsletters.Broadcaster`:
  `send_interval_seconds/1` derives an interval from the send profile's
  `rate_per_hour` / `rate_per_day` / `pause_seconds` and schedules job N that
  far out. There is no module-level rate-limit setting.
  """

  use Oban.Worker,
    queue: :newsletters_delivery,
    max_attempts: 3,
    unique: [
      period: :infinity,
      keys: [:delivery_uuid],
      # Written out, without `:suspended`: an Oban schema older than version 14 has
      # no such state, and a query that names it fails (`PhoenixKit.ObanSchema`).
      states: [:available, :scheduled, :executing, :retryable]
    ]

  require Logger

  import Ecto.Query

  alias PhoenixKit.Email.ProviderOptions
  alias PhoenixKit.Email.SendProfile
  alias PhoenixKit.Email.SendProfiles
  alias PhoenixKit.Mailer
  alias PhoenixKit.Modules.Storage
  alias PhoenixKit.Modules.Storage.Manager, as: StorageManager
  alias PhoenixKit.Newsletters
  alias PhoenixKit.Newsletters.AttachmentCache
  alias PhoenixKit.Newsletters.Broadcast
  alias PhoenixKit.Newsletters.CRMSource
  alias PhoenixKit.Newsletters.Delivery
  alias PhoenixKit.Newsletters.EmailVerification
  alias PhoenixKit.Newsletters.Layout
  alias PhoenixKit.Newsletters.Paths
  alias PhoenixKit.Newsletters.PreferenceToken
  alias PhoenixKit.Newsletters.RecipientLanguage
  alias PhoenixKit.Newsletters.Render
  alias PhoenixKit.Newsletters.UnsubscribeToken
  alias PhoenixKit.Newsletters.UserGroupSource
  alias PhoenixKit.Users.Auth.User
  alias PhoenixKit.Utils.Date, as: UtilsDate

  # Seconds before the second and third attempts. Oban's default backoff puts
  # about 36 seconds between the first attempt and the last, so a short provider
  # outage would fail everyone it reached, leaving an operator to resend them all.
  @retry_delays [300, 1_800]

  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}) do
    Enum.at(@retry_delays, attempt - 1, List.last(@retry_delays))
  end

  # A raise on the last attempt would otherwise leave the delivery "pending" with
  # no job behind it, and the broadcast could never finish. Earlier attempts need
  # nothing: the retry owns the row. Re-raised either way, so Oban records it.
  @impl Oban.Worker
  def perform(%Oban.Job{} = job) do
    deliver(job)
  catch
    kind, reason ->
      banner = Exception.format_banner(kind, reason, __STACKTRACE__)
      stacktrace = redact_stacktrace(__STACKTRACE__)
      masked_banner = EmailVerification.mask_addresses(banner)
      record_crash(job, {:crashed, masked_banner})

      # Oban logs and stores the raised reason too, beyond our own error writer.
      # Keep the original exception when it contains no address; otherwise only
      # the masked text may leave this worker.
      if masked_banner == banner do
        :erlang.raise(kind, reason, stacktrace)
      else
        reraise RuntimeError.exception(masked_banner), stacktrace
      end
  end

  # Argument lists can contain the whole email, including addresses and tokens.
  # Keep function arities and source locations for debugging, never those values.
  defp redact_stacktrace(stacktrace) do
    Enum.map(stacktrace, fn
      {module, function, args, location} when is_list(args) ->
        {module, function, length(args), location}

      frame ->
        frame
    end)
  end

  defp record_crash(%Oban.Job{attempt: attempt, max_attempts: max_attempts} = job, reason)
       when attempt >= max_attempts do
    %{"delivery_uuid" => delivery_uuid, "broadcast_uuid" => broadcast_uuid} = job.args
    record_permanent_failure(delivery_uuid, broadcast_uuid, reason)
  catch
    # What raised may be the database this needs. The original raise matters
    # more, so it goes on, and the sweep picks the delivery up.
    kind, reason ->
      Logger.error(
        "DeliveryWorker: could not record a crash: " <>
          masked({kind, Exception.format_banner(kind, reason)})
      )
  end

  defp record_crash(%Oban.Job{}, _reason), do: :ok

  defp deliver(%Oban.Job{
         args: %{"delivery_uuid" => delivery_uuid, "broadcast_uuid" => broadcast_uuid},
         attempt: attempt,
         max_attempts: max_attempts
       }) do
    with {:ok, delivery} <- get_delivery(delivery_uuid),
         {:ok, delivery} <- guard_unsent(delivery),
         # Re-read (get_broadcast/1 hits the DB, it does not trust the job
         # args) and re-check the broadcast's status HERE, inside the job:
         # the throttle schedules job N minutes or hours out, so "Cancel
         # broadcast" almost always lands while the queue is still full of
         # jobs that were enqueued when the broadcast was healthy. The
         # cancel writes only the broadcast row; this is the one place that
         # can stop the sends it was meant to stop.
         {:ok, broadcast} <- get_broadcast(broadcast_uuid),
         {:ok, broadcast} <- guard_broadcast_sendable(broadcast),
         {:ok, recipient} <- get_recipient(delivery, broadcast),
         # Before rendering: its signature is part of the message (see Render).
         profile = resolve_send_profile(broadcast),
         {unsubscribe_url, list_unsubscribe_url} = build_unsubscribe_url(recipient, broadcast),
         preferences_url = build_preferences_url(recipient, broadcast),
         {:ok, subject, html_body, text_body} <-
           render_email(broadcast, recipient, profile, unsubscribe_url, preferences_url),
         # Resolved as late as possible — right before the email is actually
         # built and sent, not earlier in the chain — so a job that fails an
         # earlier step (delivery/broadcast/recipient lookup, rendering)
         # never pays for a download it won't use. See resolve_attachments/1's
         # doc for the per-file skip behavior and the cross-job cache.
         attachments = resolve_attachments(broadcast),
         {:ok, _still_sendable} <- recheck_broadcast_sendable(broadcast_uuid),
         :ok <- guard_recipient_sendable(delivery, broadcast),
         {:ok, result} <-
           send_email(
             profile,
             %{broadcast | subject: subject},
             recipient,
             html_body,
             text_body,
             list_unsubscribe_url,
             attachments
           ) do
      record_accepted(delivery, result, broadcast_uuid)
      :ok
    else
      # A retry (Oban's own, or a re-enqueue) landing on a delivery that
      # already concluded — most plausibly the DB write landed but this same
      # job was retried anyway (a crash/restart racing the ack). Not a
      # failure: skip re-sending rather than emailing the recipient twice.
      {:error, {:already_sent, %Delivery{uuid: uuid, status: status}}} ->
        Logger.info(
          "DeliveryWorker: delivery #{uuid} is already \"#{status}\" — skipping duplicate send"
        )

        :ok

      # The operator cancelled (or the broadcast failed) after this job was
      # enqueued. Deliberately returns plain `:ok`, exactly like the
      # already-sent skip above: the job must neither retry nor be recorded
      # as a failure, and there is nothing here for Oban to report. The
      # delivery row is left untouched at "pending" — see
      # guard_broadcast_sendable/1 for why nothing is written.
      {:error, {:broadcast_not_sendable, %Broadcast{uuid: uuid, status: status}}} ->
        Logger.info(
          "DeliveryWorker: broadcast #{uuid} is \"#{status}\" — skipping delivery #{delivery_uuid}"
        )

        :ok

      {:error, reason} ->
        if permanent_failure?(reason) do
          # Permanent conditions — a blocklisted recipient, or a profile whose
          # integration is gone/unusable. Retrying cannot help, and neither is
          # a delivery that bounced: counting them would re-inflate
          # bounced_count on every later broadcast for the very addresses the
          # blocklist already caught once, corrupting the deliverability
          # metric the blocklist exists to protect. Cancel instead of burning
          # all 3 Oban attempts.
          Logger.warning(
            "DeliveryWorker: permanent failure for #{delivery_uuid}: #{masked(reason)}"
          )

          record_permanent_failure(delivery_uuid, broadcast_uuid, reason)
          {:cancel, masked(reason)}
        else
          Logger.error("DeliveryWorker: Failed delivery #{delivery_uuid}: #{masked(reason)}")
          handle_failure(delivery_uuid, broadcast_uuid, reason, attempt >= max_attempts)
          {:error, masked(reason)}
        end
    end
  end

  # A provider's error can quote the recipient or the credentials it refused, and
  # this text reaches the log, the delivery row and Oban's job errors. Core hides
  # both; the second pass keeps this module's own rule for what an address is.
  defp masked(reason),
    do: reason |> Mailer.describe_delivery_error() |> EmailVerification.mask_addresses()

  @doc false
  # The provider has the mail, so from here on the job must not fail or retry:
  # a retry sends it again. A write that does not land is logged, the job ends,
  # and the sweep settles the row. Not `defp` so the shapes core answers with can
  # be unit-tested directly, same rationale as `resolve_send_profile/1`.
  def record_accepted(delivery, result, broadcast_uuid) do
    case write_accepted(delivery, result, broadcast_uuid) do
      {:ok, _delivery} -> :ok
      {:error, reason} -> log_unrecorded(delivery, reason)
    end
  catch
    kind, reason -> log_unrecorded(delivery, Exception.format_banner(kind, reason))
  end

  defp log_unrecorded(delivery, reason) do
    Logger.error(
      "DeliveryWorker: delivery #{delivery.uuid} went out but could not be recorded: " <>
        masked(reason)
    )
  end

  # Core answers `{:ok, _}` for mail it did not hand to anyone, with a fixed id
  # (`"no-deliverable-recipients"`, `"dev-mailbox-suppressed"`). Nobody received
  # it, so it is not "sent", and the id is not a message's: `message_id` is
  # unique, so the second such delivery anywhere could not be written at all.
  defp write_accepted(delivery, %{suppressed: true, id: id}, broadcast_uuid) do
    update_delivery_result(
      delivery,
      "blocked",
      %{error: "suppressed: #{id}"},
      broadcast_uuid,
      nil
    )
  end

  defp write_accepted(delivery, result, broadcast_uuid) do
    attrs = %{sent_at: UtilsDate.utc_now(), message_id: extract_message_id(result)}

    case update_delivery_result(delivery, "sent", attrs, broadcast_uuid, :sent_count) do
      {:ok, _delivery} = written ->
        written

      # The id is what could not be stored: a provider reused one, or a receipt
      # parsed to the same text twice. The mail still went out, and losing the id
      # costs only status tracking.
      {:error, _changeset} ->
        attrs = %{attrs | message_id: nil}
        update_delivery_result(delivery, "sent", attrs, broadcast_uuid, :sent_count)
    end
  end

  # Idempotency guard: only a "pending" delivery may be sent, whatever got
  # perform/1 invoked again. Every other status has an attempt behind it, and
  # re-sending one would mail the recipient twice and walk its status back.
  defp guard_unsent(%Delivery{status: "pending"} = delivery), do: {:ok, delivery}
  defp guard_unsent(delivery), do: {:error, {:already_sent, delivery}}

  # The only broadcast status a delivery job may send under. Broadcaster
  # commits the flip to "sending" together with the jobs, so "sending" is the
  # only state a real job has ever run under; every other status ("draft",
  # "scheduled", "sent", "cancelled", "failed") means the send is over.
  #
  # This is an allow-list, and the direction matters. A deny-list naming
  # just "cancelled" and "failed" is equivalent TODAY and fails open: add a
  # "paused" or "suspended" status later, forget to list it, and the queue
  # sends anyway. The allow-list fails closed — the same oversight stalls a
  # send instead. For irreversible mass email that asymmetry decides it: a
  # stalled send is recoverable and an operator notices it, mail already
  # handed to a provider is neither.
  @sendable_broadcast_statuses ["sending"]

  # Nothing is written to the delivery row here, on purpose:
  #
  #   * "pending" is Delivery's only non-terminal status and it is already
  #     the truth — this delivery was never attempted and now never will
  #     be. Any terminal status would be a lie about work that did not
  #     happen.
  #   * "failed" specifically would bump :bounced_count through
  #     handle_failure/4 and count an operator's cancellation as a
  #     deliverability problem, and would clear the broadcast's last
  #     non-terminal delivery — the exact condition maybe_finalize_broadcast/1
  #     watches for. A broadcast could then finalize to "sent" while its
  #     queue is still draining.
  #   * A cancelled broadcast is not swept: maybe_finalize_broadcast/1 and
  #     repair_stuck_sending_broadcasts/0 both match `status == "sending"`
  #     only, so deliveries left "pending" under it sit inert rather than
  #     dragging it anywhere.
  #
  # It is also free: cancelling a 50k-recipient broadcast costs zero writes
  # instead of 50k UPDATEs. The broadcast's own "Cancelled" badge is what
  # tells the operator why those rows stopped.
  defp guard_broadcast_sendable(%Broadcast{status: status} = broadcast)
       when status not in @sendable_broadcast_statuses do
    {:error, {:broadcast_not_sendable, broadcast}}
  end

  defp guard_broadcast_sendable(%Broadcast{} = broadcast), do: {:ok, broadcast}

  # The SECOND read, and the reason it is worth an extra indexed lookup per
  # delivery: everything between the first guard and here — recipient lookup,
  # markdown rendering, and above all resolve_attachments/1, which downloads
  # files — can take seconds, and a cancel landing inside that window would
  # otherwise still send. This narrows the race to the provider call itself,
  # which nothing in a database can retract. Same error shape as the first
  # guard, so the skip clause in perform/1 handles both.
  defp recheck_broadcast_sendable(broadcast_uuid) do
    query = from(b in Broadcast, where: b.uuid == ^broadcast_uuid, select: [:uuid, :status])

    case repo().one(query) do
      nil -> {:error, :broadcast_not_found}
      broadcast -> guard_broadcast_sendable(broadcast)
    end
  end

  # A throttled broadcast can run for days after its audience was resolved, so
  # the question that picked this recipient is asked again, last thing before the
  # provider call, against the source's current state: an opt-out, a removal from
  # the list or role, a deactivation or a trashed contact stops the mail here, and
  # so does a role recipient whose address is no longer confirmed.
  # Blocked rather than left pending, so the broadcast still finishes, and with
  # no counter, because nothing bounced.
  defp guard_recipient_sendable(delivery, broadcast) do
    if recipient_sendable?(delivery, broadcast) do
      :ok
    else
      {:error, {:blocked, :no_longer_sendable}}
    end
  end

  defp recipient_sendable?(%Delivery{user_uuid: uuid}, broadcast) when is_binary(uuid) do
    broadcast |> Broadcast.role_uuids() |> UserGroupSource.sendable_recipient?(uuid)
  end

  defp recipient_sendable?(%Delivery{recipient_email: email}, %{crm_list_uuid: list_uuid})
       when is_binary(email) and is_binary(list_uuid) do
    CRMSource.sendable_recipient?(list_uuid, email)
  end

  defp recipient_sendable?(_delivery, _broadcast), do: false

  @doc false
  # Blocklisted recipient, a send profile whose integration is deleted or
  # misconfigured (the reasons `PhoenixKit.Mailer.deliver_via_integration/3`
  # documents), or a host with Swoosh's API client switched off. None improves on
  # retry, and none is a bounce.
  def permanent_failure?({:blocked, _reason}), do: true
  def permanent_failure?(:deleted), do: true
  def permanent_failure?(:not_configured), do: true
  def permanent_failure?(:unsupported_provider), do: true
  def permanent_failure?({:unsupported_provider, _}), do: true
  def permanent_failure?({:incomplete_credentials, _}), do: true
  def permanent_failure?({:invalid_smtp_port, _}), do: true
  def permanent_failure?({:invalid_security, _}), do: true
  def permanent_failure?({:invalid_verify_cert, _}), do: true
  def permanent_failure?({:invalid_auth, _}), do: true
  def permanent_failure?({:invalid_timeout, _}), do: true
  def permanent_failure?(:invalid_ca_cert), do: true
  def permanent_failure?(:no_ca_store), do: true
  def permanent_failure?({:smtp_endpoint_refused, _}), do: true
  def permanent_failure?(:swoosh_api_client_disabled), do: true
  # The row went away under the job, which is what deleting a user does.
  def permanent_failure?(:delivery_not_found), do: true
  # Not a refusal: core handed the mail over and lost the answer (its SMTP
  # deadline expired, or the adapter raised mid-send), so the provider may have
  # it. A retry risks a second copy, and it is no bounce either.
  def permanent_failure?({:delivery_exception, _}), do: true
  def permanent_failure?(_), do: false

  @doc false
  # Whether any job of this broadcast can still run. Through `Oban.Repo`, which
  # knows the prefix the host keeps Oban's table under. Asked as "not finished",
  # so a suspended job counts without being named: an Oban schema older than
  # version 14 has no such state and fails the query, and the sweep with it.
  def jobs_remaining?(broadcast_uuid) do
    worker = Oban.Worker.to_string(__MODULE__)

    Oban.Repo.exists?(
      Oban.config(),
      from(j in Oban.Job,
        where: j.worker == ^worker and j.state not in ["completed", "discarded", "cancelled"],
        where: fragment("?->>'broadcast_uuid' = ?", j.args, ^broadcast_uuid)
      )
    )
  end

  defp record_permanent_failure(delivery_uuid, broadcast_uuid, reason) do
    status = if match?({:blocked, _}, reason), do: "blocked", else: "failed"

    case get_delivery(delivery_uuid) do
      {:ok, %Delivery{status: "pending"} = delivery} ->
        # Deliberately passes no counter_field — neither :sent_count nor
        # :bounced_count is touched, so a blocklisted/misconfigured
        # recipient never re-inflates the bounce-rate metric. It still
        # goes through update_delivery_result/5 (not a bare status write)
        # so the broadcast-finalize check runs: a broadcast whose very
        # last delivery lands here must still be able to flip to "sent".
        update_delivery_result(
          delivery,
          status,
          %{error: error_text(reason)},
          broadcast_uuid,
          nil
        )

      _ ->
        :ok
    end
  end

  # The fixed text keeps a send that may have gone out away from a resend
  # (`Delivery.resendable_query/1`).
  defp error_text({:delivery_exception, _}), do: Delivery.unknown_outcome_error()
  defp error_text(reason), do: masked(reason)

  defp get_delivery(uuid) do
    case repo().get(Delivery, uuid) do
      nil -> {:error, :delivery_not_found}
      delivery -> {:ok, delivery}
    end
  end

  defp get_broadcast(uuid) do
    {:ok, Newsletters.get_broadcast!(uuid)}
  rescue
    Ecto.NoResultsError -> {:error, :broadcast_not_found}
  end

  # The struct's `email` becomes the address the mail goes to, which for a
  # managed organization is not its login. `nil` when there is none:
  # guard_recipient_sendable/2 stops such a delivery before anything is sent.
  defp get_user(user_uuid) do
    case repo().get(User, user_uuid) do
      nil -> {:error, {:blocked, :recipient_gone}}
      user -> {:ok, %{user | email: UserGroupSource.delivery_address(user)}}
    end
  end

  # The recipient is either a core User (user_group broadcast) or a plain
  # map standing in for one (crm_list broadcast — no core User exists for
  # most CRM contacts). Both shapes answer `.email`/`.username`/`.uuid`,
  # so render_email/2 and send_email/4 below don't need to know which
  # kind they got.
  defp get_recipient(%Delivery{user_uuid: user_uuid}, _broadcast)
       when is_binary(user_uuid) and user_uuid != "" do
    get_user(user_uuid)
  end

  defp get_recipient(%Delivery{recipient_email: email}, broadcast)
       when is_binary(email) and email != "" do
    {:ok, crm_recipient(email, broadcast)}
  end

  defp get_recipient(%Delivery{}, _broadcast), do: {:error, {:blocked, :recipient_gone}}

  # One lookup of the membership, for the links, the language and `{{name}}`, which
  # this job needs once each and a large list needs per recipient. Resolved by the
  # delivery's snapshotted email, so `contact_uuid` is the real member of THIS list
  # receiving THIS email, not a directory-wide match on a same-email contact under
  # the "always create new contact" import policy (§4.3). No membership any more
  # means no links, and guard_recipient_sendable/2 stops the send anyway.
  defp crm_recipient(email, broadcast) do
    details = CRMSource.recipient_details(broadcast.crm_list_uuid, email)

    %{
      uuid: nil,
      username: nil,
      email: email,
      contact_uuid: details[:contact_uuid],
      name: details[:name],
      language: details[:language]
    }
  end

  @doc false
  # Everything in the reader's language: the layout's translation, its
  # subject pattern and core's chrome (see Render's moduledoc). The text
  # part is never wrapped. `profile` is the one the mail goes out through, or
  # `nil`, and gives the signature. Not `defp` so a test can see what a send
  # through a profile renders without a real provider behind it.
  def render_email(broadcast, recipient, profile, unsubscribe_url, preferences_url) do
    variables = build_variables(recipient, unsubscribe_url, preferences_url)
    locale = RecipientLanguage.for_recipient(recipient, broadcast)
    layout = load_layout(broadcast)
    {signature_html, signature_text} = signatures(profile)

    subject = Render.subject(broadcast.subject, layout, locale, variables)

    html =
      compose_html(broadcast.html_body || "", layout, variables,
        locale: locale,
        subject: subject,
        signature: signature_html
      )

    text =
      Render.text(broadcast.text_body, Map.put(variables, "subject", subject),
        locale: locale,
        signature: signature_text
      )

    {:ok, subject, html, text}
  end

  defp signatures(%SendProfile{signature_html: html, signature_text: text}), do: {html, text}
  defp signatures(nil), do: {nil, nil}

  @doc false
  # Layout first, variables second — the layout carries its own variables
  # (an {{unsubscribe_url}} footer link being the load-bearing one), and
  # substituting before wrapping left every layout-side tag as a literal in
  # the sent email. The body's own tags still resolve identically: they're
  # part of the wrapped whole. `layout` is a Layout, a layout's HTML, or nil
  # (core's standard layout). Public (@doc false) so the ordering is
  # unit-testable — same rationale as `extract_message_id/1` below.
  def compose_html(body_html, layout, variables, opts \\ []),
    do: Render.html(body_html, layout, variables, opts)

  defp build_variables(recipient, unsubscribe_url, preferences_url) do
    Render.site_variables()
    |> Map.merge(%{
      "name" => recipient_name(recipient),
      "email" => recipient.email,
      "unsubscribe_url" => unsubscribe_url
    })
    |> maybe_put_preferences_url(preferences_url)
  end

  defp recipient_name(%User{} = user), do: User.display_name(user)
  defp recipient_name(%{name: name, email: email}), do: name || email

  # An unresolved preferences_url ("" — legacy recipient, or no CRM match
  # left by send time) must NOT substitute to an empty string: dropped
  # into `<a href="{{preferences_url}}">`, that silently produces a link
  # to the site root instead of no link at all. Omitting the key entirely
  # leaves the literal `{{preferences_url}}` in the rendered email instead
  # — visibly wrong, which is exactly the point for a template author to
  # notice and fix, rather than a quietly-broken link nobody catches.
  defp maybe_put_preferences_url(variables, ""), do: variables
  defp maybe_put_preferences_url(variables, url), do: Map.put(variables, "preferences_url", url)

  # user_group recipient: a real core User, no CRM contact required. Its token
  # carries only `user_uuid`, under a salt of its own (see UnsubscribeToken), so
  # this claim can never be mistaken for the crm_list flavor's.
  defp build_unsubscribe_url(%{uuid: uuid}, %Broadcast{source_type: "user_group"})
       when is_binary(uuid) do
    unsubscribe_urls(UnsubscribeToken.sign_role(uuid))
  end

  # crm_list recipient: no core User exists, so the token carries
  # contact_uuid/crm_list_uuid instead. No member (contact/list gone since send
  # time) means no personalized link rather than a broken one.
  defp build_unsubscribe_url(%{contact_uuid: contact_uuid}, %{crm_list_uuid: crm_list_uuid})
       when is_binary(contact_uuid) and is_binary(crm_list_uuid) do
    unsubscribe_urls(UnsubscribeToken.sign_list(contact_uuid, crm_list_uuid))
  end

  defp build_unsubscribe_url(_recipient, _broadcast), do: {"", nil}

  # Two URLs share one signed token: the interactive landing page (email body link,
  # behind the host's normal CSRF-protected :browser pipeline) and the dedicated
  # one-click endpoint (List-Unsubscribe headers, CSRF-exempt by design — see
  # Web.Routes). They must differ because a mail client's cold POST can never carry
  # a CSRF token.
  defp unsubscribe_urls(token) do
    {Paths.unsubscribe_url(token), Paths.one_click_unsubscribe_url(token)}
  end

  # Preference-center link (spec §7) — only for crm_list recipients today
  # (a user_group recipient has no CRM contact by default, so nothing to
  # link a preferences page to).
  defp build_preferences_url(%{contact_uuid: contact_uuid}, _broadcast)
       when is_binary(contact_uuid) do
    contact_uuid |> PreferenceToken.sign() |> Paths.preferences_url()
  end

  defp build_preferences_url(_recipient, _broadcast), do: ""

  # The broadcast's layout, or nil when it has none or the row is gone.
  # Status is not checked: archiving a layout takes it out of the editor's
  # picker, it does not change how a broadcast already using it looks.
  defp load_layout(%{template_uuid: nil}), do: nil
  defp load_layout(%{template_uuid: uuid}), do: repo().get(Layout, uuid)

  @doc false
  # What `{:ok, result}` looks like depends on the Swoosh adapter behind
  # the resolved integration: the API adapters (AmazonSES, Brevo) return a
  # map with `:id`, but `Swoosh.Adapters.SMTP` returns the raw server
  # receipt STRING — e.g. `"2.0.0 OK: queued as <abc@host>\r\n"`. This used
  # to be `Map.get(result, :id)`, which raised `BadMapError` on that string
  # AFTER the SMTP server had already accepted the message — so Oban
  # retried the whole job and the recipient got the same email up to
  # max_attempts times, while the delivery row stayed `pending` forever
  # (and with no message_id captured, provider status events could never
  # be matched back). This function must NEVER raise: a send that reached
  # the provider is a success, and the worst acceptable outcome for an
  # unrecognized receipt shape is a nil message_id (status tracking
  # degrades; re-sending does not happen).
  # Not `defp` so the receipt shapes can be unit-tested directly — same
  # rationale as `resolve_send_profile/1` above.
  def extract_message_id(result) when is_map(result), do: Map.get(result, :id)

  # Receipt formats by MTA — AFTER gen_smtp's own stripping: the client
  # removes the leading "250 " before returning the receipt
  # (gen_smtp_client: `{ok, <<"250 ", Receipt/binary>>} -> Receipt`), so
  # what reaches this function is e.g. Postfix "2.0.0 Ok: queued as <id>",
  # Exim "OK id=<id>", Amazon SES "Ok <MessageID>\r\n" — never a leading
  # "250 ". The previous SES pattern was anchored on ^250 and therefore
  # never matched a real receipt (SES-over-SMTP ids were silently lost).
  # Tried in that order; anything else degrades to nil.
  def extract_message_id(result) when is_binary(result) do
    Enum.find_value(
      [
        ~r/queued as\s+<?([^>\s\r\n]+)>?/i,
        ~r/\bid=<?([^>\s\r\n]+)>?/i,
        ~r/^(?:[\d.]+\s+)?Ok:?\s+<?([^>\s\r\n]+)>?\s*$/im
      ],
      &run_receipt(&1, result)
    )
  end

  def extract_message_id(_result), do: nil

  defp run_receipt(regex, receipt) do
    case Regex.run(regex, receipt) do
      [_, id] -> id
      _ -> nil
    end
  end

  # Always on this process, never through the emails package's queue
  # (`skip_queue: true` below). This job already paces and retries the send, the
  # delivery needs the provider's own message id for status events, not a queue
  # reference, and the queue re-sends through the default integration, which
  # would take the mail off the send profile chosen for it. `profile` is
  # `resolve_send_profile/1`'s answer, read once per job before rendering.
  defp send_email(
         nil,
         broadcast,
         recipient,
         html_body,
         text_body,
         list_unsubscribe_url,
         attachments
       ) do
    send_email_legacy(
      broadcast,
      recipient,
      html_body,
      text_body,
      list_unsubscribe_url,
      attachments
    )
  end

  defp send_email(
         %SendProfile{} = profile,
         broadcast,
         recipient,
         html_body,
         text_body,
         list_unsubscribe_url,
         attachments
       ) do
    profile
    |> build_profile_email(broadcast, recipient, html_body, text_body)
    |> maybe_put_list_unsubscribe_headers(broadcast, list_unsubscribe_url)
    |> maybe_put_attachments(attachments)
    |> Mailer.deliver_via_integration(profile.integration_uuid, skip_queue: true)
  end

  @doc false
  # Resolves every attachment file uuid on the broadcast to a
  # `%Swoosh.Attachment{}` — both send paths (profile-routed and legacy)
  # share this single result instead of each independently re-resolving.
  # A file that can't be read (deleted row, missing "original" variant,
  # object unreachable on every configured bucket) is logged and dropped
  # rather than failing the whole send: a broadcast with 9 good
  # attachments and 1 broken one must still reach every recipient with
  # the 9. `fetch_fun` is the actual-download seam (see
  # `build_attachment/2`) — overridable so a test can prove the
  # cross-job `AttachmentCache` actually prevents a second real fetch,
  # without needing two genuinely separate Storage round trips to assert
  # on. Not `defp` so the skip behavior is unit-testable directly — same
  # rationale as `resolve_send_profile/1`.
  def resolve_attachments(broadcast, fetch_fun \\ &fetch_and_build_attachment/1)

  def resolve_attachments(%Broadcast{attachments: uuids}, fetch_fun)
      when is_list(uuids) and uuids != [] do
    uuids
    |> Enum.map(&build_attachment(&1, fetch_fun))
    |> Enum.flat_map(fn
      {:ok, attachment} ->
        [attachment]

      {:error, reason, file_uuid} ->
        Logger.warning(
          "DeliveryWorker: skipping unreadable attachment #{file_uuid}: #{inspect(reason)}"
        )

        []
    end)
  end

  def resolve_attachments(%Broadcast{}, _fetch_fun), do: []

  @doc false
  # Cache-first lookup for a single attachment; `fetch_fun` runs only on a
  # cache miss and its result is cached before returning. An unreadable
  # file is deliberately NOT cached — the negative result is cheap to
  # re-derive and a file re-uploaded mid-broadcast should start working
  # again immediately. Not `defp` — same testability rationale as
  # `resolve_attachments/2`.
  def build_attachment(file_uuid, fetch_fun \\ &fetch_and_build_attachment/1) do
    case AttachmentCache.fetch(file_uuid) do
      {:ok, attachment} ->
        {:ok, attachment}

      :miss ->
        case fetch_fun.(file_uuid) do
          {:ok, attachment} -> {:ok, AttachmentCache.put(file_uuid, attachment)}
          error -> error
        end
    end
  end

  @doc false
  # The actual, uncached download: file/instance lookup, a temp-path
  # download via StorageManager.retrieve_file/2 (transparently local-disk
  # or a remote bucket), and read into memory as a `%Swoosh.Attachment{
  # data: binary}` — not a `path:` reference. Kept as `data:` rather than
  # switching to `path:` + deferred cleanup: all three adapters this
  # package sends through (SMTP, AmazonSES, Brevo) read attachment bytes
  # synchronously before their own network call returns, so `path:` would
  # be safe for a SINGLE send — but a cached entry here is read by MANY
  # later jobs over its TTL, including concurrently, and a shared temp
  # file would need its own reference-counted or reaper-based cleanup to
  # avoid either leaking or deleting out from under a concurrent reader.
  # An immutable in-memory binary sidesteps that entirely. Not `defp` —
  # it's the default `fetch_fun` for `resolve_attachments/2` and
  # `build_attachment/2`, and tests inject a counting wrapper around it
  # to prove the cache actually short-circuits a second call.
  def fetch_and_build_attachment(file_uuid) do
    case Storage.get_file(file_uuid) do
      nil -> {:error, :file_not_found, file_uuid}
      file -> fetch_and_build_attachment(file, file_uuid)
    end
  end

  defp fetch_and_build_attachment(file, file_uuid) do
    case Storage.get_file_instance_by_name(file_uuid, "original") do
      nil -> {:error, :instance_not_found, file_uuid}
      instance -> download_and_read_attachment(file, instance, file_uuid)
    end
  end

  defp download_and_read_attachment(file, instance, file_uuid) do
    temp_path = attachment_temp_path(instance.uuid)

    result =
      with {:ok, _} <-
             StorageManager.retrieve_file(instance.file_name, destination_path: temp_path),
           {:ok, data} <- File.read(temp_path) do
        {:ok,
         Swoosh.Attachment.new({:data, data},
           filename: file.original_file_name,
           content_type: instance.mime_type,
           type: :attachment
         )}
      else
        {:error, reason} -> {:error, reason, file_uuid}
      end

    # Best-effort cleanup regardless of which branch above ran — a failed
    # File.read after a successful retrieve would otherwise leak the temp
    # file; a failed retrieve never created one, so this is a harmless no-op.
    File.rm(temp_path)

    result
  end

  defp attachment_temp_path(instance_uuid) do
    # Matches core StorageManager's own generate_temp_path/0 collision
    # avoidance (crypto-random bytes, not :rand.uniform/1's small integer
    # range) — two jobs racing to build the same instance_uuid's temp path
    # at the same moment must not collide.
    random_suffix = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)

    Path.join(
      System.tmp_dir!(),
      "phoenix_kit_newsletters_attach_#{instance_uuid}_#{random_suffix}"
    )
  end

  defp maybe_put_attachments(email, []), do: email

  defp maybe_put_attachments(email, attachments) do
    Enum.reduce(attachments, email, &Swoosh.Email.attachment(&2, &1))
  end

  @doc false
  # Resolution order: the broadcast's own send_profile_uuid, falling back
  # to the service-wide default profile, falling back to nil (the legacy
  # single-Mailer path below). Not `defp` so it can be unit-tested
  # directly — mirrors core `PhoenixKit.Mailer.swoosh_config_for/1`'s
  # rationale (`@doc false` because it's an internal seam, not public API).
  def resolve_send_profile(%Broadcast{send_profile_uuid: uuid})
      when is_binary(uuid) and uuid != "" do
    case SendProfiles.get_send_profile(uuid) do
      %SendProfile{enabled: true} = profile ->
        profile

      # A disabled (or deleted) pinned profile must NOT send. `enabled` is an
      # operator kill-switch — e.g. the profile's from_email got blacklisted by
      # a provider and sending from it must stop NOW, without deleting the
      # profile. Fall through to the default profile, then to the legacy
      # mailer; never silently send from a sender the operator switched off.
      _disabled_or_missing ->
        SendProfiles.get_default_send_profile()
    end
  end

  def resolve_send_profile(%Broadcast{}) do
    SendProfiles.get_default_send_profile()
  end

  # No profile resolved — unchanged from the original single-Mailer
  # behavior, so existing user-list broadcasts keep sending identically.
  defp send_email_legacy(
         broadcast,
         recipient,
         html_body,
         text_body,
         list_unsubscribe_url,
         attachments
       ) do
    from_email = PhoenixKit.Settings.get_setting("from_email", "noreply@example.com")
    from_name = PhoenixKit.Settings.get_setting("from_name", "Newsletter")

    Swoosh.Email.new()
    |> Swoosh.Email.to(recipient.email)
    |> Swoosh.Email.from({from_name, from_email})
    |> Swoosh.Email.subject(broadcast.subject)
    |> Swoosh.Email.html_body(html_body)
    |> Swoosh.Email.text_body(text_body)
    |> maybe_put_list_unsubscribe_headers(broadcast, list_unsubscribe_url)
    |> maybe_put_attachments(attachments)
    |> Mailer.deliver_email(skip_queue: true)
  end

  @doc false
  # RFC 8058 — for both broadcast flavors, whenever a personalized
  # one-click link actually resolved. `url` is the dedicated one-click
  # endpoint (Web.Routes' CSRF-exempt pipeline), NOT the interactive
  # landing-page URL used in the email body — a mail client's cold POST
  # can never carry a CSRF token, so it must target a different route.
  # Not `defp` so it can be unit-tested directly without needing a real
  # CRM-resolved url — same rationale as
  # `resolve_send_profile/1`/`build_profile_email/5` above.
  def maybe_put_list_unsubscribe_headers(email, %Broadcast{}, url)
      when is_binary(url) and url != "" do
    email
    |> Swoosh.Email.header("List-Unsubscribe", "<#{url}>")
    |> Swoosh.Email.header("List-Unsubscribe-Post", "List-Unsubscribe=One-Click")
  end

  def maybe_put_list_unsubscribe_headers(email, _broadcast, _url), do: email

  @doc false
  # Builds the Swoosh.Email for a profile-routed send: identity
  # (from name/email, falling back to the legacy settings), reply-to and
  # provider options. The bodies arrive finished: the profile's signature is
  # already in them, where `render_email/5` put it. Not `defp` so
  # it can be unit-tested directly without triggering real delivery —
  # same rationale as `resolve_send_profile/1` above. Actual delivery
  # via the resolved integration (SES/SMTP/Brevo) is exercised live in
  # D5 against real credentials: `deliver_via_integration/3` resolves a
  # real Swoosh adapter from the integration's stored provider, so
  # there's no Swoosh.Adapters.Test seam for that leg.
  def build_profile_email(profile, broadcast, recipient, html_body, text_body) do
    from_name = profile.from_name || PhoenixKit.Settings.get_setting("from_name", "Newsletter")

    from_email =
      profile.from_email || PhoenixKit.Settings.get_setting("from_email", "noreply@example.com")

    Swoosh.Email.new()
    |> Swoosh.Email.to(recipient.email)
    |> Swoosh.Email.from({from_name, from_email})
    |> Swoosh.Email.subject(broadcast.subject)
    |> Swoosh.Email.html_body(html_body)
    |> Swoosh.Email.text_body(text_body)
    |> maybe_reply_to(profile.reply_to)
    |> put_provider_options(profile)
  end

  # The profile's provider-specific settings (SES configuration set, Brevo
  # sender ID/tags) only reach the provider through the email's
  # provider_options — until this existed, `advanced` was written by the
  # form and then read by nobody.
  defp put_provider_options(email, profile) do
    profile.provider_kind
    |> ProviderOptions.to_provider_options(profile.advanced)
    |> Enum.reduce(email, fn {key, value}, acc ->
      Swoosh.Email.put_provider_option(acc, key, value)
    end)
  end

  defp maybe_reply_to(email, reply_to) when is_binary(reply_to) and reply_to != "" do
    Swoosh.Email.reply_to(email, reply_to)
  end

  defp maybe_reply_to(email, _reply_to), do: email

  @doc false
  # `terminal?` is `attempt >= max_attempts` from the current Oban.Job —
  # only counted as a bounce once Oban has genuinely given up. An
  # intermediate transient failure that a later retry recovers from was
  # never actually a lost delivery; counting it here would inflate
  # bounced_count with no way to correct it afterward (a later successful
  # retry only ever increments sent_count, never touches bounced_count).
  # Not `defp` so it can be unit-tested directly — same rationale as
  # `resolve_send_profile/1` above.
  #
  # `{:not_sent, _}` is no bounce even then: something crashed around the send
  # before any provider saw the mail (core used to let that raise, which
  # `record_crash/2` records without a counter too).
  def handle_failure(delivery_uuid, broadcast_uuid, reason, true) do
    counter = if match?({:not_sent, _}, reason), do: nil, else: :bounced_count

    case get_delivery(delivery_uuid) do
      {:ok, delivery} ->
        update_delivery_result(
          delivery,
          "failed",
          %{error: masked(reason)},
          broadcast_uuid,
          counter
        )

      _ ->
        :ok
    end
  end

  # Still-retryable: Oban has already scheduled another attempt, so this
  # delivery isn't actually done. Records the error for admin visibility
  # but deliberately does NOT advance `status` away from "pending" — the
  # only status Delivery.non_terminal_broadcast_uuids_query/0 treats as
  # incomplete. Writing "failed" here (as a prior version of this
  # function did unconditionally) would let a single transient failure on
  # a broadcast's last outstanding delivery finalize it to "sent" —
  # dropping the "Cancel broadcast" button (gated on status == "sending")
  # — while a send attempt is still queued to run.
  def handle_failure(delivery_uuid, _broadcast_uuid, reason, false) do
    case get_delivery(delivery_uuid) do
      {:ok, delivery} ->
        Newsletters.update_delivery_status(delivery, delivery.status, %{error: masked(reason)})

      _ ->
        :ok
    end

    :ok
  end

  @doc false
  # Commits a delivery-status transition, its paired broadcast-counter
  # increment, and the broadcast-finalize check in a single DB
  # transaction. Previously the status write and counter increment were
  # two independent repo calls: a crash between them (e.g. the BEAM going
  # down right after the status write lands but before the counter write)
  # permanently undercounts, since a retry's guard_unsent/1 sees the
  # delivery already in its target status and skips re-counting.
  # `counter_field` may be `nil` to skip the counter write (e.g. a
  # non-terminal failure, or a permanent failure that must not touch
  # :bounced_count — see record_permanent_failure/3) — the finalize check
  # always runs regardless, since a blocked/permanently-failed delivery is
  # still one fewer delivery standing between the broadcast and "sent".
  # Exposed (non-`defp`) for direct testing — same rationale as
  # resolve_send_profile/1 et al above.
  def update_delivery_result(delivery, status, attrs, broadcast_uuid, counter_field) do
    repo().transaction(fn ->
      case Newsletters.update_delivery_status(delivery, status, attrs) do
        {:ok, updated} ->
          maybe_bump_counter(broadcast_uuid, counter_field)
          maybe_finalize_broadcast(broadcast_uuid)
          updated

        {:error, changeset} ->
          repo().rollback(changeset)
      end
    end)
  end

  defp maybe_bump_counter(_broadcast_uuid, nil), do: :ok

  defp maybe_bump_counter(broadcast_uuid, counter_field) do
    # 0 rows is a real case (a broadcast_uuid that no longer resolves to a
    # row, e.g. deleted concurrently) — silently no-op rather than crash,
    # matching this write's behavior before finalize was split out of it.
    Broadcast
    |> where([b], b.uuid == ^broadcast_uuid)
    |> repo().update_all(inc: [{counter_field, 1}])

    :ok
  end

  # Every delivery has left Delivery's only non-terminal status while the
  # broadcast is still "sending": flip to "sent" in one statement — no separate
  # exists?/count round trip to race against a concurrent transition. The
  # `status == "sending"` guard makes this race-safe when two workers finish
  # within the same window: both may see coverage satisfied after their own
  # transition, but only the first UPDATE to commit matches the WHERE clause.
  #
  # Asks about this broadcast alone, and stops at its first pending delivery.
  # This runs once per delivery under the broadcast's row lock, so scanning every
  # pending row in the table here would make a send quadratic in its audience.
  defp maybe_finalize_broadcast(broadcast_uuid) do
    pending = Delivery.non_terminal_for_broadcast_query(broadcast_uuid)

    Broadcast
    |> where([b], b.uuid == ^broadcast_uuid and b.status == "sending")
    |> where([b], not exists(pending))
    |> repo().update_all(set: [status: "sent"])

    :ok
  end

  defp repo, do: PhoenixKit.RepoHelper.repo()
end
