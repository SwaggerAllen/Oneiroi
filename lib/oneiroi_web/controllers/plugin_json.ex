defmodule OneiroiWeb.PluginJSON do
  @moduledoc """
  The shapes the plugins page reads (brain#68, agathos-daimon#37), as
  `OneiroiWeb.PluginController.index/2` answers with them
  (`Oneiroi.Brain.plugins/1`): every plugin of the catalog with her state,
  and every proposal. Held to that answer by `OneiroiWeb.PluginsRouteTest`
  (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "PluginsData" => plugins_data(),
      "PluginEntry" => plugin_entry(),
      "PluginProposal" => plugin_proposal()
    }
  end

  defp plugins_data do
    %Schema{
      title: "PluginsData",
      description:
        "The plugins page: the catalog with her state, and every proposal, newest first.",
      type: :object,
      additionalProperties: false,
      required: [:plugins, :proposals],
      properties: %{
        plugins: %Schema{type: :array, items: ref("PluginEntry")},
        proposals: %Schema{type: :array, items: ref("PluginProposal")}
      }
    }
  end

  defp plugin_entry do
    %Schema{
      title: "PluginEntry",
      description:
        "A plugin, as the agreement shows it (brain#68, agathos-daimon#37): every memory slot is one, contract material.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(key name about tier place reads installed on carried_over changed_by changed_at)a,
      properties: %{
        key: %Schema{type: :string},
        name: %Schema{type: :string},
        about: %Schema{type: :string},
        tier: %Schema{type: :string, enum: ["first_party", "installable"]},
        place: %Schema{type: :string, description: "where in the context it sits: prefix or turn"},
        reads: %Schema{type: :array, items: %Schema{type: :string}},
        installed: %Schema{type: :boolean},
        on: %Schema{type: :boolean},
        carried_over: %Schema{type: :boolean},
        changed_by: %Schema{type: :string, nullable: true},
        changed_at: %Schema{type: :string, format: :"date-time", nullable: true},
        author: %Schema{type: :string, description: "an installable plugin's: who wrote it"},
        version: %Schema{type: :string, description: "an installable plugin's catalog version"},
        tokens: %Schema{type: :integer, description: "an installable plugin's section budget"},
        source: %Schema{
          type: :string,
          description: "an installable plugin's: where it comes from"
        },
        digest: %Schema{
          type: :string,
          description: "an installable plugin's: the catalog's digest now"
        },
        audit: %Schema{
          type: :object,
          additionalProperties: false,
          description:
            "an installed installable plugin's audit: the copies checked against the lockfile by content, a newer catalog version, and how often it was in her context",
          required: ~w(files pinned verified found update shown last_shown)a,
          properties: %{
            files: %Schema{type: :integer},
            pinned: %Schema{type: :string, nullable: true},
            verified: %Schema{type: :boolean},
            found: %Schema{type: :string, nullable: true},
            update: %Schema{type: :boolean},
            shown: %Schema{type: :integer},
            last_shown: %Schema{type: :string, format: :"date-time", nullable: true}
          }
        }
      }
    }
  end

  defp plugin_proposal do
    %Schema{
      title: "PluginProposal",
      description:
        "A proposed change to a plugin (agathos-daimon#37): by whom and why, and the other party's answer.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(resident_id number key tier change proposed_by note proposed_at agreed answer_note answered_by answered_at)a,
      properties: %{
        resident_id: %Schema{type: :string, format: :uuid},
        number: %Schema{type: :integer},
        key: %Schema{type: :string},
        tier: %Schema{type: :string, nullable: true},
        change: %Schema{type: :string, enum: ["install", "remove", "on", "off"]},
        proposed_by: %Schema{type: :string, enum: ["resident", "witness"]},
        note: %Schema{type: :string, nullable: true},
        proposed_at: %Schema{type: :string, format: :"date-time"},
        agreed: %Schema{type: :boolean, nullable: true},
        answer_note: %Schema{type: :string, nullable: true},
        answered_by: %Schema{type: :string, nullable: true},
        answered_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
