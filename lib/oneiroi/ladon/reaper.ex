defmodule Oneiroi.Ladon.Reaper do
  @moduledoc """
  Destroys buffers past their ask's expiry (db-access-consent §5.6,
  ladon#10), every ten minutes: each behind its destruction receipt, the
  key first, then the record. Refusal, silence and revocation destroy a
  buffer at once when the ask and consent are built; expiry is the
  floor under all of them.
  """
  use Oneiroi.Worker, queue: :ladon_reaper, max_attempts: 3

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Ladon.Buffers
  alias Oneiroi.Ladon.Custody
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  def run(_args) do
    for {resident, buffer} <- Buffers.expired(Clock.now()) do
      _ = Custody.destroy(resident, submission(resident, buffer), buffer, "expired")
    end

    :ok
  end

  defp submission(resident, buffer) do
    Scope.resident(resident, fn ->
      Repo.one(
        from(b in "ladon_buffer",
          where: b.buffer_id == ^buffer,
          select: type(b.submission_id, :binary_id)
        )
      )
    end)
  end
end
