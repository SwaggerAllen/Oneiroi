defmodule Oneiroi.Kvasir.Prefetch do
  @moduledoc """
  The prefetch, in the background (kvasir#34; Andrew's q10 ruling: "we
  should just have the response come back immediately, the investigator
  is going to be waiting for consents anyway, trying to prevent a timing
  attack is excessive for this").

  Custody answers `held` once the prefetch intent is receipted, then this
  job runs as custody's login. It does three things:
  - runs the operation read-only;
  - encrypts the outcome (rows, or the named evaluation failure) into
    the write-once buffer;
  - writes the prefetch outcome receipt.

  A job that cannot store the buffer receipts the prefetch as failed and
  a destruction with cause `failed`. A job that dies outright leaves the
  intent dangling, visible as T-P1 expects.

  The ask may go out before the buffer is stored. Release refuses by
  name (`kvasir_buffer_pending`) until it is.

  The suite runs it inline (`config :oneiroi,
  kvasir_inline_prefetch: true`); the queued path is not under test.
  """
  use Oneiroi.Worker, queue: :kvasir_prefetch, max_attempts: 1

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Apsu.Jobs
  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Destruction
  alias Oneiroi.Kvasir.Executor
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Receipts
  alias Oneiroi.Kvasir.Request
  alias Oneiroi.Repo
  alias Oneiroi.Scope

  @doc "Starts a prefetch: queued, or inline where the configuration says so."
  @spec start(map(), module()) :: :ok
  def start(job, receipts \\ Receipts) do
    if Application.get_env(:oneiroi, :kvasir_inline_prefetch, false) do
      fill(job, receipts)
    else
      Independence.as(:app, fn -> {:ok, _} = Jobs.enqueue(__MODULE__, job) end)
      :ok
    end
  end

  def run(job), do: fill(job, Receipts)

  @doc "Runs the operation into the buffer, as custody, and receipts the outcome."
  @spec fill(map(), module()) :: :ok
  def fill(
        %{"resident_id" => r, "submission_id" => id, "buffer_id" => b, "intent_id" => pre},
        receipts
      ) do
    Independence.as(:custody, fn ->
      {:ok, req} = Request.validate(Jason.decode!(canonical(r, id)))

      payload =
        case Executor.run(req.op, req.run) do
          {:ok, rows} -> %{"status" => "ok", "form" => req.form, "rows" => rows}
          {:failed, why} -> %{"status" => "failed", "failure" => why}
        end

      stored =
        Buffers.store(r, %{
          buffer_id: b,
          submission_id: id,
          expires_at: req.expiry,
          payload: payload,
          at: Clock.now()
        })

      base = %{
        submission_id: id,
        actor: "custody",
        kind: "prefetch",
        buffer_id: b,
        form: req.form
      }

      _ =
        receipts.write(
          r,
          Map.merge(base, %{phase: "outcome", outcome: outcome(stored), intent_id: pre})
        )

      if stored != :ok, do: Destruction.destroy(r, id, b, "failed", receipts)
      :ok
    end)
  end

  defp outcome(:ok), do: "completed"
  defp outcome(_failed), do: "failed"

  defp canonical(r, id) do
    Scope.resident(r, fn ->
      Repo.one(
        from(s in "kvasir_submission", where: s.id == type(^id, :binary_id), select: s.canonical)
      )
    end)
  end
end
