defmodule Oneiroi.Xenia.Influencer.Wake do
  @moduledoc """
  A revision asked for wakes the pass's resident (xenia#28): her main
  chat, with the interaction's number and what he asked, off the
  witness's request so his decision never waits on her turn. Once: a
  wake that fails is not tried again, since the revision stays wanted on
  the review screen and in the pass's guidance.
  """
  use Oneiroi.Worker, queue: :xenia_influencer, max_attempts: 1

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Jobs

  @doc "Enqueues the wake for one revision."
  def enqueue(resident_id, number, comment),
    do:
      Jobs.enqueue(__MODULE__, %{
        "resident_id" => resident_id,
        "number" => number,
        "comment" => comment
      })

  def run(%{"resident_id" => id, "number" => n, "comment" => comment}) do
    case Oneiroi.Sunna.wake_main_now(id, note(n, comment), Actor.platform()) do
      :ok -> :ok
      {:error, _} = failed -> failed
    end
  end

  @doc "The wake's words: the interaction's number and what he asked."
  @spec note(pos_integer(), String.t()) :: String.t()
  def note(n, comment),
    do:
      "Your witness asked for a revision of presence interaction ##{n}: #{comment}. " <>
        "Stage the new version with presence (action: \"stage\") and supersedes: #{n}."
end
