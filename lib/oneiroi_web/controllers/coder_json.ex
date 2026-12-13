defmodule OneiroiWeb.CoderJSON do
  @moduledoc """
  Her coders' roles as the Settings card and the kit read them
  (sunna#218): primary, secondaries, fallback, cap, whether her witness
  ever set them, which runtimes are attached, which secondaries are
  limited, and how many runs are going.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu

  @doc "The roles of resident `id`, with what is attached and running."
  @spec show(String.t()) :: map()
  def show(id) do
    c = AgathosDaimon.coders(id)

    %{
      primary: c.primary,
      secondaries: c.secondaries,
      fallback: c.fallback,
      cap: c.cap,
      set: c.set,
      attached:
        Enum.filter(AgathosDaimon.coder_runtimes(), &Kumbukumbu.runtime_attached?(id, &1)),
      limited:
        c.limited
        |> Enum.map(fn {runtime, l} ->
          %{runtime: runtime, reset: l.reset, since: l.since, delegation_id: l.delegation_id}
        end)
        |> Enum.sort_by(& &1.runtime),
      running: length(Kumbukumbu.open_delegations(id))
    }
  end
end
