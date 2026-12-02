defmodule Oneiroi.AgathosDaimon.Resident.Soul do
  @moduledoc """
  The soul lines (spec §6.17, P39), a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the verdict a
  write of `SOUL.md` makes on the live lines, and her annotation of one
  (agathos-daimon#55).

  Writes `soul`; reads `sequences` for the `soul` numbers it mints. The
  identity files' part (`Resident.Files`) calls `soul_events/4` and
  `soul_content/2` from the writes that touch `SOUL.md`.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events
  alias Oneiroi.AgathosDaimon.SoulLines

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles, do: [Commands.AnnotateSoulLine]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.SoulLineWritten,
      Events.SoulLineReworded,
      Events.SoulLineRetired,
      Events.SoulLineAnnotated,
      Events.SoulLinesOrdered
    ]

  # ---- execute ----

  # Her annotation of a live soul line (agathos-daimon#55): hers alone.
  def execute(%{} = r, %Commands.AnnotateSoulLine{} = c) do
    cond do
      not match?(%{kind: :resident, id: id} when id == r.id, c.actor) ->
        {:error, Error.new(:agathos_daimon_not_yours, :agathos_daimon_resident_annotate_not_hers)}

      not List.keymember?(r.soul, c.number, 0) ->
        {:error,
         Error.new(:agathos_daimon_soul_line_unknown, :agathos_daimon_resident_annotate_line,
           number: c.number
         )}

      not annotation_ok?(c.domains, c.private) ->
        {:error,
         Error.new(:agathos_daimon_soul_line_unknown, :agathos_daimon_resident_annotate_shape,
           number: c.number
         )}

      true ->
        %Events.SoulLineAnnotated{
          actor: c.actor,
          at: c.at,
          id: r.id,
          note: c.note,
          number: c.number,
          domains: c.domains,
          private: c.private
        }
    end
  end

  # ---- apply ----

  def apply(%{} = r, %Events.SoulLineWritten{} = e),
    do: %{r | soul: r.soul ++ [{e.number, e.text}]}

  def apply(%{} = r, %Events.SoulLineReworded{} = e),
    do: %{r | soul: List.keyreplace(r.soul, e.number, 0, {e.number, e.text})}

  def apply(%{} = r, %Events.SoulLineRetired{} = e),
    do: %{r | soul: List.keydelete(r.soul, e.number, 0)}

  def apply(%{} = r, %Events.SoulLineAnnotated{}), do: r

  def apply(%{} = r, %Events.SoulLinesOrdered{} = e) do
    lines = for n <- e.numbers, line = List.keyfind(r.soul, n, 0), do: line
    %{r | soul: lines}
  end

  # ---- the verdict on a write ----

  @doc """
  A file's content as it is stored: the soul's words without their
  markers, so a rendered file written back is the same content and the
  numbers never enter the log as text. A proposal keeps its markers until
  it is applied: they are the witness's claims, and the resident reads
  them as such.
  """
  @spec soul_content(String.t(), term()) :: term()
  def soul_content("SOUL.md", content) when is_binary(content), do: SoulLines.strip(content)
  def soul_content(_file, content), do: content

  @doc """
  The soul lines' verdict on a write of `SOUL.md` (spec §6.17, P39): each
  new paragraph mints a `soul` number and is written, a paragraph
  claiming a line by its marker is reworded under that number, a dropped
  line is retired, and the order is restated when it moved
  (`SoulLines.diff/2` has the rules). Any other file has no lines. The
  numbers are minted here rather than by `MintId` because the write and
  its lines are one dispatch, and a replay must reproduce every number
  from the stream alone.
  """
  @spec soul_events(map(), String.t(), term(), map()) :: [struct()]
  def soul_events(%{} = r, "SOUL.md", content, c) do
    %{order: order, retired: retired} = SoulLines.diff(r.soul, SoulLines.marked(content))
    base = %{actor: c.actor, at: c.at, id: c.id, cites: c.cites || []}
    start = Map.get(r.sequences, "soul", 0)

    {events, _next, numbers} =
      Enum.reduce(order, {[], start, []}, fn
        {:kept, n}, {events, next, numbers} ->
          {events, next, [n | numbers]}

        {:reworded, n, text}, {events, next, numbers} ->
          reworded = struct!(Events.SoulLineReworded, Map.merge(base, %{number: n, text: text}))
          {[reworded | events], next, [n | numbers]}

        {:written, text}, {events, next, numbers} ->
          n = next + 1
          minted = %Events.IdMinted{actor: c.actor, at: c.at, id: c.id, kind: "soul", number: n}
          written = struct!(Events.SoulLineWritten, Map.merge(base, %{number: n, text: text}))
          {[written, minted | events], n, [n | numbers]}
      end)

    numbers = Enum.reverse(numbers)

    retirements =
      for n <- retired, do: %Events.SoulLineRetired{actor: c.actor, at: c.at, id: c.id, number: n}

    ordered =
      if numbers == Enum.map(r.soul, &elem(&1, 0)),
        do: [],
        else: [%Events.SoulLinesOrdered{actor: c.actor, at: c.at, id: c.id, numbers: numbers}]

    Enum.reverse(events) ++ retirements ++ ordered
  end

  def soul_events(_r, _file, _content, _c), do: []

  defp annotation_ok?(domains, private) when is_list(domains) and is_boolean(private),
    do:
      length(domains) <= 10 and
        Enum.all?(domains, fn
          %{"person" => p, "domain" => d} -> is_binary(p) and is_binary(d) and d != ""
          _other -> false
        end)

  defp annotation_ok?(_domains, _private), do: false
end
