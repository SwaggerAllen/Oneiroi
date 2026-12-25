defmodule Oneiroi.Sunna.Events.Restream do
  @moduledoc """
  The house queue's move to a stream per task (sunna#126): each event a
  task had on the household's stream before the split, copied to the
  task's own stream as a `Copied`, the original whole inside it (its
  type, its version and its data as the log holds it) with where it was
  (`source`, the household's stream, and `position`, its place there).
  The task's aggregate folds the original out of it; nothing else reads
  it, so no projection, notice or handler acts twice on one move. The
  original stays where it was, as written.
  """

  alias Commanded.Event.Upcaster
  alias Commanded.Serialization.JsonDecoder
  alias Oneiroi.Event.Types

  defmodule Copied do
    use Oneiroi.Event,
      version: 1,
      fields: [:id, :task, :type, :version, :data, :source, :position]
  end

  @doc """
  A copy of an event (`Copied`), and the event it copied as the log
  hands it back: its struct, decoded as the store decodes it (its actor
  and instants restored) and upcast to today's version.
  """
  @spec copy(struct(), non_neg_integer()) :: struct()
  def copy(%{__struct__: module} = event, position) do
    %Copied{
      actor: Oneiroi.Actor.platform(),
      at: event.at,
      id: event.id,
      task: Map.get(event, :task) || Map.get(event, :number),
      type: Types.wire(module),
      version: module.__version__(),
      data: event |> Jason.encode!() |> Jason.decode!(),
      source: "queue-" <> event.id,
      position: position
    }
  end

  @spec original(struct()) :: struct()
  def original(%Copied{type: type, data: data}) do
    module = Types.module("Elixir." <> type)
    fields = Map.new(data, fn {k, v} -> {key(k), v} end)

    module
    |> struct(fields)
    |> JsonDecoder.decode()
    |> Upcaster.upcast(%{})
  end

  defp key(k) when is_atom(k), do: k
  defp key(k) when is_binary(k), do: String.to_existing_atom(k)
end
