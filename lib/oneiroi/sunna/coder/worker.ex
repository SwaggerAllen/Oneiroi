defmodule Oneiroi.Sunna.Coder.Worker do
  @moduledoc """
  Her coder's jobs (sunna#217 to #219): a conversation's end, which waits
  for any limit settlement it holds before it ends its bindings
  (`{:snooze, seconds}`, never a second job); and the sweep, at boot and
  each minute, which clears every limited secondary whose reset time came
  and renames the old `coding-agent` adapters, both idempotent.
  """
  use Oneiroi.Worker, queue: :sunna_work

  alias Oneiroi.Sunna.Coder.Coders

  def run(%{"trigger" => "session_ended", "resident_id" => id, "session_key" => key} = args) do
    {:ok, since, _} = DateTime.from_iso8601(args["since"])
    Coders.session_ended(id, key, args["reason"], since)
  end

  def run(_sweep) do
    :ok = Coders.rename_coding_agents()
    Coders.clear_resets()
  end
end
