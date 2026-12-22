defmodule Oneiroi.Kvasir.Gate do
  @moduledoc """
  The release gate (db-access-consent §4.4, kvasir#22): the only
  authorizer of release mailboxes. It holds no content and no keys.

  On a release request it:
  - re-verifies the grant whole (`Grants.verify/2`);
  - writes its authorization intent receipt (actor `gate`);
  - issues a single-use, short-lived token bound to the buffer and its
    mailbox. Only the token's hash is kept, on the gate's append-only
    ledger (`kvasir_gate_ledger`).

  The mailbox reads that ledger live at acceptance. A token is live
  while the ledger has it `issued`, not `consumed`, `refused` or
  `revoked`, and not past its two minutes. A revocation appends
  `revoked` to every live token of the buffer.
  """

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Canonical
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @ttl 120

  @doc "Authorizes one release of a buffer: `%{token, mailbox}`, or the denial, receipted."
  @spec authorize(String.t(), String.t(), keyword()) ::
          {:ok, %{token: String.t(), mailbox: String.t()}} | {:error, Error.t()}
  def authorize(resident, buffer, opts \\ []) do
    receipts = Keyword.get(opts, :receipts, Receipts)

    Independence.as(:gate, fn ->
      case Grants.verify(resident, buffer) do
        {:ok, g} -> issue(resident, g, receipts)
        {:error, error} -> denied(resident, buffer, error, receipts)
      end
    end)
  end

  defp issue(resident, g, receipts) do
    base = %{
      submission_id: g.submission_id,
      buffer_id: g.buffer_id,
      kind: "authorization",
      actor: "gate"
    }

    with {:ok, intent} <- receipts.write(resident, Map.put(base, :phase, "intent")) do
      token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
      mailbox = "mb-" <> g.buffer_id

      :ok =
        entry(
          resident,
          hash(token),
          g.buffer_id,
          mailbox,
          "issued",
          DateTime.add(Clock.now(), @ttl)
        )

      _ =
        receipts.write(
          resident,
          Map.merge(base, %{phase: "outcome", outcome: "completed", intent_id: intent})
        )

      {:ok, %{token: token, mailbox: mailbox}}
    end
  end

  defp denied(resident, buffer, error, receipts) do
    sub =
      case Grants.fetch(resident, buffer) do
        {:ok, g} -> g.submission_id
        _none -> submission_of(resident, buffer)
      end

    if sub,
      do:
        receipts.write(resident, %{
          submission_id: sub,
          buffer_id: buffer,
          kind: "denied",
          phase: "outcome",
          outcome: "refused",
          reason: error.kind,
          actor: "gate"
        })

    {:error, error}
  end

  @doc "Whether `token` is live for `buffer` and `mailbox` on the ledger, read now."
  @spec live?(String.t(), String.t(), String.t(), String.t()) :: boolean()
  def live?(resident, token, buffer, mailbox) do
    h = hash(token)
    rows = ledger(resident, h)
    now = Clock.now()

    Enum.any?(
      rows,
      &(&1.entry == "issued" and &1.buffer_id == buffer and &1.mailbox_id == mailbox and
          DateTime.compare(&1.expires_at, now) == :gt)
    ) and
      not Enum.any?(rows, &(&1.entry in ["consumed", "refused", "revoked"]))
  end

  @doc "Ends a token on the ledger: `consumed` at acceptance, `refused` when the mailbox refused it."
  @spec close(String.t(), String.t(), String.t(), String.t(), String.t()) :: :ok
  def close(resident, token, buffer, mailbox, how) when how in ["consumed", "refused"],
    do: entry(resident, hash(token), buffer, mailbox, how, Clock.now())

  @doc "Revokes every live token of a buffer (§4.4: a revocation kills the token at the ledger)."
  @spec revoke(String.t(), String.t()) :: non_neg_integer()
  def revoke(resident, buffer) do
    issued =
      gated(resident, fn ->
        Repo.all(
          from(l in "kvasir_gate_ledger",
            where: ^tenant(),
            where: l.buffer_id == ^buffer and l.entry == "issued",
            select: {l.token_hash, l.mailbox_id}
          )
        )
      end)

    for {h, mb} <- issued do
      entry(resident, h, buffer, mb, "revoked", Clock.now())
    end

    length(issued)
  end

  defp entry(resident, h, buffer, mailbox, how, expires) do
    gated(resident, fn ->
      Repo.insert_all("kvasir_gate_ledger", [
        %{
          id: dump(Ecto.UUID.generate()),
          resident_id: dump(resident),
          token_hash: h,
          buffer_id: buffer,
          mailbox_id: mailbox,
          entry: how,
          expires_at: expires,
          at: Clock.now()
        }
      ])
    end)

    :ok
  end

  defp ledger(resident, h) do
    gated(resident, fn ->
      Repo.all(
        from(l in "kvasir_gate_ledger",
          where: ^tenant(),
          where: l.token_hash == ^h,
          select: %{
            entry: l.entry,
            buffer_id: l.buffer_id,
            mailbox_id: l.mailbox_id,
            expires_at: type(l.expires_at, :utc_datetime_usec)
          }
        )
      )
    end)
  end

  defp submission_of(resident, buffer) do
    gated(resident, fn ->
      Repo.one(
        from(s in "kvasir_submission",
          where: ^tenant(),
          where: s.buffer_id == ^buffer,
          select: type(s.id, :binary_id),
          limit: 1
        )
      )
    end)
  end

  @doc "A token's hash: the ledger keeps nothing else of it."
  @spec hash(String.t()) :: String.t()
  def hash(token), do: Canonical.digest("kvasir-token:" <> token)

  defp dump(id) do
    {:ok, bin} = Ecto.UUID.dump(id)
    bin
  end

  # The gate's own role and pool (kvasir#17).
  defp gated(resident, fun), do: Independence.as(:gate, fn -> Scope.resident(resident, fun) end)
end
