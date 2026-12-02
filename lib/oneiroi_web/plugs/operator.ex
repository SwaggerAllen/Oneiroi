defmodule OneiroiWeb.Plugs.Operator do
  @moduledoc """
  Halts with 403 unless the request's account is an operator, a super
  admin: the platform's surface, its failures and its triage list.

  Each controller names its site and what the refusal says,
  `plug(OneiroiWeb.Plugs.Operator, site: :web_<controller>_not_operator,
  meaning: "...")`, and both reach the response as they did when each
  controller carried its own copy. The `error_site` audit reads the site
  at that `plug` line.
  """
  @behaviour Plug

  import Plug.Conn

  alias Oneiroi.Gaia
  alias OneiroiWeb.Controllers.Helpers

  @impl Plug
  def init(opts), do: {Keyword.fetch!(opts, :site), Keyword.fetch!(opts, :meaning)}

  @impl Plug
  def call(%{assigns: %{principal: %{account_id: id}}} = conn, opts) when is_binary(id) do
    if Gaia.operator?(id), do: conn, else: refuse(conn, opts)
  end

  def call(conn, opts), do: refuse(conn, opts)

  defp refuse(conn, {site, meaning}) do
    conn
    |> Helpers.problem(403, :not_an_operator, site, meaning)
    |> halt()
  end
end
