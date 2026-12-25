defmodule Oneiroi.Sunna.Queue.Sessions do
  @moduledoc """
  The delegated-session switch (agathos-daimon#75, brain#225): whether her
  agreement lets her fire, claim and reopen sessions, and the words a
  session's call is refused in while it is off. The queue's take reads it
  and so does the work line, so it lives below both.
  """
  alias Oneiroi.AgathosDaimon

  @switch "delegated_sessions"

  @doc "The words a session's every call is refused in while the switch is off (brain#225)."
  @spec switched_off_words() :: String.t()
  def switched_off_words, do: "delegated sessions switched off"

  @doc "Whether her agreement lets her fire, claim and reopen sessions (agathos-daimon#75)."
  @spec on?(String.t()) :: boolean()
  def on?(resident_id), do: AgathosDaimon.switch_on?(resident_id, @switch)
end
