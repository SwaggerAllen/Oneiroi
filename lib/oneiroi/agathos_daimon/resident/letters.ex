defmodule Oneiroi.AgathosDaimon.Resident.Letters do
  @moduledoc """
  The self-conversation (spec §12, P41), a part of the resident aggregate
  (`Oneiroi.AgathosDaimon.Resident`, agathos-daimon#65): the letters to
  the next self, written, delivered once, read with a receipt, and carried
  by the export once (sima-qian#3); and the state store's lines, her
  present (agathos-daimon#32).

  Writes `letters`, `exported_letters` and `state_keys`; reads
  `sequences` for the `letter` number it mints.
  """

  alias Oneiroi.AgathosDaimon.Commands
  alias Oneiroi.AgathosDaimon.Error
  alias Oneiroi.AgathosDaimon.Events

  @doc "The commands this part decides."
  @spec handles() :: [module()]
  def handles,
    do: [
      Commands.WriteSelfLetter,
      Commands.DeliverSelfLetters,
      Commands.ReadSelfLetters,
      Commands.MarkSelfLettersExported,
      Commands.SetStateLine,
      Commands.ClearStateLine
    ]

  @doc "The events this part folds."
  @spec folds() :: [module()]
  def folds,
    do: [
      Events.SelfLetterWritten,
      Events.SelfLettersDelivered,
      Events.SelfLettersRead,
      Events.SelfLettersExported,
      Events.StateLineSet,
      Events.StateLineCleared
    ]

  # ---- execute: the letters ----

  # A letter is the resident's to write, from its own turn, numbered from
  # the `letter` sequence in the same dispatch so a replay reproduces the
  # number from the stream alone (as the soul lines are).
  def execute(%{} = r, %Commands.WriteSelfLetter{} = c) do
    cond do
      c.actor.kind != :resident ->
        {:error,
         Error.new(
           :agathos_daimon_not_the_resident,
           :agathos_daimon_resident_write_letter_not_the_resident
         )}

      not is_binary(c.text) or String.trim(c.text) == "" ->
        {:error,
         Error.new(:agathos_daimon_letter_invalid, :agathos_daimon_resident_write_letter_invalid)}

      true ->
        n = Map.get(r.sequences, "letter", 0) + 1

        [
          %Events.IdMinted{actor: c.actor, at: c.at, id: c.id, kind: "letter", number: n},
          %Events.SelfLetterWritten{
            actor: c.actor,
            at: c.at,
            id: c.id,
            number: n,
            text: c.text,
            model: c.actor.model,
            session_key: c.session_key,
            turn_ref: c.turn_ref,
            labels: c.labels
          }
        ]
    end
  end

  # Delivery is once per letter: the numbers not yet delivered, or nothing.
  def execute(%{letters: letters}, %Commands.DeliverSelfLetters{} = c) do
    case Enum.filter(List.wrap(c.numbers), &(Map.get(letters, &1) == :undelivered)) do
      [] ->
        []

      numbers ->
        %Events.SelfLettersDelivered{
          actor: c.actor,
          at: c.at,
          id: c.id,
          numbers: numbers,
          model: c.model
        }
    end
  end

  # A read by the resident is no receipt; any other reader's is, even of
  # an empty channel, because the absence of a receipt is the privacy.
  def execute(%{}, %Commands.ReadSelfLetters{actor: %{kind: :resident}}), do: []

  def execute(%{}, %Commands.ReadSelfLetters{} = c),
    do: %Events.SelfLettersRead{actor: c.actor, at: c.at, id: c.id, numbers: List.wrap(c.numbers)}

  # Once per letter: the numbers that exist and were not carried before.
  def execute(%{} = r, %Commands.MarkSelfLettersExported{} = c) do
    case Enum.filter(List.wrap(c.numbers), fn n ->
           Map.has_key?(r.letters, n) and not MapSet.member?(r.exported_letters, n)
         end) do
      [] -> []
      numbers -> %Events.SelfLettersExported{actor: c.actor, at: c.at, id: c.id, numbers: numbers}
    end
  end

  # ---- execute: the state store (agathos-daimon#32) ----

  # The resident's present is hers to write, from her own turn; a key is
  # a plain name (lower case, digits, `_` and `-`), and an empty line is
  # a clear, said as one.
  def execute(%{}, %Commands.SetStateLine{} = c) do
    cond do
      c.actor.kind != :resident ->
        {:error,
         Error.new(
           :agathos_daimon_not_the_resident,
           :agathos_daimon_resident_state_not_the_resident
         )}

      not state_key?(c.key) ->
        {:error, Error.new(:agathos_daimon_state_invalid, :agathos_daimon_resident_state_key)}

      not is_binary(c.text) or String.trim(c.text) == "" ->
        {:error, Error.new(:agathos_daimon_state_invalid, :agathos_daimon_resident_state_text)}

      true ->
        %Events.StateLineSet{
          actor: c.actor,
          at: c.at,
          id: c.id,
          key: c.key,
          text: String.trim(c.text),
          model: c.actor.model
        }
    end
  end

  def execute(%{state_keys: keys}, %Commands.ClearStateLine{} = c) do
    cond do
      c.actor.kind != :resident ->
        {:error,
         Error.new(
           :agathos_daimon_not_the_resident,
           :agathos_daimon_resident_clear_not_the_resident
         )}

      not MapSet.member?(keys, c.key) ->
        {:error, Error.new(:agathos_daimon_no_such_state, :agathos_daimon_resident_clear_absent)}

      true ->
        %Events.StateLineCleared{actor: c.actor, at: c.at, id: c.id, key: c.key}
    end
  end

  # ---- apply ----

  def apply(%{} = r, %Events.SelfLetterWritten{} = e),
    do: %{r | letters: Map.put(r.letters, e.number, :undelivered)}

  def apply(%{} = r, %Events.SelfLettersDelivered{} = e),
    do: %{r | letters: Enum.reduce(e.numbers, r.letters, &Map.put(&2, &1, :delivered))}

  def apply(%{} = r, %Events.SelfLettersRead{}), do: r

  def apply(%{} = r, %Events.SelfLettersExported{} = e),
    do: %{r | exported_letters: MapSet.union(r.exported_letters, MapSet.new(e.numbers))}

  def apply(%{} = r, %Events.StateLineSet{} = e),
    do: %{r | state_keys: MapSet.put(r.state_keys, e.key)}

  def apply(%{} = r, %Events.StateLineCleared{} = e),
    do: %{r | state_keys: MapSet.delete(r.state_keys, e.key)}

  defp state_key?(key), do: is_binary(key) and Regex.match?(~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/, key)
end
