defmodule OneiroiWeb do
  @moduledoc """
  The web layer's boundary and use-macros: the endpoint, the router, the
  plugs and the JSON controllers of `/v1`. It reaches the core's exports
  and nothing under `Oneiroi.*` reaches it except the application root.
  """
  use Boundary,
    deps: [
      Oneiroi,
      Oneiroi.Brain.SafeWord,
      Oneiroi.Gaia,
      Oneiroi.SimaQian,
      Oneiroi.AgathosDaimon,
      Oneiroi.Ethos,
      Oneiroi.Nisaba,
      Oneiroi.Kumbukumbu,
      Oneiroi.Brain,
      Oneiroi.Eunomia,
      Oneiroi.Glitnir,
      Oneiroi.Kvasir,
      Oneiroi.Seshat,
      Oneiroi.HuginnMuninn,
      Oneiroi.Janus,
      Oneiroi.Sunna,
      Oneiroi.Truss,
      Oneiroi.Xenia,
      OpenApiSpex,
      OpenApiSpex.Plug.PutApiSpec,
      OpenApiSpex.Plug.RenderSpec,
      Phoenix,
      Phoenix.Channel,
      Phoenix.PubSub,
      Phoenix.Socket,
      Phoenix.Token,
      Plug,
      # Metrics (apsu#25): the PromEx module and its plugin live here.
      PromEx,
      Telemetry.Metrics
    ],
    exports: [Endpoint, UserSocket]

  @doc "The router macros: `use OneiroiWeb, :router`."
  def router do
    quote do
      use Phoenix.Router, helpers: false

      import Plug.Conn
      import Phoenix.Controller
    end
  end

  @doc "Controller helpers: `use OneiroiWeb, :controller`."
  def controller do
    quote do
      use Phoenix.Controller, formats: [:json]
      use OpenApiSpex.ControllerSpecs

      import Plug.Conn
      import OneiroiWeb.Controllers.Helpers
    end
  end

  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
