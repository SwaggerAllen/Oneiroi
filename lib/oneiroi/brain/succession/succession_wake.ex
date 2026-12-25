defmodule Oneiroi.Brain.Succession.SuccessionWake do
  @moduledoc """
  A succession's wake (brain#122): the resident woken in her main
  conversation with a note from Janus (a judge's runs ready to judge,
  the deliberation's rounds, the farewell's wakes), answered as a turn
  billed under `succession`. Janus reaches it through its brain port,
  since the brain depends on Janus for her tools.
  """

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Error
  alias Oneiroi.Brain.Turn
  alias Oneiroi.Kumbukumbu

  @actor Actor.new(:job, "janus")

  @doc """
  Wakes `resident_id` in her main conversation with `note`, or in
  `session` when given (the encounter's own thread, janus#19); `{:ok,
  %{turn_ref, reply}}`, her reply's words. `late:` in `opts` is called
  with that same answer when the turn outlasts the wait (brain#166).
  """
  @spec wake(String.t(), String.t(), String.t() | nil, keyword()) ::
          {:ok, map()} | {:error, term()}
  def wake(resident_id, note, session \\ nil, opts \\ [])

  def wake(resident_id, note, session, opts) when is_binary(session),
    do: admitted(resident_id, session, note, opts)

  def wake(resident_id, note, nil, opts) do
    with {:ok, row} <- fetch(resident_id),
         {:ok, key} <- Kumbukumbu.main_session(resident_id, row.account_id, @actor) do
      admitted(resident_id, key, note, opts)
    end
  end

  # The same admission every wake passes (`Oneiroi.Brain.wake/4`), then
  # the session's own wake.
  defp admitted(resident_id, key, note, opts) do
    late =
      case Keyword.get(opts, :late) do
        nil -> []
        late -> [late: &late.(answer(&1))]
      end

    case AgathosDaimon.admission(resident_id) do
      :open ->
        resident_id
        |> Turn.session_wake(
          key,
          note,
          :succession,
          Keyword.put(late, :surface_kind, :succession)
        )
        |> answer()

      admission ->
        {:error,
         Error.new(:brain_resident_guarded, :brain_succession_wake_guarded, admission: admission)}
    end
  end

  defp answer({:ok, captured}),
    do: {:ok, %{turn_ref: captured.turn_ref, reply: reply(captured.messages)}}

  defp answer(failed), do: failed

  # Her reply's words, the turn's last assistant message: what the
  # encounter carries to the other side (janus#18).
  defp reply(messages) do
    messages
    |> Enum.filter(&(to_string(&1[:role] || &1["role"]) == "assistant"))
    |> List.last()
    |> case do
      nil -> ""
      m -> m[:content] || m["content"] || ""
    end
  end

  defp fetch(resident_id) do
    case AgathosDaimon.fetch(resident_id) do
      {:ok, row} ->
        {:ok, row}

      :error ->
        {:error,
         Error.new(:brain_no_such_resident, :brain_succession_wake_absent,
           resident_id: resident_id
         )}
    end
  end
end
