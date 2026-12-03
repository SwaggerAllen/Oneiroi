defmodule OneiroiWeb.ApiSpec do
  @moduledoc "The OpenAPI document the client generates from (spec §2.1): derived from the router, served at /v1/openapi.json."
  @behaviour OpenApiSpex.OpenApi

  alias OpenApiSpex.{Components, Info, OpenApi, Paths}

  # No `servers`: paths resolve relative to the document's own URL, which
  # is the one the client fetched it from, and naming the endpoint here
  # closed a cycle (the endpoint mounts this document).
  @impl OpenApiSpex.OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: "Oneiroi", version: "0.1.0"},
      paths: Paths.from_router(OneiroiWeb.Router),
      components: %Components{schemas: schemas()}
    }
    |> OpenApiSpex.resolve_schema_modules()
  end

  @doc """
  Every named schema the shape modules carry (apsu#45, apsu#49): each
  `OneiroiWeb.*JSON` module exporting `schemas/0`, found on the
  application's module list rather than named here, so a controller's
  shapes join the document by existing and this module holds no edge to
  any of them. A name two modules both claim raises, naming both.
  """
  @spec schemas() :: %{String.t() => OpenApiSpex.Schema.t()}
  def schemas do
    Enum.reduce(shapes(), %{}, fn module, acc ->
      Map.merge(acc, module.schemas(), fn name, _a, _b ->
        raise ArgumentError, "schema #{name} is claimed twice (#{inspect(module)} and another)"
      end)
    end)
  end

  @doc "The modules that build a response and carry its schema, in name order."
  @spec shapes() :: [module()]
  def shapes do
    _loaded = Application.load(:oneiroi)

    for module <- Application.spec(:oneiroi, :modules) || [],
        shape?(module),
        do: module
  end

  defp shape?(module) do
    name = Atom.to_string(module)

    String.starts_with?(name, "Elixir.OneiroiWeb.") and String.ends_with?(name, "JSON") and
      Code.ensure_loaded?(module) and function_exported?(module, :schemas, 0)
  end
end
