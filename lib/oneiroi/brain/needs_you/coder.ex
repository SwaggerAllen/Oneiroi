defmodule Oneiroi.Brain.NeedsYou.Coder do
  @moduledoc """
  Her coder's bell (sunna#218, #219), the queue's source: her primary's
  limit and the steps it blocked, her secondary limited and reset, a
  limit block whose reset has passed, a step whose bound conversation
  ended, and a run that ended with its step's binding gone. The queue
  decides each and how long it stands; this adapts them to entries.
  """
  @behaviour Oneiroi.Brain.NeedsYou.Source

  alias Oneiroi.Brain.NeedsYou.Entry
  alias Oneiroi.Sunna

  @impl true
  def stages, do: Sunna.coder_bell_stages()

  @impl true
  def entries(resident_id) do
    for e <- Sunna.coder_bells(resident_id),
        do: %Entry{kind: e.kind, ref: e.ref, since: e.since, screen: e.screen, about: e.about}
  end
end
