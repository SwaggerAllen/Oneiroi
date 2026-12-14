defmodule Oneiroi.Truss.TurnRecords do
  @moduledoc """
  Carries each permission prompt's record (truss#6) from its own stream
  onto the conversation of the turn it belongs to, with that turn and its
  step, so it reaches her records export with them: the prompt as asked,
  every answer (who gave it, the decision, the reason, a late one's
  included) and the outcome. A primary's turn is its own; a secondary's
  is the turn and step its registration names (kumbukumbu#170). A prompt
  placed on no conversation (a secondary the platform could not place)
  stays on its own stream alone.

  Eventual, from the log's current end (conventions §16, apsu#39): new to
  a long-lived log, it holds no dispatch and replays nothing; each record
  is keyed by the truss event's stream and version, so a redelivery
  records nothing twice. Prompts settled before it ran are on their own
  streams only.
  """
  use Oneiroi.Handler,
    application: Oneiroi.Commanded,
    name: "truss_turn_records",
    consistency: :eventual,
    start_from: :current

  require Logger

  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Truss.Events.PermissionAnswered
  alias Oneiroi.Truss.Events.PermissionRequested
  alias Oneiroi.Truss.Events.PermissionSettled
  alias Oneiroi.Truss.Store
  alias Oneiroi.Truss.Store.Prompt

  @impl Commanded.Event.Handler
  def init(config) do
    Oneiroi.Scope.put(:platform)
    {:ok, config}
  end

  @impl Commanded.Event.Handler
  def handle(%PermissionRequested{session_key: key} = e, metadata) when is_binary(key) do
    record(e.resident_id, "asked", e.actor, metadata, %{
      session_key: key,
      request_id: e.id,
      turn_ref: e.turn_ref,
      household: e.household,
      task: e.task,
      act: e.act,
      role: e.role,
      delegation_id: e.delegation_id,
      runtime: e.runtime,
      tool: e.tool,
      summary: e.summary
    })
  end

  def handle(%PermissionAnswered{} = e, metadata) do
    placed(e.id, fn prompt ->
      record(prompt.resident_id, "answered", e.actor, metadata, %{
        on(prompt)
        | decision: e.decision,
          answered_by: e.answered_by,
          reason: e.reason
      })
    end)
  end

  def handle(%PermissionSettled{} = e, metadata) do
    placed(e.id, fn prompt ->
      record(prompt.resident_id, "settled", e.actor, metadata, %{
        on(prompt)
        | outcome: e.outcome
      })
    end)
  end

  def handle(_event, _metadata), do: :ok

  # The prompt's row, written when it was asked; one on no conversation
  # records nothing here.
  defp placed(request_id, then) do
    case Oneiroi.Scope.platform(fn -> Store.prompt(request_id) end) do
      %Prompt{session_key: key} = prompt when is_binary(key) -> then.(prompt)
      _none -> :ok
    end
  end

  defp on(%Prompt{} = p) do
    %{
      session_key: p.session_key,
      request_id: p.request_id,
      turn_ref: p.turn_ref,
      household: p.household,
      task: p.task,
      act: p.act,
      decision: nil,
      answered_by: nil,
      reason: nil,
      outcome: nil
    }
  end

  defp record(resident_id, stage, actor, metadata, attrs) do
    key = "#{metadata.stream_id}@#{metadata.stream_version}"

    case Kumbukumbu.record_permission(resident_id, stage, Map.put(attrs, :record, key), actor) do
      :ok ->
        :ok

      {:error, error} ->
        # A conversation the platform does not hold (a primary's key it
        # never opened) is not retried: the prompt stays on its own stream.
        Logger.warning(
          "truss: a permission prompt was not recorded on its conversation",
          Oneiroi.Error.metadata(error)
        )

        :ok
    end
  end
end
