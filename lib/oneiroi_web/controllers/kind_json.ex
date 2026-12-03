defmodule OneiroiWeb.KindJSON do
  @moduledoc """
  The shapes the kinds page reads (seshat#51), as
  `OneiroiWeb.KindController.index/2` answers with them
  (`Oneiroi.Seshat.user_kinds/1`): every kind her library has, the
  system's and hers, with its gate, and the gate proposals. Held to that
  answer by `OneiroiWeb.PluginsRouteTest` (apsu#45, apsu#49).
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "KindsData" => kinds_data(),
      "KindEntry" => kind_entry(),
      "KindGateProposal" => kind_gate_proposal()
    }
  end

  defp kinds_data do
    %Schema{
      title: "KindsData",
      description: "Her document kinds and the gate proposals, newest first (seshat#51).",
      type: :object,
      additionalProperties: false,
      required: [:kinds, :proposals],
      properties: %{
        kinds: %Schema{type: :array, items: ref("KindEntry")},
        proposals: %Schema{type: :array, items: ref("KindGateProposal")}
      }
    }
  end

  defp kind_entry do
    %Schema{
      title: "KindEntry",
      description:
        "One of her document kinds (seshat#51): the system's, gated as hers, or her own.",
      type: :object,
      additionalProperties: false,
      required: ~w(kind label folder own approvable gated cites created_by updated_by)a,
      properties: %{
        kind: %Schema{type: :string},
        label: %Schema{type: :string},
        folder: %Schema{type: :string, nullable: true},
        own: %Schema{type: :boolean, description: "a kind of hers, not the system's"},
        approvable: %Schema{type: :boolean},
        gated: %Schema{type: :boolean, description: "a system kind whose gate may move"},
        cites: %Schema{type: :boolean},
        created_by: %Schema{type: :string, nullable: true},
        updated_by: %Schema{type: :string, nullable: true}
      }
    }
  end

  defp kind_gate_proposal do
    %Schema{
      title: "KindGateProposal",
      description:
        "A proposal to move a system kind's gate off (seshat#51), and the other party's answer.",
      type: :object,
      additionalProperties: false,
      required:
        ~w(number kind approvable proposed_by note proposed_at agree answered_by answer_note answered_at)a,
      properties: %{
        number: %Schema{type: :integer},
        kind: %Schema{type: :string},
        approvable: %Schema{type: :boolean},
        proposed_by: %Schema{type: :string, enum: ["resident", "witness"]},
        note: %Schema{type: :string, nullable: true},
        proposed_at: %Schema{type: :string, format: :"date-time"},
        agree: %Schema{type: :boolean, nullable: true},
        answered_by: %Schema{type: :string, nullable: true},
        answer_note: %Schema{type: :string, nullable: true},
        answered_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    }
  end

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
end
