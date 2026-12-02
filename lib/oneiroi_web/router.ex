defmodule OneiroiWeb.Router do
  @moduledoc """
  The HTTP router, composed (apsu#44): the pipelines and the scopes are
  written here, and every route in them is a system's, declared in
  `OneiroiWeb.Routes.<System>` and laid in by `OneiroiWeb.Routes.compose/1`
  in roster order. A route is added, moved or removed in its system's
  declaration, never here.
  """
  use OneiroiWeb, :router

  require OneiroiWeb.Routes

  # CSRF for the cookie session is `OneiroiWeb.Plugs.Origin`, which refuses
  # every mutation without a bearer token unless it carries the endpoint's
  # own Origin; `OneiroiWeb.ContractTest` proves it. A token form would add
  # a round trip for the client and protect nothing the Origin check does not.
  # sobelow_skip ["Config.CSRF"]
  pipeline :api do
    plug(:accepts, ["json"])
    plug(:fetch_session)
    plug(OneiroiWeb.Plugs.SecureHeaders)
    plug(OneiroiWeb.Plugs.Authenticate)
    plug(OneiroiWeb.Plugs.Origin)
  end

  pipeline :witness do
    plug(OneiroiWeb.Plugs.RequirePrincipal)
    # A malformed number in the path is refused by name here (apsu#43),
    # after the principal, so a stranger is still told 401 first.
    plug(OneiroiWeb.Plugs.Ids)
  end

  # The adapter contract's MCP server (spec §8): bearer only, no cookie
  # and so no Origin check, JSON-RPC over POST.
  pipeline :mcp do
    plug(:accepts, ["json"])
    plug(OneiroiWeb.Plugs.SecureHeaders)
    plug(OneiroiWeb.Plugs.Authenticate)
  end

  # The payment provider's webhook (nisaba#23) and Gitea's (sima-qian#59):
  # no session, no bearer and no Origin, since neither sends one; the
  # signature is the check.
  pipeline :webhook do
    plug(:accepts, ["json"])
    plug(OneiroiWeb.Plugs.SecureHeaders)
  end

  # Public and holding nothing of anyone's: setting a resident up on a
  # Mac (dioscuri#8), the bootstrap and its kit.
  scope "/", OneiroiWeb do
    OneiroiWeb.Routes.compose(:public)
  end

  scope "/mcp", OneiroiWeb do
    pipe_through(:mcp)
    OneiroiWeb.Routes.compose(:mcp)
  end

  scope "/v1", OneiroiWeb do
    pipe_through(:webhook)
    OneiroiWeb.Routes.compose(:webhook)
  end

  # `/v1` is the JSON API (spec §2). Which token may call what is asserted
  # exactly per role in `OneiroiWeb.ContractTest`.
  scope "/v1" do
    pipe_through(:api)
    get("/openapi.json", OpenApiSpex.Plug.RenderSpec, [])
  end

  scope "/v1", OneiroiWeb do
    pipe_through(:api)
    OneiroiWeb.Routes.compose(:open)

    scope "/" do
      pipe_through(:witness)
      OneiroiWeb.Routes.compose(:witness)
    end
  end
end
