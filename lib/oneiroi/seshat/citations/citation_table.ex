defmodule Oneiroi.Seshat.Citations.CitationTable do
  @moduledoc """
  The citation grammar's kinds table for this node (apsu#63): the record
  kinds, every document kind the registry names and every resident's own
  kinds (seshat#51), built once and kept until a kind is defined. A leaf
  of the library, so the house's commit (`HouseIdentity`) extracts its
  occurrences without naming the citations' resolver, which names the
  house.
  """

  alias Oneiroi.Ref
  alias Oneiroi.Scope
  alias Oneiroi.Seshat.Kinds
  alias Oneiroi.Seshat.Tables
  # The character kinds (habit, seed, soul) were resolvable before they
  # were in this list, so `<slug>:habit/<n>` never parsed as a citation
  # and their resolver clauses were unreachable; found when the soul
  # lines landed, by the test that cites all three.
  # `memory` is a target and never a source (seshat#28): the resident
  # may cite a day of the memory originals, and the originals mint no
  # edge of their own.
  # The record kinds, which are rows and not documents; every document
  # kind comes from the registry (`Kinds.all/0`) at the call, so a kind
  # added there is citable the day it lands. `human`, `oracle` and
  # `scratch` were not, because this list was written out by hand: found
  # when the resident cited the witness's posts by sentence (letter #26).
  # The grammar is `Oneiroi.Ref`'s. Built once a node, from the kinds the registry names at the time.
  # Her own kinds are citable as soon as they exist (seshat#51): every
  # resident's, since a citation names its slug and is read across them.
  defp user_kinds do
    Scope.platform(fn -> Tables.user_kinds() end) |> Enum.map(& &1.kind)
  end

  @doc "Forgets the built pattern, so the next extract learns a kind just defined (seshat#51)."
  def relearn, do: :persistent_term.erase({__MODULE__, :table})

  @doc "The table, built once a node."
  def table do
    case :persistent_term.get({__MODULE__, :table}, nil) do
      nil ->
        kinds =
          Enum.uniq(
            ["portraits", "folder"] ++
              Ref.record_kinds() ++ Enum.map(Kinds.all(), & &1.kind) ++ user_kinds()
          )

        table = Ref.pattern(kinds)

        :persistent_term.put({__MODULE__, :table}, table)
        table

      table ->
        table
    end
  end

  @doc "Every citation in a text, as `Citations.extract/1` gives them."
  @spec extract(String.t()) :: [map()]
  def extract(text) when is_binary(text),
    do: Ref.extract(text, table(), pulls_repo: Oneiroi.Config.fetch!(:seshat, :code).pulls_repo())
end
