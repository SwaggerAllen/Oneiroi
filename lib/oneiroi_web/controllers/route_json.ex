defmodule OneiroiWeb.RouteJSON do
  @moduledoc """
  The shapes the routes page reads (xenia#19), as
  `OneiroiWeb.RouteController.index/2` answers with them: every route,
  the built-ins then hers, with whether it can fire; her runs; the
  profiles with their routes; and the kinds a route of hers may land in.
  Held to that answer by `OneiroiWeb.PluginsRouteTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "RoutesData" => routes_data(),
      "RouteEntry" => route_entry(),
      "ProfileEntry" => profile_entry(),
      "RouteRun" => route_run()
    }
  end

  defp routes_data do
    %Schema{
      title: "RoutesData",
      description:
        "Routes and profiles (xenia#19): every way into or out of the house, each bound to one profile; a profile is a signed-in context on one origin, the witness's to make and revoke, never a credential here.",
      type: :object,
      additionalProperties: false,
      required: [:routes, :runs, :profiles, :landing],
      properties: %{
        routes: %Schema{type: :array, items: ref("RouteEntry")},
        runs: %Schema{type: :array, items: ref("RouteRun")},
        profiles: %Schema{type: :array, items: ref("ProfileEntry")},
        landing: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "the kinds a route of hers may land in"
        }
      }
    }
  end

  defp route_entry do
    %Schema{
      title: "RouteEntry",
      description:
        "A route (xenia#19): a source or a sink, bound to one profile, with whether it can fire and, when it cannot, why. Hers carry their prompt and who wrote them.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(key label direction profile kind thread_key cadence runner built_in state why)a,
      properties: %{
        key: %Schema{type: :string},
        label: %Schema{type: :string},
        direction: %Schema{type: :string, enum: ["source", "sink"]},
        profile: %Schema{type: :string},
        kind: %Schema{type: :string},
        thread_key: %Schema{type: :string},
        cadence: %Schema{type: :string},
        runner: %Schema{type: :string},
        built_in: %Schema{type: :boolean},
        state: %Schema{type: :string, enum: ["ready", "unable"]},
        why: %Schema{type: :string, nullable: true},
        prompt: %Schema{type: :string, description: "hers alone: what the reader is to do"},
        created_by: %Schema{type: :string, nullable: true},
        updated_by: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp profile_entry do
    %Schema{
      title: "ProfileEntry",
      description:
        "A profile (xenia#19): its origin, whom it is signed in as, the reader's browser folder, the sites it reaches, its connector, whether it is revoked, and the routes bound to it.",
      type: :object,
      additionalProperties: false,
      required: ~w(key label origin signed_in_as browser sites connector seeded revoked routes)a,
      properties: %{
        key: %Schema{type: :string},
        label: %Schema{type: :string},
        origin: %Schema{type: :string, nullable: true},
        signed_in_as: %Schema{type: :string, nullable: true},
        browser: %Schema{type: :string, nullable: true},
        sites: %Schema{type: :array, items: %Schema{type: :string}},
        connector: %Schema{type: :string, nullable: true},
        seeded: %Schema{type: :boolean},
        revoked: %Schema{type: :boolean},
        routes: %Schema{type: :array, items: %Schema{type: :string}}
      }
    }
  end

  defp route_run do
    %Schema{
      title: "RouteRun",
      description: "A run of a route of hers (xenia#19): asked, then landed or failed.",
      type: :object,
      additionalProperties: false,
      required: ~w(number key state note asked_by asked_at path reason done_at)a,
      properties: %{
        number: %Schema{type: :integer},
        key: %Schema{type: :string},
        state: %Schema{type: :string, enum: ["open", "landed", "failed"]},
        note: %Schema{type: :string, nullable: true},
        asked_by: %Schema{type: :string, nullable: true},
        asked_at: %Schema{type: :string, format: :"date-time"},
        path: %Schema{type: :string, nullable: true},
        reason: %Schema{type: :string, nullable: true},
        done_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
