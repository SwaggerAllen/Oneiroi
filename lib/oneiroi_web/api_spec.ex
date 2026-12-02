defmodule OneiroiWeb.ApiSpec do
  @moduledoc "The OpenAPI document the client generates from (spec §2.1): derived from the router, served at /v1/openapi.json."
  @behaviour OpenApiSpex.OpenApi

  alias OpenApiSpex.{Components, Info, OpenApi, Paths}

  # The modules that build a response and carry its schema (apsu#45);
  # their named schemas are the document's `components`, and the
  # client's generated types are rendered from them.
  @shapes [OneiroiWeb.ConversationJSON]

  # No `servers`: paths resolve relative to the document's own URL, which
  # is the one the client fetched it from, and naming the endpoint here
  # closed a cycle (the endpoint mounts this document).
  @impl OpenApiSpex.OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: "Oneiroi", version: "0.1.0"},
      paths: Paths.from_router(OneiroiWeb.Router),
      components: %Components{schemas: Enum.reduce(@shapes, %{}, &Map.merge(&2, &1.schemas()))}
    }
    |> OpenApiSpex.resolve_schema_modules()
  end
end
