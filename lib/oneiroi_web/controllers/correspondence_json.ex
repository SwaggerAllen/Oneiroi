defmodule OneiroiWeb.CorrespondenceJSON do
  @moduledoc """
  The shapes the correspondence routes answer with (xenia, spec §6.6;
  apsu#49): a third party's message, a blocked identity, and a reply the
  resident drafted, each as `OneiroiWeb.CorrespondenceController`
  renders it. The correspondence routes test holds each answer to its
  schema, and the client's types are generated from these.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "CorrespondenceMessage" => message_schema(),
      "Block" => block_schema(),
      "Reply" => reply_schema()
    }
  end

  defp string, do: %Schema{type: :string}
  defp nullable_string, do: %Schema{type: :string, nullable: true}
  defp instant, do: %Schema{type: :string, format: :"date-time"}
  defp nullable_instant, do: %Schema{type: :string, format: :"date-time", nullable: true}

  defp object(title, description, required, properties) do
    %Schema{
      title: title,
      description: description,
      type: :object,
      additionalProperties: false,
      required: required,
      properties: properties
    }
  end

  defp message_schema do
    object(
      "CorrespondenceMessage",
      "Correspondence (xenia, spec §6.6): a third party's message; a blocked sender's keeps no name, subject or words.",
      ~w(number platform account external_id sender sender_name verified thread subject text
         sent_at received_at state read_at)a,
      %{
        number: %Schema{type: :integer},
        platform: string(),
        account: string(),
        external_id: string(),
        sender: string(),
        sender_name: nullable_string(),
        verified: %Schema{type: :boolean},
        thread: nullable_string(),
        subject: nullable_string(),
        text: nullable_string(),
        sent_at: instant(),
        received_at: instant(),
        state: %Schema{type: :string, enum: ~w(received blocked)},
        read_at: nullable_instant()
      }
    )
  end

  defp block_schema do
    object(
      "Block",
      "A blocked identity, and which party blocked it: only that party lifts it.",
      ~w(platform identity name note blocked_by blocked_at)a,
      %{
        platform: string(),
        identity: string(),
        name: nullable_string(),
        note: string(),
        blocked_by: %Schema{type: :string, enum: ~w(resident witness)},
        blocked_at: instant()
      }
    )
  end

  defp reply_schema do
    object(
      "Reply",
      "A reply the resident drafted: where it goes, the words, and its way through the gate to being sent.",
      ~w(number in_reply_to platform account thread to text state note drafted_at decided_at
         sent_at sent_by url superseded_by)a,
      %{
        number: %Schema{type: :integer},
        in_reply_to: %Schema{type: :integer, nullable: true},
        platform: string(),
        account: string(),
        thread: nullable_string(),
        to: string(),
        text: string(),
        state: %Schema{type: :string, enum: ~w(drafted approved declined sent superseded)},
        note: nullable_string(),
        drafted_at: instant(),
        decided_at: nullable_instant(),
        sent_at: nullable_instant(),
        sent_by: nullable_string(),
        url: nullable_string(),
        superseded_by: %Schema{
          type: :integer,
          nullable: true,
          description: "The newer draft that replaced this one (xenia#17)."
        }
      }
    )
  end
end
