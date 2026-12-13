defmodule OneiroiWeb.CoderJSON do
  @moduledoc """
  Her coders' roles as the Settings card and the kit read them
  (sunna#218): primary, secondaries, fallback, cap, whether her witness
  ever set them, which runtimes are attached, which secondaries are
  limited, and how many runs are going. The client's types are generated
  from the schemas here (apsu#45, apsu#49).
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu
  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas,
    do: %{
      "Coders" => coders(),
      "CoderLimit" => limit(),
      "CodersSet" => coders_set(),
      "CoderLimitClear" => limit_clear()
    }

  @doc "The roles of resident `id`, with what is attached and running."
  @spec show(String.t()) :: map()
  def show(id) do
    c = AgathosDaimon.coders(id)

    %{
      primary: c.primary,
      secondaries: c.secondaries,
      fallback: c.fallback,
      cap: c.cap,
      set: c.set,
      attached:
        Enum.filter(AgathosDaimon.coder_runtimes(), &Kumbukumbu.runtime_attached?(id, &1)),
      limited:
        c.limited
        |> Enum.map(fn {runtime, l} ->
          %{runtime: runtime, reset: l.reset, since: l.since, delegation_id: l.delegation_id}
        end)
        |> Enum.sort_by(& &1.runtime),
      running: length(Kumbukumbu.open_delegations(id))
    }
  end

  defp runtimes(description),
    do: %Schema{type: :array, items: %Schema{type: :string}, description: description}

  defp coders do
    %Schema{
      title: "Coders",
      description:
        "Her coder's roles (sunna#218): which runtime is primary and which secondary, the automatic fallback switch, the cap on secondary runs at once, whether her witness set them, which runtimes are attached, each limited secondary and how many delegated runs are going.",
      type: :object,
      additionalProperties: false,
      required: ~w(primary secondaries fallback cap set attached limited running)a,
      properties: %{
        primary: %Schema{
          type: :string,
          nullable: true,
          description:
            "The runtime the queue hands her code steps to; null with no coder attached."
        },
        secondaries: runtimes("The runtime her primary hands runs to, or none: at most one."),
        fallback: %Schema{
          type: :boolean,
          description: "Whether her primary does the work itself while the secondary is limited."
        },
        cap: %Schema{type: :integer, description: "The most secondary runs at once."},
        set: %Schema{
          type: :boolean,
          description: "False while the roles are derived from registration order."
        },
        attached: runtimes("The coder runtimes that have opened a conversation of hers."),
        limited: %Schema{
          type: :array,
          items: %Reference{"$ref": "#/components/schemas/CoderLimit"},
          description: "Each limited secondary, in runtime order."
        },
        running: %Schema{type: :integer, description: "Her delegated runs going now."}
      }
    }
  end

  defp limit do
    %Schema{
      title: "CoderLimit",
      description:
        "A secondary held back by its own usage limit (sunna#218): since when, its reset if one was given, and the run that hit it if one did.",
      type: :object,
      additionalProperties: false,
      required: ~w(runtime reset since delegation_id)a,
      properties: %{
        runtime: %Schema{type: :string},
        reset: %Schema{
          type: :string,
          format: :"date-time",
          nullable: true,
          description:
            "When the limit lifts; null when none was given, until her witness clears it."
        },
        since: %Schema{type: :string, format: :"date-time"},
        delegation_id: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp coders_set do
    %Schema{
      title: "CodersSet",
      description:
        "The whole record her witness saves (sunna#218): primary, at most one secondary (not the primary), fallback, cap 1 to 16; each bad value refused by name.",
      type: :object,
      additionalProperties: false,
      required: ~w(primary secondaries fallback cap)a,
      properties: %{
        primary: %Schema{type: :string},
        secondaries: runtimes("At most one, never the primary."),
        fallback: %Schema{type: :boolean},
        cap: %Schema{type: :integer, minimum: 1, maximum: 16}
      }
    }
  end

  defp limit_clear do
    %Schema{
      title: "CoderLimitClear",
      description: "The limited secondary her witness clears before its reset (sunna#218).",
      type: :object,
      additionalProperties: false,
      required: ~w(runtime)a,
      properties: %{runtime: %Schema{type: :string}}
    }
  end
end
