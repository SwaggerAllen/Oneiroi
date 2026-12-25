defmodule Oneiroi.Seshat.Annotations do
  @moduledoc """
  The corrections beside a record (seshat#136, #141): what a read of a
  journal row, a scene, a message, a letter or an imported original
  shows beside its words, which never change. Read off the filings'
  rows, with the subject's current labels for legacy day annotations.
  """

  use Boundary,
    deps: [
      Oneiroi.Kumbukumbu,
      Oneiroi.Seshat
    ],
    exports: []

  use Oneiroi.Subsystem, system: :seshat, slug: :annotations

  import Ecto.Query, only: [from: 2]

  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Annotations.DayDomains
  alias Oneiroi.Seshat.Annotations.Effect
  alias Oneiroi.Seshat.Store.MemoryFiling

  @doc "Every correction filed on `subject`, oldest first."
  @spec of(String.t(), String.t()) :: [MemoryFiling.t()]
  def of(resident_id, subject) do
    Scope.resident(resident_id, fn ->
      Repo.all(
        from(f in MemoryFiling,
          where:
            f.resident_id == ^resident_id and f.subject == ^subject and f.kind == "correction",
          order_by: [asc: f.number]
        )
      )
    end)
  end

  @doc "Every correction filed on a subject starting `prefix`, by subject: a day's rows at once."
  @spec under(String.t(), String.t()) :: %{String.t() => [MemoryFiling.t()]}
  def under(resident_id, prefix) do
    like = String.replace(prefix, ~r/[\\%_]/, "\\\\\\0") <> "%"

    Scope.resident(resident_id, fn ->
      Repo.all(
        from(f in MemoryFiling,
          where:
            f.resident_id == ^resident_id and like(f.subject, ^like) and
              f.kind == "correction",
          order_by: [asc: f.number]
        )
      )
    end)
    |> DayDomains.resolve(resident_id)
    |> Enum.group_by(& &1.subject)
  end

  @doc "A line for each correction of `subject`."
  @spec lines(String.t(), String.t()) :: [String.t()]
  def lines(resident_id, subject), do: Enum.map(of(resident_id, subject), &line/1)

  def rendered(f) do
    line(f)
    |> String.replace_prefix(
      "Correction #{f.number} ",
      "Correction [#{Effect.domain(Effect.of(f))}] "
    )
    |> String.replace(~r/[\r\n]+/, " ")
  end

  def strip(id, path, text), do: day(id, path, text, :outside, nil)

  def for_room(id, subject, room, visible) do
    for f <- DayDomains.resolve(of(id, subject), id),
        room != :outside,
        visible.(f, room),
        do: line(f)
  end

  def day(id, path, text, room, visible) do
    if String.starts_with?(path, ["journal/", "scenes/"]) and
         String.contains?(text, "_Annotated: Correction ") do
      prefix =
        String.replace(
          Path.rootname(path),
          ~r/^(journal|scenes)\/(\d{4}-\d{2}-\d{2})-\d+$/,
          "\\1/\\2"
        )

      notes =
        under(id, prefix <> "#")
        |> Map.values()
        |> List.flatten()

      Enum.reduce(notes, text, fn f, body ->
        show(f, body, room != :outside and visible.(f, room))
      end)
    else
      text
    end
  end

  # A pinned copy can still hold the original numbered, multiline
  # annotation, or a label from before the subject was reclassified.
  defp show(f, body, visible) do
    numbered = Regex.escape(line(f))

    words =
      line(f)
      |> String.replace_prefix("Correction #{f.number} ", "")
      |> String.replace(~r/[\r\n]+/, " ")
      |> Regex.escape()

    pattern =
      ~r/^((?:(?:  )?- )?)_Annotated: (?:#{numbered}|Correction \[[^\n]*?\] #{words})_(\n|\z)/m

    if visible do
      Regex.replace(pattern, body, fn _, prefix, ending ->
        "#{prefix}_Annotated: #{line(f)}_#{ending}"
      end)
    else
      Regex.replace(pattern, body, "")
    end
  end

  @doc "One correction as a line beside the record: when, why, and the words it corrects."
  @spec line(map()) :: String.t()
  def line(f) do
    day = f.filed_at |> DateTime.to_date() |> Date.to_iso8601()
    reason = if f.other, do: "other: #{f.other}", else: String.replace(f.reason, "_", " ")
    "Correction #{f.number} (#{day}, #{reason}): “#{f.old}” should read “#{f.new}”."
  end
end
