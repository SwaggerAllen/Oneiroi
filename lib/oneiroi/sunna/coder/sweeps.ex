defmodule Oneiroi.Sunna.Coder.Sweeps do
  @moduledoc """
  Applies the queue's effects of a recorded primary coder slot decision,
  in order, under the caller's resident slot lock (sunna#227).
  """

  alias Oneiroi.Actor
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Sunna.Coder.Bindings
  alias Oneiroi.Sunna.Coder.Coders
  alias Oneiroi.Sunna.Rules

  @doc "Resumes every unfinished sweep in recorded order."
  @spec recover(String.t(), (String.t(), String.t() -> :ok | {:error, term()})) ::
          :ok | {:error, term()}
  def recover(id, supersede_truss_wakes) do
    id
    |> Kumbukumbu.unfinished_coder_sweeps()
    |> each(&sweep(id, &1, supersede_truss_wakes))
  end

  defp sweep(id, slot, supersede_truss_wakes) do
    target = %{
      session_key: slot.session_key,
      title: title(id, slot.session_key),
      cause_id: slot.cause_id
    }

    with :ok <- each(slot.superseded_keys, &supersede(id, &1, target, supersede_truss_wakes)),
         :ok <- each(slot.superseded_keys, &move_bindings(id, &1, target)),
         :ok <-
           each(slot.superseded_keys, &Kumbukumbu.move_coder_letters(id, &1, target.session_key)),
         :ok <- each(slot.superseded_keys, &end_conversation(id, &1, target.session_key)),
         :ok <- ring(id, slot, target) do
      Kumbukumbu.complete_coder_sweep(id, slot.cause_id)
    end
  end

  defp supersede(id, old, target, supersede_truss_wakes) do
    with :ok <- Kumbukumbu.supersede_coder_wakes(id, old, target.session_key) do
      supersede_truss_wakes.(id, old)
    end
  end

  # A superseded holder that had ended (a take-back, kumbukumbu/coders#2)
  # may hold bindings its end already ended, or that the job ending them
  # has yet to reach: both come to the new holder, live there.
  defp move_bindings(id, old, target) do
    assignee = Rules.assignee_print(Rules.assignee_coder(id))
    states = if ended?(id, old), do: ["live", "ended"], else: ["live"]

    old
    |> Bindings.bound_to(states)
    |> Enum.filter(&(&1.assignee == assignee))
    |> each(&Bindings.move_binding(&1, old, target))
  end

  defp ended?(id, key), do: match?(%{ended: true}, Kumbukumbu.conversation(id, key))

  defp end_conversation(id, old, replacement),
    do: Kumbukumbu.end_session(id, old, "superseded by #{replacement}", Actor.platform())

  defp ring(_id, %{superseded_keys: []}, _target), do: :ok

  defp ring(id, slot, target) do
    Coders.record_notice(id, "coder_superseded", slot.cause_id, %{
      "old_titles" => Enum.map(slot.superseded_keys, &title(id, &1)),
      "new_title" => target.title,
      "session_key" => target.session_key,
      "steps" => target.cause_id |> Bindings.moved_by() |> Enum.map(& &1.act)
    })
  end

  defp title(id, key) do
    case Kumbukumbu.conversation(id, key) do
      %{title: title} -> title
      nil -> key
    end
  end

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end
end
