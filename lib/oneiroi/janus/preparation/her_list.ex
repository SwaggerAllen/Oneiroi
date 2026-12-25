defmodule Oneiroi.Janus.Preparation.HerList do
  @moduledoc """
  Her list with proposals, one rule for each of the three (janus#94):
  her questions (#8), her choices for C0 (#9) and her tags (#68). Each
  is a numbered list in which an entry is added by its owner at once or
  proposed by someone else, a proposal is answered once by whoever
  decides it, and an entry in the list is removed by its owner alone.

  What differs from list to list is a parameter (`t:t/0`): the entries
  and how to read an entry's state, who answers, the event modules, the
  check an offered entry must pass, and the refusals. A refusal is built
  by the list's own `refuse` function, so every error site stays written
  once, at its own line, in the module that owns the list
  (`error_site`). The events stay their own modules, so nothing on the
  stream changes and no upcaster is needed.
  """

  alias Oneiroi.Janus.Error

  @typedoc """
  One list's rule.

    * `items` — the entries by number;
    * `state` — an entry's state (`:proposed`, `:in`, …);
    * `answers?` — whether a command's actor decides a proposal;
    * `check` — an offered entry's failure (`nil` when it passes), named
      for `refuse`;
    * `added`, `proposed`, `accepted`, `declined`, `removed` — the
      event modules; a list with no `proposed` takes no proposals and
      has nothing to answer (her tags, janus#97: her own vocabulary
      needs no one's sign-off), so `answers?` is unset there too;
    * `refuse` — the refusal for `{op, failure}` and the command.
  """
  @type t :: %__MODULE__{
          items: %{pos_integer() => term()},
          state: (term() -> atom()),
          answers?: (struct() -> boolean()) | nil,
          check: (struct() -> atom() | nil),
          added: module() | nil,
          proposed: module() | nil,
          accepted: module() | nil,
          declined: module() | nil,
          removed: module() | nil,
          refuse: ({atom(), atom()}, struct() -> Error.t())
        }

  @enforce_keys [:items, :check, :refuse]
  defstruct [
    :items,
    :answers?,
    :check,
    :added,
    :proposed,
    :accepted,
    :declined,
    :removed,
    :refuse,
    state: &Function.identity/1
  ]

  @doc """
  An entry offered (`:add`, her own, in at once; `:propose`, waiting on
  an answer): refused when `may?` is false or the entry fails the
  list's check, else its event, with what `fields` answers (its number
  and words), read only once the check has passed.
  """
  @spec offer(t(), :add | :propose, struct(), pos_integer(), boolean(), (-> keyword())) ::
          struct() | {:error, Error.t()}
  def offer(list, op, c, episode, may?, fields) do
    cond do
      not may? -> {:error, list.refuse.({op, :actor}, c)}
      failure = list.check.(c) -> {:error, list.refuse.({op, failure}, c)}
      true -> event(if(op == :add, do: list.added, else: list.proposed), c, episode, fields.())
    end
  end

  @doc """
  A proposal answered (`c.accept`, `c.number`, `c.note`): refused for
  an actor who does not decide it, a number not in the list, or one
  already answered. Accepting may add fields, or refuse, by `accept`
  given the entry; declining never does.
  """
  @spec answer(t(), struct(), pos_integer(), (term() -> {:ok, keyword()} | {:error, Error.t()})) ::
          struct() | {:error, Error.t()}
  def answer(list, c, episode, accept \\ fn _entry -> {:ok, []} end) do
    entry = Map.get(list.items, c.number)

    cond do
      not list.answers?.(c) ->
        {:error, list.refuse.({:answer, :actor}, c)}

      is_nil(entry) ->
        {:error, list.refuse.({:answer, :absent}, c)}

      list.state.(entry) != :proposed ->
        {:error, list.refuse.({:answer, :answered}, c)}

      c.accept != true ->
        event(list.declined, c, episode, number: c.number, note: c.note)

      true ->
        case accept.(entry) do
          {:ok, extra} ->
            event(list.accepted, c, episode, [number: c.number] ++ extra ++ [note: c.note])

          {:error, _} = refused ->
            refused
        end
    end
  end

  @doc "An entry in the list removed by its owner (`c.number`, `c.note`): refused for anyone else, or a number not in."
  @spec remove(t(), struct(), pos_integer(), boolean()) :: struct() | {:error, Error.t()}
  def remove(list, c, episode, may?) do
    cond do
      not may? ->
        {:error, list.refuse.({:remove, :actor}, c)}

      (entry = Map.get(list.items, c.number)) == nil or list.state.(entry) != :in ->
        {:error, list.refuse.({:remove, :absent}, c)}

      true ->
        event(list.removed, c, episode, number: c.number, note: c.note)
    end
  end

  # The stamp every rule's event opens with (`Oneiroi.Janus.Preparation.Stamp`); the
  # module arrives as a value here, so the struct is built at run time.
  defp event(module, c, episode, fields),
    do: struct!(module, [actor: c.actor, at: c.at, id: c.id, episode: episode] ++ fields)
end
