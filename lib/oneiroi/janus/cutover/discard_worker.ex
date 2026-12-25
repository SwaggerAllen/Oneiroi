defmodule Oneiroi.Janus.Cutover.DiscardWorker do
  @moduledoc "A stopped succession's fork copy discarded, unless a nominee met her (janus#28; `Discard.discard/2`)."
  use Oneiroi.Worker, queue: :janus_fork, max_attempts: 3

  alias Oneiroi.Janus.Cutover.Discard

  def run(%{"resident_id" => id, "episode" => episode}), do: Discard.discard(id, episode)
end
