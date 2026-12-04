defmodule Oneiroi.Kvasir.Release do
  @moduledoc """
  A release, end to end (db-access-consent §4.4, §5.9, §12 steps 6–9;
  kvasir#23).

  1. The gate authorizes.
  2. Custody re-verifies the same grant on its own, never trusting the
     gate's check, and writes its delivery intent receipt.
  3. Custody opens the buffer and delivers the granted form into the
     authorized mailbox.
  4. The mailbox accepts or refuses. Acceptance is where the release
     completes.
  5. On acceptance the buffer and its key are destroyed, as consumed.

  A grant serves its buffer once: no re-execution, and after
  destruction nothing to serve (T-R2).
  """

  alias Oneiroi.Kvasir.Buffers
  alias Oneiroi.Kvasir.Custody
  alias Oneiroi.Kvasir.Error
  alias Oneiroi.Kvasir.Gate
  alias Oneiroi.Kvasir.Grants
  alias Oneiroi.Kvasir.Independence
  alias Oneiroi.Kvasir.Mailbox
  alias Oneiroi.Kvasir.Receipts

  @doc "Releases a granted buffer into its mailbox: the mailbox id, or the denial."
  @spec release(String.t(), String.t(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def release(resident, buffer, opts \\ []) do
    with {:ok, %{token: token, mailbox: mb}} <- Gate.authorize(resident, buffer, opts) do
      deliver(resident, buffer, token, mb, opts)
    end
  end

  @doc "Custody's delivery under a gate token: its own check, then the mailbox's acceptance."
  @spec deliver(String.t(), String.t(), String.t(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def deliver(resident, buffer, token, mb, opts \\ []) do
    receipts = Keyword.get(opts, :receipts, Receipts)

    Independence.as(:custody, fn ->
      with {:ok, g} <- Grants.verify(resident, buffer),
           base = %{submission_id: g.submission_id, buffer_id: buffer, actor: "custody"},
           {:ok, intent} <-
             receipts.write(
               resident,
               Map.merge(base, %{kind: "release", phase: "intent", form: g.form})
             ),
           {:ok, bytes} <- open(resident, buffer) do
        result =
          Mailbox.accept(
            resident,
            %{token: token, mailbox: mb, buffer: buffer, bytes: bytes, grant: g},
            opts
          )

        outcome = outcome(result)

        _ =
          receipts.write(
            resident,
            Map.merge(base, %{
              kind: "release",
              phase: "outcome",
              outcome: outcome,
              form: g.form,
              intent_id: intent
            })
          )

        consumed(result, resident, g, buffer, mb)
      end
    end)
  end

  defp outcome(:ok), do: "completed"
  defp outcome(_refused), do: "failed"

  defp consumed(:ok, resident, g, buffer, mb) do
    _ = Custody.destroy(resident, g.submission_id, buffer, "consumed")
    {:ok, mb}
  end

  defp consumed(refused, _resident, _g, _buffer, _mb), do: refused

  # A key gone on a restart is found here as well as by the sweep: the
  # buffer is destroyed as key_lost, never left held (kvasir#10).
  defp open(resident, buffer) do
    case Buffers.open(resident, buffer) do
      {:ok, bytes} ->
        {:ok, bytes}

      :none ->
        _ = Custody.key_lost(resident, buffer)
        {:error, Error.new(:kvasir_no_grant, :kvasir_release_unopened)}
    end
  end
end
