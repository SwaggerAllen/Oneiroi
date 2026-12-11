defmodule OneiroiWeb.Plugs.Origin do
  @moduledoc """
  Every mutation checks `Origin` (spec §6.1): a request that changes
  state and arrived without a bearer token must carry an `Origin` that
  is exactly one of the endpoint's accepted origins (apsu#60: its
  primary and the named few beside it, `Oneiroi.Apsu.accepted_origins/0`),
  or it is refused with 403 before any controller runs; a foreign
  `Origin` and none at all are refused alike. With no origin setting
  but `RENDER_EXTERNAL_URL` the accepted set is the endpoint's own URL
  alone. A bearer token is a script's proof and a script has no origin;
  the session cookie is a browser's, and the browser is where a forged
  cross-site request comes from. Login itself is a mutation and is
  checked, because a forged login is a real attack.
  """
  @behaviour Plug

  import Plug.Conn

  @safe ~w(GET HEAD OPTIONS)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{method: method} = conn, _opts) when method in @safe, do: conn

  def call(conn, _opts) do
    case conn.assigns[:principal] do
      %{via: :token} -> conn
      _other -> check(conn)
    end
  end

  defp check(conn) do
    if accepted(conn), do: conn, else: refuse(conn)
  end

  @doc """
  The request's `Origin` when it is exactly one of the endpoint's
  accepted origins (apsu#60), as the set holds it; nil when it carries
  none, several, or a foreign one. Nothing but membership decides it, so
  what a caller builds from it is never a value the request named.
  """
  @spec accepted(Plug.Conn.t()) :: String.t() | nil
  def accepted(conn) do
    case get_req_header(conn, "origin") do
      [origin] -> Enum.find(Oneiroi.Apsu.accepted_origins(), &(&1 == origin))
      _none_or_many -> nil
    end
  end

  defp refuse(conn) do
    conn
    |> put_status(403)
    |> Phoenix.Controller.json(%{
      error: %{
        kind: "origin_refused",
        meaning: "a mutation from a browser must carry one of the endpoint's accepted origins"
      }
    })
    |> halt()
  end
end
