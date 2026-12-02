defmodule OneiroiWeb.Plugs.Witnessed do
  @moduledoc """
  Halts with 404 unless the request's account witnesses the resident
  its path names (`:id`); an adapter's token never does.

  Each controller names its own site, `plug(OneiroiWeb.Plugs.Witnessed,
  site: :agathos_daimon_web_<controller>_not_witnessed)`, so a refusal
  still reads off to the controller that made it, as it did when each
  carried its own copy of this. The `error_site` audit reads the site
  at that `plug` line, the one place it is written.
  """
  @behaviour Plug

  import Plug.Conn

  alias Oneiroi.AgathosDaimon.Error
  alias OneiroiWeb.Controllers.Helpers

  @impl Plug
  def init(opts), do: Keyword.fetch!(opts, :site)

  @impl Plug
  def call(%Plug.Conn{params: %{"id" => id}} = conn, site) do
    if Helpers.witnesses?(conn, id), do: conn, else: refuse(conn, site)
  end

  defp refuse(conn, site) do
    # The site is the controller's `plug` line's, and the audit reads it there.
    # oneiroi:allow error_site
    error = Error.new(:agathos_daimon_not_witnessed, site)

    conn
    |> Helpers.error(404, error)
    |> halt()
  end
end
