defmodule Oneiroi.Kvasir.Prefetch do
  @moduledoc """
  The prefetch, in the background (kvasir#34; Andrew's q10 ruling: "we
  should just have the response come back immediately, the investigator
  is going to be waiting for consents anyway, trying to prevent a timing
  attack is excessive for this").

  Custody answers `held` once the prefetch intent is receipted, then this
  job runs as custody, on its pool. It does three things:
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
        case Executor.run(req.op, reading(req)) do
          {:ok, rows} -> Map.merge(%{"status" => "ok", "form" => req.form}, answer(req, rows))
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

  # The ladder (kvasir#36): boolean and span read pointers only, the
  # message's id (its hash, which `messages.by_ids` takes) and its time;
  # full reads the projection asked for.
  defp reading(%{form: "full"} = req), do: req.run
  defp reading(%{form: "span"} = req), do: %{req.run | projection: ["hash", "sent_at"]}
  # Every named message read, whatever the limit, so the bit is honest.
  defp reading(req), do: %{req.run | projection: ["hash", "sent_at"], limit: req.op.max_limit()}

  defp answer(%{form: "full"}, rows), do: %{"rows" => rows}

  defp answer(%{form: "span"}, rows),
    do: %{"span" => Enum.map(rows, &%{"id" => &1["hash"], "at" => &1["sent_at"]})}

  # by_ids answers whether all the named messages exist, one bit, never
  # which; window whether any matched.
  defp answer(%{form: "boolean", run: %{selector: %{hashes: named}}}, rows),
    do: %{"answer" => MapSet.subset?(MapSet.new(named), MapSet.new(rows, & &1["hash"]))}

  defp answer(%{form: "boolean"}, rows), do: %{"answer" => rows != []}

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
