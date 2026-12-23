defmodule Oneiroi.Kvasir.Reaper do
  @moduledoc """
  Destroys buffers past their ask's expiry (db-access-consent §5.6,
  kvasir#10), every ten minutes: each behind its destruction receipt, the
  key first, then the record. Refusal, silence and revocation destroy a
  buffer at once when the ask and consent are built; expiry is the
  floor under all of them.
  """
  use Oneiroi.Worker, queue: :kvasir_reaper, max_attempts: 3

  import Ecto.Query, only: [from: 2]
  import Oneiroi.Scope, only: [tenant: 0]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Kvasir.Attestation
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Door
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  # The sweep is custody's, on its own role and pool (kvasir#17).
  def run(_args), do: Independence.as(:custody, &sweep/0)

  defp sweep do
    now = Clock.now()

    # Keys lost on a restart first (Andrew's q3 ruling, kvasir#10): never
    # left dangling, the ask ended and its parties told why.
    for {resident, buffer} <- Buffers.keyless() do
      _ = Custody.key_lost(resident, buffer)
    end

    # Silence first (§5.5, T-C5): an ask past its expiry with no grant is
    # refused by each member who said nothing, and the buffer destroyed
    # as refused, not merely expired.
    for {resident, buffer, sub} <- Door.silent(now) do
      answered = MapSet.new(Attestation.of(resident, buffer), & &1.party)

      for %{party: p} <- Door.asks(resident, buffer), not MapSet.member?(answered, p) do
        Receipts.write(resident, %{
          submission_id: sub,
          buffer_id: buffer,
          kind: "denial",
          phase: "outcome",
          outcome: "refused",
          reason: Error.new(:kvasir_consent_silent, :kvasir_reaper_silent).kind,
          actor: "custody"
        })
      end

      _ = Custody.destroy(resident, sub, buffer, "refused")
    end

    for {resident, buffer} <- Buffers.expired(now) do
      _ = Custody.destroy(resident, submission(resident, buffer), buffer, "expired")
    end

    :ok
  end

  defp submission(resident, buffer) do
    Scope.resident(resident, fn ->
      Repo.one(
        from(b in "kvasir_buffer",
          where: ^tenant(),
          where: b.buffer_id == ^buffer,
          select: type(b.submission_id, :binary_id)
        )
      )
    end)
  end
end
