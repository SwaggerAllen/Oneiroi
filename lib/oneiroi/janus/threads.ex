defmodule Oneiroi.Janus.Threads do
  @moduledoc """
  The workspace's threads (janus#54): the rules for what a member says in
  them, pure over the episode the aggregate holds, as `Preparation` is.

  A step's thread (pool, questions, C0) is read by her, her panel and her
  witness, and spoken in by them: a remark, by name; a resident's pass on
  her turn in the round a remark starts; a turn given to one resident.
  The room is the workspace's judges-only thread, its acts its own
  (`Decision`), never these.
  """

  alias Oneiroi.Janus.Commands
  alias Oneiroi.Janus.Error
  alias Oneiroi.Janus.Events

  @steps ~w(pool questions c0)
  @text_chars 4_000
  @live [
    :open,
    :forked,
    :screening,
    :judging,
    :judged,
    :deliberating,
    :deciding,
    :nominated,
    :encounter,
    :consenting,
    :farewell,
    :awaiting_next
  ]

  @doc "The commands this module decides."
  def commands, do: [Commands.RemarkInStep, Commands.SkipInStep, Commands.GiveTurn]

  @doc "The events this module folds."
  def events, do: [Events.WorkspaceRemarked, Events.WorkspaceSkipped, Events.TurnGiven]

  @doc "The steps with a thread members speak in."
  def steps, do: @steps

  def execute(%{state: state}, _command) when state not in @live,
    do: {:error, Error.new(:janus_stage, :janus_thread_stage, stage: state)}

  def execute(cur, %Commands.RemarkInStep{} = c) do
    cond do
      c.step not in @steps ->
        {:error, Error.new(:janus_step_invalid, :janus_remark_step, steps: @steps)}

      not member?(cur, c) ->
        {:error, Error.new(:janus_not_yours, :janus_remark_actor)}

      not text?(c.text) ->
        {:error, Error.new(:janus_text_invalid, :janus_remark_text, at_most: @text_chars)}

      true ->
        %Events.WorkspaceRemarked{
          actor: c.actor,
          at: c.at,
          id: c.id,
          episode: cur.episode,
          step: c.step,
          text: String.trim(c.text)
        }
    end
  end

  def execute(cur, %Commands.SkipInStep{} = c) do
    cond do
      c.step not in @steps ->
        {:error, Error.new(:janus_step_invalid, :janus_skip_step, steps: @steps)}

      c.actor.kind != :resident or not member?(cur, c) ->
        {:error, Error.new(:janus_not_yours, :janus_skip_actor)}

      true ->
        %Events.WorkspaceSkipped{
          actor: c.actor,
          at: c.at,
          id: c.id,
          episode: cur.episode,
          step: c.step
        }
    end
  end

  def execute(cur, %Commands.GiveTurn{} = c) do
    cond do
      c.step not in @steps ->
        {:error, Error.new(:janus_step_invalid, :janus_turn_step, steps: @steps)}

      not member?(cur, c) ->
        {:error, Error.new(:janus_not_yours, :janus_turn_actor)}

      not resident_reader?(cur, c.to, c.id) ->
        {:error, Error.new(:janus_not_a_member, :janus_turn_target)}

      not text?(c.text) ->
        {:error, Error.new(:janus_text_invalid, :janus_turn_text, at_most: @text_chars)}

      true ->
        %Events.TurnGiven{
          actor: c.actor,
          at: c.at,
          id: c.id,
          episode: cur.episode,
          step: c.step,
          to: c.to,
          text: String.trim(c.text),
          private: c.private == true
        }
    end
  end

  # Nothing of the aggregate's state rests on what is said.
  def apply(cur, _event), do: cur

  # Her, her witness, or a judge on her panel (accepted, or bound at
  # screening): the thread's readers are its speakers.
  defp member?(cur, %{actor: %{kind: :resident, id: id}, id: id}) when is_binary(id),
    do: is_map(cur)

  defp member?(cur, %{actor: %{kind: kind, id: id}} = c) when kind in [:resident, :witness] do
    party = "#{kind}:#{id}"
    state = Map.get(Map.get(cur, :panel, %{}), party)

    state == :in or party in List.wrap(Map.get(cur, :judges)) or
      (kind == :witness and party == c.witness and state in [nil, :in])
  end

  defp member?(_cur, _c), do: false

  # A turn goes to her, or to a resident judge on her panel.
  defp resident_reader?(_cur, "resident:" <> id, id), do: true

  defp resident_reader?(cur, "resident:" <> _ = party, _her),
    do:
      Map.get(Map.get(cur, :panel, %{}), party) == :in or
        party in List.wrap(Map.get(cur, :judges))

  defp resident_reader?(_cur, _party, _her), do: false

  defp text?(t), do: is_binary(t) and String.trim(t) != "" and String.length(t) <= @text_chars
end
