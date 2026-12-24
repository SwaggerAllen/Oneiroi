defmodule Oneiroi.Kvasir.Receipts do
  @moduledoc """
  The receipts feed (db-access-consent §7, kvasir#11, #12): resident-visible,
  append-only, write-ahead, fail-closed, and content-free by schema.

  A receipt is ids, a digest-free enum set and an instant: the receipt's
  kind, its phase (an intent before the act, an outcome once it
  settles), the outcome, the refusal's reason (a `kvasir_*` kind), the
  destruction's cause, the return form and the writer (custody, gate or
  mailbox). `write/2` refuses any field outside that list and any value
  outside its enum or format, the database's CHECKs say the same, and
  the table refuses every UPDATE: a write path that cannot carry content
  even when its writer is compromised (T-C6, T-A2).

  The one text the feed shows, the request's canonical form, is not
  written here at all. `feed/1` renders it at read from the submission's
  signed canonical bytes, after checking the signature against the
  credential registry again; a rendering that does not verify is shown
  as the fault it is (§7's rendering rule, T-A2). An intent with no
  outcome after `@dangling` seconds is shown as dangling (§7).
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  require Logger

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kvasir.Credentials
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Errors
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @kinds ~w(request prefetch consent_set grant denial destruction authorization release
            acceptance revocation emergency denied repeat)
  @phases ~w(intent outcome)
  @outcomes ~w(validated refused completed failed revoked_in_flight released_before_revocation)
  @causes ~w(refused expired revoked consumed key_lost failed)
  @forms ~w(boolean span full)
  @actors ~w(custody gate mailbox machinery)
  @fields [
    :submission_id,
    :buffer_id,
    :kind,
    :phase,
    :outcome,
    :reason,
    :cause,
    :form,
    :actor,
    :intent_id
  ]
  @dangling 600
  # Named as an atom: the renderer reads these receipts, and a module
  # reference both ways would be a cycle.
  @render :"Elixir.Oneiroi.Kvasir.ReceiptsRender"

  @doc "The writer custody uses; a test hands `submit/2` another to make the feed unwritable."
  @callback write(String.t(), map()) :: {:ok, String.t()} | {:error, Error.t()}

  @doc """
  Writes one receipt for `resident_id`, committed before it returns: its
  id, or the refusal. A field or value outside the schema is
  `kvasir_receipt_content`, and that refusal is itself receipted as a
  denied attempt when the write named a submission.
  """
  @spec write(String.t(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def write(resident_id, attrs),
    do: Independence.within(:custody, fn -> do_write(resident_id, attrs) end)

  defp do_write(resident_id, attrs) do
    case row(attrs) do
      {:ok, row} ->
        insert(resident_id, row)

      :content ->
        _ = denied(resident_id, attrs)
        {:error, Error.new(:kvasir_receipt_content, :kvasir_receipts_write)}
    end
  end

  @doc """
  The resident's feed, oldest first: each receipt with, for a request
  receipt, the canonical form rendered from the signed bytes and
  verified, and for an intent, whether it is still open or dangling.
  """
  @spec feed(String.t()) :: [map()]
  def feed(resident_id), do: Independence.as(:gate, fn -> do_feed(resident_id) end)

  defp do_feed(resident_id) do
    now = Clock.now()

    {rows, submissions} =
      Scope.resident(resident_id, fn ->
        rows =
          Repo.all(
            from(r in "kvasir_receipt",
              where: ^tenant(),
              # A tie at one instant breaks by the kind's place in the
              # lifecycle (@kinds), so the feed reads the same every time.
              order_by: [
                asc: r.at,
                asc: r.phase,
                asc:
                  fragment(
                    "array_position(?, ?)",
                    type(^@kinds, {:array, :string}),
                    r.receipt_kind
                  )
              ],
              select: %{
                id: type(r.id, :binary_id),
                submission_id: type(r.submission_id, :binary_id),
                buffer_id: r.buffer_id,
                kind: r.receipt_kind,
                phase: r.phase,
                outcome: r.outcome,
                reason: r.reason_kind,
                cause: r.cause,
                form: r.form,
                actor: r.actor,
                intent_id: type(r.intent_id, :binary_id),
                at: type(r.at, :utc_datetime_usec)
              }
            )
          )

        ids = rows |> Enum.map(& &1.submission_id) |> Enum.uniq() |> Enum.map(&dump/1)

        submissions =
          Repo.all(
            from(s in "kvasir_submission",
              where: s.id in ^ids,
              select: {type(s.id, :binary_id), s.credential_id, s.canonical, s.signature}
            )
          )

        {rows, submissions}
      end)

    rendered =
      Map.new(submissions, fn {id, cred, bytes, sig} -> {id, render(cred, bytes, sig)} end)

    settled = rows |> Enum.map(& &1.intent_id) |> MapSet.new()

    Enum.map(rows, fn r ->
      r
      |> then(
        &if(&1.kind == "request", do: Map.put(&1, :request, rendered[&1.submission_id]), else: &1)
      )
      |> then(&if(&1.phase == "intent", do: Map.put(&1, :open, open(&1, settled, now)), else: &1))
    end)
  end

  # The canonical form, or the fault: rendered from bytes whose
  # signature verifies against the registry now, never from anything
  # the writer said.
  defp render(credential, bytes, signature) do
    case Credentials.verify(credential, bytes, signature) do
      :ok -> {:verified, bytes}
      {:error, _} -> {:fault, :rendering_unverified}
    end
  end

  defp open(intent, settled, now) do
    cond do
      MapSet.member?(settled, intent.id) -> false
      DateTime.diff(now, intent.at) > @dangling -> :dangling
      true -> true
    end
  end

  defp row(attrs) when is_map(attrs) do
    with true <- Enum.all?(Map.keys(attrs), &(&1 in @fields)),
         true <- uuid?(attrs[:submission_id]),
         true <-
           is_nil(attrs[:buffer_id]) or
             Regex.match?(~r/\A[0-9A-HJKMNP-TV-Z]{26}\z/, attrs[:buffer_id]),
         true <- attrs[:kind] in @kinds and attrs[:phase] in @phases and attrs[:actor] in @actors,
         true <-
           in?(attrs[:outcome], @outcomes) and in?(attrs[:cause], @causes) and
             in?(attrs[:form], @forms),
         true <- is_nil(attrs[:reason]) or reason?(attrs[:reason]),
         true <- is_nil(attrs[:intent_id]) or uuid?(attrs[:intent_id]) do
      {:ok, attrs}
    else
      _ -> :content
    end
  end

  defp row(_other), do: :content

  defp in?(nil, _set), do: true
  defp in?(v, set), do: v in set

  defp reason?(kind) when is_atom(kind),
    do: Enum.any?(Errors.all(), &(elem(&1, 0) == kind))

  defp reason?(_other), do: false

  defp uuid?(v), do: is_binary(v) and match?({:ok, ^v}, Ecto.UUID.cast(v))

  defp insert(resident_id, row) do
    id = Ecto.UUID.generate()

    Scope.resident(resident_id, fn ->
      Repo.insert_all("kvasir_receipt", [
        %{
          id: dump(id),
          resident_id: dump(resident_id),
          submission_id: dump(row.submission_id),
          buffer_id: row[:buffer_id],
          receipt_kind: row.kind,
          phase: row.phase,
          outcome: row[:outcome],
          reason_kind: row[:reason] && Atom.to_string(row[:reason]),
          cause: row[:cause],
          form: row[:form],
          actor: row.actor,
          intent_id: row[:intent_id] && dump(row[:intent_id]),
          at: Clock.now()
        }
      ])
    end)

    :ok = render_later(resident_id)
    {:ok, id}
  rescue
    error ->
      Logger.error("kvasir: a receipt was not written (#{inspect(error.__struct__)})")
      {:error, Error.new(:kvasir_receipt_unwritten, :kvasir_receipts_insert)}
  end

  @doc "Whether a submission's prefetch is still running: its intent receipted, no outcome yet."
  @spec prefetch_pending?(String.t(), String.t()) :: boolean()
  def prefetch_pending?(resident, submission_id) do
    Independence.within(:custody, fn ->
      Scope.resident(resident, fn ->
        Repo.all(
          from(x in "kvasir_receipt",
            where: ^tenant(),
            where:
              x.submission_id == type(^submission_id, :binary_id) and
                x.receipt_kind == "prefetch",
            select: x.phase
          )
        )
      end)
    end)
    |> then(&("intent" in &1 and "outcome" not in &1))
  end

  # Her repository's copy, rendered by another writer (kvasir#32): one
  # render queued a resident, a few seconds out, as the application.
  defp render_later(resident_id) do
    Independence.as(:app, fn ->
      _ =
        Jobs.enqueue(@render, %{"resident_id" => resident_id},
          schedule_in: 5,
          unique: [period: 10, keys: [:resident_id], states: [:available, :scheduled]]
        )
    end)

    :ok
  end

  # A content-bearing write refused is receipted as the denied attempt
  # it is (§7), by its submission when that much is well formed.
  defp denied(resident_id, attrs) do
    with true <- is_map(attrs) and uuid?(attrs[:submission_id]) do
      insert(resident_id, %{
        submission_id: attrs[:submission_id],
        kind: "denied",
        phase: "outcome",
        outcome: "refused",
        reason: :kvasir_receipt_content,
        actor: "custody"
      })
    end
  end

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end
end
