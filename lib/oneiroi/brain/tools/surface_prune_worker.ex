defmodule Oneiroi.Brain.Tools.SurfacePruneWorker do
  @moduledoc "Prunes expired private co-use weeks even when residents take no turns."

  use Oneiroi.Worker, queue: :brain_surface

  alias Oneiroi.Brain.Tools.Surface

  def run(%{}), do: Surface.prune_expired()
end
