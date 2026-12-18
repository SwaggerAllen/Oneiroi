defmodule OneiroiWeb.MailJSON do
  @moduledoc """
  The shape the house letters route answers with (kumbukumbu#44; apsu#49):
  a letter as `OneiroiWeb.MemoryController.letters/2` renders it, whole or,
  sealed to two residents the witness is not, its envelope alone
  (kumbukumbu#93). The memory test holds the answer to it, and the
  client's `HouseLetter` is generated from it.
  """

  alias OpenApiSpex.Schema

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas, do: %{"HouseLetter" => letter_schema()}

  defp letter_schema do
    %Schema{
      title: "HouseLetter",
      description:
        "A house letter (kumbukumbu#44): the work log between the resident's conversations, addressed by name; `read_by` names the conversations that read it; `noticed_as` is the number of the notice that reported it as a late answer to an ended run (kumbukumbu#144); `meant_for` is what a letter the redirect delivered to her chat was meant for, in her letter list's words (kumbukumbu#166).",
      type: :object,
      additionalProperties: false,
      required: ~w(sealed number from to in_reply_to text keepsake sent_at read_by read_at
                   noticed_as meant_for origin origin_words)a,
      properties: %{
        sealed: %Schema{
          type: :boolean,
          description:
            "Sealed to two residents, and you are not one of them: its envelope alone (kumbukumbu#93)."
        },
        number: %Schema{type: :integer},
        from: %Schema{type: :string},
        to: %Schema{type: :string},
        in_reply_to: %Schema{type: :integer, nullable: true},
        text: %Schema{
          type: :string,
          nullable: true,
          description:
            "Null on a sealed letter's envelope (kumbukumbu#93): from, to and when alone."
        },
        use_citations: %Schema{type: :array, items: %Schema{type: :string}},
        keepsake: %Schema{type: :string, nullable: true},
        sent_at: %Schema{type: :string, format: :"date-time"},
        read_by: %Schema{type: :array, items: %Schema{type: :string}},
        read_at: %Schema{type: :string, format: :"date-time", nullable: true},
        noticed_as: %Schema{
          type: :integer,
          nullable: true,
          description:
            "The number of the notice that reported this late answer to an ended run, derived on each read from the notices; null before the notice, for every other letter and on a sealed letter's envelope (kumbukumbu#144)."
        },
        meant_for: %Schema{
          type: :string,
          nullable: true,
          description:
            "What a letter delivered to her Oneiroi chat because the work run it was addressed to had ended was meant for, rendered by the server in her letter list's words: `meant for “<title>” (task #<task>, activity <act>), which had ended`. Derived on each read from what the redirect recorded at send; never the run's session key; null for every letter the redirect did not touch, for one written before it recorded this, and on a sealed letter's envelope (kumbukumbu#166)."
        },
        origin: %Schema{
          type: :string,
          enum: ~w(own witness housemate house platform),
          description: "Who it is from, said plainly (kumbukumbu#76)."
        },
        origin_words: %Schema{type: :string}
      }
    }
  end
end
