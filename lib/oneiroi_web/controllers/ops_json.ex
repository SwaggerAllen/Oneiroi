defmodule OneiroiWeb.OpsJSON do
  @moduledoc """
  The shapes the operator's resident routes answer with: every resident,
  platform-wide (apsu#53), and a verify of a resident's snapshot and its
  rebuild (apsu#52, agathos-daimon#70, #71), as `OneiroiWeb.OpsController` renders them. Facts about the
  snapshot (versions, counts, milliseconds, which field differs and by
  how much), never a resident's words; and a verify or rebuild of her
  house letters (apsu#54, kumbukumbu#130), numbers and counts alone. The
  client's types are generated from these.
  """

  alias OpenApiSpex.{Reference, Schema}

  @doc "The named schemas this module's shapes are, for the document's `components`."
  @spec schemas() :: %{String.t() => Schema.t()}
  def schemas do
    %{
      "SnapshotState" => state_schema(),
      "SnapshotDifference" => difference_schema(),
      "SnapshotVerify" => verify_schema(),
      "SnapshotRebuild" => rebuild_schema(),
      "OpsResident" => resident_schema(),
      "OpsResidents" => residents_schema(),
      "LetterRepair" => letters_schema()
    }
  end

  @doc "A verify or rebuild of her house letters (apsu#54, kumbukumbu#130), as the route renders it."
  @spec letters(map()) :: map()
  def letters(r),
    do:
      Map.take(
        r,
        ~w(resident_id mode letters reads left_to_projector rows_before rows_after stale missing differing matches ms)a
      )

  @doc "A verify's answer, as the route renders it."
  @spec verify(map()) :: map()
  def verify(v),
    do: Map.take(v, ~w(resident_id snapshot head events_folded ms matches differences)a)

  @doc "A rebuild's answer, as the route renders it."
  @spec rebuild(map()) :: map()
  def rebuild(r), do: Map.take(r, ~w(resident_id previous recorded_version events_folded ms)a)

  defp ref(name), do: %Reference{"$ref": "#/components/schemas/" <> name}
  defp string, do: %Schema{type: :string}
  defp integer, do: %Schema{type: :integer}
  defp boolean, do: %Schema{type: :boolean}
  defp nullable(type), do: %Schema{type: type, nullable: true}

  defp object(required, properties, title, description) do
    %Schema{
      type: :object,
      additionalProperties: false,
      required: required,
      properties: properties,
      title: title,
      description: description
    }
  end

  defp state_schema do
    object(
      ~w(present version decodes)a,
      %{
        present: boolean(),
        version: nullable(:integer),
        decodes: boolean(),
        error: nullable(:string)
      },
      "SnapshotState",
      "A resident's saved snapshot as the aggregate would read it: whether there is one, its version (null when absent or it does not decode), whether it decodes, and if not which field failed and how, never its bytes."
    )
  end

  defp difference_schema do
    object(
      ~w(field detail)a,
      %{field: string(), detail: string()},
      "SnapshotDifference",
      "One field of the snapshot that is not the state rebuilt from her stream: its name, and the difference in shape and size alone (\"letters: 412 entries rebuilt, 410 in snapshot\")."
    )
  end

  defp verify_schema do
    object(
      ~w(resident_id snapshot head events_folded ms matches differences)a,
      %{
        resident_id: string(),
        snapshot: ref("SnapshotState"),
        head: integer(),
        events_folded: integer(),
        ms: integer(),
        matches: nullable(:boolean),
        differences: %Schema{type: :array, items: ref("SnapshotDifference")}
      },
      "SnapshotVerify",
      "A verify of her snapshot (agathos-daimon#70): rebuilt from her whole stream in memory, nothing written. `matches` is null when there is no snapshot or it does not decode."
    )
  end

  defp resident_schema do
    object(
      ~w(id name household witness snapshotted)a,
      %{
        id: string(),
        name: string(),
        household: nullable(:string),
        witness: nullable(:string),
        snapshotted: boolean()
      },
      "OpsResident",
      "One resident as the operator's list names her (apsu#53): her id and name, her household's name (null when she is in none, or it has no name yet), her witness's display name (null with no witness), and whether the resident aggregate is snapshotted here, so her snapshot can be verified and rebuilt; never her content."
    )
  end

  defp residents_schema do
    object(
      ~w(residents)a,
      %{residents: %Schema{type: :array, items: ref("OpsResident")}},
      "OpsResidents",
      "Every resident on the platform, by household then name (apsu#53)."
    )
  end

  defp letters_schema do
    numbers = %Schema{type: :array, items: integer()}

    object(
      ~w(resident_id mode letters reads left_to_projector rows_before rows_after stale missing differing matches ms)a,
      %{
        resident_id: string(),
        mode: %Schema{type: :string, enum: ["verify", "rebuild"]},
        letters: integer(),
        reads: integer(),
        left_to_projector: integer(),
        rows_before: integer(),
        rows_after: integer(),
        stale: numbers,
        missing: numbers,
        differing: numbers,
        matches: boolean(),
        ms: integer()
      },
      "LetterRepair",
      "Her house letters folded again from her memory stream (kumbukumbu#130): the letters and reads folded, the events left to the projector that had not folded them yet, her rows before and after, the rows with no event (`stale`), the events with no row (`missing`) and the rows the fold writes otherwise (`differing`), by number; `matches` when all three are empty. A verify rolls the fold back and writes nothing; a rebuild keeps it. Numbers and counts, never a letter's words."
    )
  end

  defp rebuild_schema do
    object(
      ~w(resident_id previous recorded_version events_folded ms)a,
      %{
        resident_id: string(),
        previous: ref("SnapshotState"),
        recorded_version: nullable(:integer),
        events_folded: integer(),
        ms: integer()
      },
      "SnapshotRebuild",
      "A rebuild of her snapshot (agathos-daimon#71): what was there before, the version recorded at her head (null for an empty stream), the events folded and the time taken."
    )
  end
end
