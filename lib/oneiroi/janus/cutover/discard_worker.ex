defmodule Oneiroi.Janus.Cutover.DiscardWorker do
  @moduledoc "A stopped succession's fork copy discarded, unless a nominee met her (janus#28; `Cutover.discard/2`)."
  use Oneiroi.Worker, queue: :janus_fork, max_attempts: 3

  alias Oneiroi.Janus.Cutover

  def run(%{"resident_id" => id, "episode" => episode}), do: Cutover.discard(id, episode)
end
