defmodule Oneiroi.Seshat.Citations.Correspondence do
  @moduledoc """
  The correspondence port (xenia#25, seshat#171): how a cited outside
  message or drafted reply is read without this system depending on
  Xenia, which depends on it. The implementation is named in
  `SESHAT_CORRESPONDENCE` and read at the call, as the code port's is.
  """

  @doc "Her message by its number in her correspondence, received or blocked, or nil for a number never given."
  @callback cited_message(resident_id :: String.t(), number :: pos_integer()) :: map() | nil

  @doc "Her drafted reply by its number in her replies, or nil."
  @callback cited_reply_draft(resident_id :: String.t(), number :: pos_integer()) :: map() | nil

  @doc "The implementation `SESHAT_CORRESPONDENCE` names."
  def impl, do: Oneiroi.Config.fetch!(:seshat, :correspondence)
end
