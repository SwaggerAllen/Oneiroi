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
      "CoderLimitClear" => limit_clear(),
      "CoderSettings" => settings(),
      "CoderSettingsSet" => settings_set(),
      "CoderSettingsRead" => settings_read(),
      "CoderSettingsReadAnswer" => settings_read_answer(),
      "CoderFallback" => fallback(),
      "CoderFallbackRecord" => fallback_record()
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
      running: length(Kumbukumbu.open_delegations(id)),
      settings: AgathosDaimon.coder_settings(id)
    }
  end

  @doc "A read's answer to her coder's command (sunna#222): every runtime's settings, the ids kept, when."
  @spec read(map()) :: map()
  def read(%{settings: settings, acknowledged: ids, read_at: at}),
    do: %{settings: settings, acknowledged: ids, read_at: at}

  defp runtimes(description),
    do: %Schema{type: :array, items: %Schema{type: :string}, description: description}

  defp coders do
    %Schema{
      title: "Coders",
      description:
        "Her coder's roles (sunna#218): which runtime is primary and which secondary, the automatic fallback switch, the cap on secondary runs at once, whether her witness set them, which runtimes are attached, each limited secondary and how many delegated runs are going.",
      type: :object,
      additionalProperties: false,
      required: ~w(primary secondaries fallback cap set attached limited running settings)a,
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
        running: %Schema{type: :integer, description: "Her delegated runs going now."},
        settings: %Schema{
          type: :array,
          items: %Reference{"$ref": "#/components/schemas/CoderSettings"},
          description:
            "Her coder's settings, one entry a coder runtime, in runtime order (sunna#222)."
        }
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

  defp permissions,
    do: %Schema{
      type: :string,
      enum: ["auto", "ask"],
      description: "Auto: nothing asks; Ask me: the runtime's own approvals ask (sunna#222)."
    }

  defp model(description),
    do: %Schema{type: :string, nullable: true, maxLength: 100, description: description}

  defp network,
    do: %Schema{
      type: :boolean,
      nullable: true,
      description: "Network in the sandbox: Codex's alone, null for any other runtime."
    }

  defp settings do
    %Schema{
      title: "CoderSettings",
      description:
        "Her coder's settings for one runtime (sunna#222), the defaults filled in, with when her witness set them, the last good read by her coder's commands, whether a setting changed since, and the fallbacks reported.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(runtime permissions primary_model secondary_model network set_at last_read changed_since_read fallbacks)a,
      properties: %{
        runtime: %Schema{type: :string},
        permissions: permissions(),
        primary_model: model("The primary's model; null for the runtime's own default."),
        secondary_model:
          model(
            "A secondary's model when the primary names none; null for the runtime's own default."
          ),
        network: network(),
        set_at: %Schema{type: :string, format: :"date-time", nullable: true},
        last_read: %Schema{
          type: :object,
          nullable: true,
          additionalProperties: false,
          required: ~w(by at)a,
          properties: %{
            by: %Schema{type: :string, enum: ["launcher", "delegate"]},
            at: %Schema{type: :string, format: :"date-time"}
          }
        },
        changed_since_read: %Schema{
          type: :boolean,
          description: "Set since the last good read: it applies at the next start."
        },
        fallbacks: %Schema{
          type: :array,
          items: %Reference{"$ref": "#/components/schemas/CoderFallback"},
          description: "The fallbacks the starts reported, newest first, at most ten."
        }
      }
    }
  end

  defp fallback do
    %Schema{
      title: "CoderFallback",
      description:
        "A start that could not read the platform and ran on the cache or the defaults, as the next good read reported it (sunna#222).",
      type: :object,
      additionalProperties: false,
      required: ~w(id at command used reason mode reported_at)a,
      properties: %{
        id: %Schema{type: :string},
        at: %Schema{type: :string, description: "When it happened, the machine's clock."},
        command: %Schema{type: :string, enum: ["launcher", "delegate"]},
        used: %Schema{type: :string, enum: ["cache", "defaults"]},
        reason: %Schema{type: :string, enum: ["unreachable", "refused", "malformed"]},
        mode: %Schema{type: :string, nullable: true, enum: ["auto", "ask", nil]},
        reported_at: %Schema{type: :string, format: :"date-time"}
      }
    }
  end

  defp settings_set do
    %Schema{
      title: "CoderSettingsSet",
      description:
        "One runtime's settings her witness saves (sunna#222), the whole set; each bad value refused by name.",
      type: :object,
      additionalProperties: false,
      required: ~w(permissions primary_model secondary_model)a,
      properties: %{
        permissions: permissions(),
        primary_model: model("Null for the runtime's own default."),
        secondary_model: model("Null for the runtime's own default."),
        network: network()
      }
    }
  end

  defp fallback_record do
    %Schema{
      title: "CoderFallbackRecord",
      description: "A fallback the kit kept, as a read carries it (sunna#222).",
      type: :object,
      required: ~w(id at command runtime used reason)a,
      properties: %{
        id: %Schema{type: :string},
        at: %Schema{type: :string},
        command: %Schema{type: :string, enum: ["launcher", "delegate"]},
        runtime: %Schema{type: :string},
        used: %Schema{type: :string, enum: ["cache", "defaults"]},
        reason: %Schema{type: :string, enum: ["unreachable", "refused", "malformed"]},
        mode: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp settings_read do
    %Schema{
      title: "CoderSettingsRead",
      description:
        "A read by her coder's launcher or delegate (sunna#222): which command, the runtime it starts, and the fallback records not yet reported.",
      type: :object,
      required: ~w(command runtime)a,
      properties: %{
        command: %Schema{type: :string, enum: ["launcher", "delegate"]},
        runtime: %Schema{type: :string},
        fallbacks: %Schema{
          type: :array,
          items: %Reference{"$ref": "#/components/schemas/CoderFallbackRecord"}
        }
      }
    }
  end

  defp settings_read_answer do
    %Schema{
      title: "CoderSettingsReadAnswer",
      description:
        "Every runtime's settings, the defaults filled in, the fallback ids now kept (the kit deletes those), and when.",
      type: :object,
      additionalProperties: false,
      required: ~w(settings acknowledged read_at)a,
      properties: %{
        settings: %Schema{
          type: :object,
          additionalProperties: %Schema{
            type: :object,
            additionalProperties: false,
            required: ~w(permissions primary_model secondary_model network)a,
            properties: %{
              permissions: permissions(),
              primary_model: model("Null for the runtime's own default."),
              secondary_model: model("Null for the runtime's own default."),
              network: network()
            }
          }
        },
        acknowledged: %Schema{type: :array, items: %Schema{type: :string}},
        read_at: %Schema{type: :string, format: :"date-time"}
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
