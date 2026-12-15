defmodule Oneiroi.TrussDaemon.Test.Platform do
  @moduledoc "Plays the platform against a core started with the fake transport."

  import ExUnit.Assertions

  alias Oneiroi.TrussContract

  @doc "Hands the core a frame as the link would."
  def deliver(core, map) when is_map(map), do: deliver(core, JSON.encode!(map))
  def deliver(core, frame) when is_binary(frame), do: send(core, {:truss_link, {:frame, frame}})

  @doc "The next frame the core sent, decoded and checked as `:to_platform`."
  def next(timeout \\ 1_000) do
    assert_receive {:sent, frame}, timeout
    assert {:ok, _message} = TrussContract.decode(frame, :to_platform)
    JSON.decode!(frame)
  end

  @doc "Every frame sent so far, decoded."
  def drain do
    receive do
      {:sent, frame} -> [JSON.decode!(frame) | drain()]
    after
      50 -> []
    end
  end

  @doc "A fresh wire id."
  def id, do: Oneiroi.TrussDaemon.uuid()
end
