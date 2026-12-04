defmodule Oneiroi.Kvasir.Destruction do
  @moduledoc """
  Custody destroys a buffer (db-access-consent §5.6, kvasir#10, #21):
  behind its intent receipt, the key first, then the record, then the
  outcome receipt with its cause. The cause is one of `refused`,
  `expired`, `revoked`, `consumed` or `key_lost`. It runs on custody's
  own role and pool (kvasir#17). It is its own module so the grant, the release,
  revocation and the reaper all destroy the same way, without a call back
  into the submission path.
  """

  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts

  @doc "Destroys a buffer for `cause`, behind its receipt."
  @spec destroy(String.t(), String.t(), String.t(), String.t(), module()) ::
          :ok | {:error, Error.t()}
  def destroy(resident, submission_id, buffer_id, cause, receipts \\ Receipts),
    do:
      Independence.as(:custody, fn -> run(resident, submission_id, buffer_id, cause, receipts) end)

  defp run(resident, submission_id, buffer_id, cause, receipts) do
    base = %{
      submission_id: submission_id,
      buffer_id: buffer_id,
      kind: "destruction",
      actor: "custody"
    }

    with {:ok, intent} <-
           receipts.write(resident, Map.merge(base, %{phase: "intent", cause: cause})) do
      :ok = Buffers.destroy(resident, buffer_id)

      _ =
        receipts.write(
          resident,
          Map.merge(base, %{
            phase: "outcome",
            outcome: "completed",
            cause: cause,
            intent_id: intent
          })
        )

      :ok
    end
  end
end
