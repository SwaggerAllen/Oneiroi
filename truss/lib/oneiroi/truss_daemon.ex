defmodule Oneiroi.TrussDaemon do
  @moduledoc """
  The truss daemon (systems/truss.md #3 to #6): one process on the
  witness's machine with two jobs, the wake (truss#5) and
  delegation tracking (truss#4), speaking the closed contract of
  `Oneiroi.TrussContract` to the platform over a websocket it opens and
  to oneiroi-delegate over a local Unix socket.

  The pieces: `Config` (what the kit wrote), `Coders` (the coders'
  state files), `Delivery` (truss#4's outbox and handled-once record),
  `Core` (the one process holding the daemon's state), `Link` (the
  websocket), `LocalSocket` (the hooks' socket), `Wake` (the checks and
  the drivers: tmux for Claude Code, Codex's app server through
  `AppServer`).
  """

  @doc "The daemon's version, sent in every `hello`."
  @spec version() :: String.t()
  def version do
    case Application.spec(:oneiroi_truss, :vsn) do
      nil -> "0.0.0"
      vsn -> to_string(vsn)
    end
  end

  @doc "A fresh lowercase UUID v4, the form of every id on the wire (contract §2.3)."
  @spec uuid() :: String.t()
  def uuid do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    <<u0::32, u1::16, u2::16, u3::16, u4::48>> = <<a::48, 4::4, b::12, 2::2, c::62>>

    [<<u0::32>>, <<u1::16>>, <<u2::16>>, <<u3::16>>, <<u4::48>>]
    |> Enum.map_join("-", &Base.encode16(&1, case: :lower))
  end
end
