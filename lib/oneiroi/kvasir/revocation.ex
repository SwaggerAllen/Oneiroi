defmodule Oneiroi.Kvasir.Revocation do
  @moduledoc """
  Revocation (db-access-consent §4.4, §5.10, kvasir#24). Any member of
  the consent set may revoke, and her witness may revoke for her side.

  A revocation rides the same machinery as consent: an event in her
  repository with its attestation, which the gate, custody and the
  mailbox each read and none writes. It then does three things:
  - kills every live token of the buffer at the gate's ledger;
  - is receipted against the mailbox's acceptance: `revoked_in_flight`
    when no acceptance came first, `released_before_revocation` when
    one did;
  - destroys the buffer and its key at once, if it is still held.

  The race is settled at acceptance's per-buffer lock, by order (T-R4).
  """

  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Gate
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Mailbox
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo

  @doc """
  Revokes a buffer's consent: `party` a member of its consent set, or
  `witness:<account>` revoking for her side.
  """
  @spec revoke(String.t(), %{party: String.t(), session: String.t(), buffer_id: String.t()}) ::
          {:ok, String.t()} | {:error, Error.t()}
  def revoke(resident, %{party: party, session: session, buffer_id: buffer}) do
    Independence.as(:machinery, fn ->
      with [ask | _] <- Door.asks(resident, buffer),
           true <- member?(resident, party, buffer),
           {:ok, fields, _view} <- reconstructed(resident, ask.submission_id, buffer),
           {:ok, id} <-
             Attestation.record(resident, %{
               buffer_id: buffer,
               kind: "revocation",
               party: party,
               session: session,
               decision: fields
             }) do
        settle(resident, ask.submission_id, buffer)
        {:ok, id}
      else
        [] -> {:error, Error.new(:kvasir_no_ask, :kvasir_revocation_no_ask)}
        false -> {:error, Error.new(:kvasir_not_a_party, :kvasir_revocation_party)}
        {:error, _} = refused -> refused
      end
    end)
  end

  # The fields as the door reconstructs them while the buffer is held;
  # once released and destroyed, the revocation is still recorded, over
  # the fields the last consent event carried.
  defp reconstructed(resident, submission_id, buffer) do
    case Door.reconstruct(resident, submission_id) do
      {:ok, _fields, _view} = ok ->
        ok

      {:error, _} ->
        case Enum.find(Attestation.of(resident, buffer), &(&1.kind == "consent")) do
          nil -> {:error, Error.new(:kvasir_no_grant, :kvasir_revocation_fields)}
          _consent -> {:ok, last_fields(resident, buffer), nil}
        end
    end
  end

  defp last_fields(resident, buffer) do
    [a | _] = Enum.filter(Attestation.of(resident, buffer), &(&1.kind == "consent"))

    {:ok, e} =
      Attestation.verify(resident, a.id, %{buffer: buffer, kind: "consent", parties: [a.party]})

    e["fields"]
  end

  defp settle(resident, submission_id, buffer) do
    Repo.checkout(fn ->
      Repo.query!("SELECT pg_advisory_lock(hashtext($1))", ["kvasir:" <> buffer])

      try do
        killed = Gate.revoke(resident, buffer)

        outcome =
          cond do
            Mailbox.accepted?(resident, buffer) -> "released_before_revocation"
            killed > 0 -> "revoked_in_flight"
            true -> "completed"
          end

        _ =
          Receipts.write(resident, %{
            submission_id: submission_id,
            buffer_id: buffer,
            kind: "revocation",
            phase: "outcome",
            outcome: outcome,
            actor: "custody"
          })

        if Buffers.binding(resident, buffer) != :none,
          do: Custody.destroy(resident, submission_id, buffer, "revoked")
      after
        Repo.query!("SELECT pg_advisory_unlock(hashtext($1))", ["kvasir:" <> buffer])
      end
    end)
  end

  # Her witness revokes for her side; the actor is authenticated by the
  # caller (`Oneiroi.Kvasir.revoke/3`). Anyone else is a member of the
  # set the ask went to.
  defp member?(_resident, "witness:" <> _account, _buffer), do: true

  defp member?(resident, party, buffer),
    do: party in Enum.map(Door.asks(resident, buffer), & &1.party)
end
