defmodule Oneiroi.Sunna.Wakes.TaskMentions do
  @moduledoc """
  The task mentions a post's words carry (seshat/turns#3): `@T<n>`,
  `@T<n>-<resident>` and `@T<n>-<resident>-coder`, and a resident's plain
  `@<name>`. Each matches ignoring case and never inside a longer one:
  `@T9` is neither in `@T90` nor in `@T9-<resident>`. The `<resident>`
  part is her name or her slug. A number is the digits 0 to 9 alone
  (seshat/turns#4): a digit of another script is no part of one, and right
  after Latin digits it still keeps `@T9` from matching. Reading never
  fails, for any text, since it runs after the post is saved. Reads the
  house's residents; decides no wake.
  """

  alias Oneiroi.Gaia
  alias Oneiroi.Sunna.Queue

  @typedoc "A resident the words may name: her id and her handles (name, slug)."
  @type resident :: %{id: String.t(), name: String.t(), handles: [String.t()]}

  @typedoc """
  What a text names: `bare` the tasks named by `@T<n>`; `sessions` each
  `{n, resident_id}` of `@T<n>-<resident>`, `coders` each of
  `@T<n>-<resident>-coder`, the resident `{:unknown, word}` for a name
  that is no resident's; `plain` the resident ids named by `@<name>`.
  """
  @type found :: %{
          bare: [pos_integer()],
          sessions: [{pos_integer(), String.t() | {:unknown, String.t()}}],
          coders: [{pos_integer(), String.t() | {:unknown, String.t()}}],
          plain: [String.t()]
        }

  @t ~r/(?<![\w@])@T([0-9]+)(?![\d\p{L}_])/iu

  @doc """
  The house's residents with their handles, as `parse/2` reads them:
  Gaia's (gaia#89), the one source the contract read and the house's
  mention reader share, longest first so a longer handle is tried before
  a shorter one it starts with.
  """
  @spec residents(String.t()) :: [resident()]
  def residents(household_id) do
    residents =
      for %{kind: kind, id: id, name: name} <- Queue.reads_members(household_id),
          to_string(kind) == "resident",
          do: %{kind: "resident", id: id, name: name}

    handles = Gaia.household_member_handles(residents)

    for r <- residents do
      own = handles |> Map.get(r.id, []) |> Enum.sort_by(&(-String.length(&1)))
      %{id: r.id, name: r.name, handles: own}
    end
  end

  @doc "Whether the words carry anything that could be a task mention or a resident's name."
  @spec any?(String.t()) :: boolean()
  def any?(text), do: String.contains?(to_string(text), "@")

  @doc "What `text` names (`found`), against these residents."
  @spec parse(String.t(), [resident()]) :: found()
  def parse(text, residents) do
    text = to_string(text)

    tagged =
      for [{at, len}, {ds, dl}] <- Regex.scan(@t, text, return: :index) do
        n = text |> binary_part(ds, dl) |> String.to_integer()
        rest = binary_part(text, at + len, byte_size(text) - at - len)
        tag(n, rest, residents)
      end

    %{
      bare: for({:bare, n} <- tagged, uniq: true, do: n),
      sessions: for({:session, n, r} <- tagged, uniq: true, do: {n, r}),
      coders: for({:coder, n, r} <- tagged, uniq: true, do: {n, r}),
      plain: plain(text, residents)
    }
  end

  defp tag(n, "-" <> _ = rest, residents) do
    case Enum.find_value(residents, &named(rest, &1)) do
      {id, coder?} -> if coder?, do: {:coder, n, id}, else: {:session, n, id}
      nil -> unknown(n, rest)
    end
  end

  defp tag(n, _rest, _residents), do: {:bare, n}

  defp named(rest, r) do
    Enum.find_value(r.handles, fn h ->
      case Regex.run(~r/^-#{Regex.escape(h)}(-coder)?(?![\w-])/iu, rest) do
        [_, "-" <> _coder] -> {r.id, true}
        [_] -> {r.id, false}
        nil -> nil
      end
    end)
  end

  # A name no resident has, as the words have it; empty when nothing
  # usable follows the hyphen (`@T9-`, `@T9-!`), which still names a
  # session nobody has, never the bare `@T9`.
  defp unknown(n, rest) do
    word =
      case Regex.run(~r/^-([\w.'-]+)/u, rest, capture: :all_but_first) do
        [word] -> word
        nil -> ""
      end

    case Regex.run(~r/^(.+)-coder$/iu, word, capture: :all_but_first) do
      [name] -> {:coder, n, {:unknown, name}}
      nil -> {:session, n, {:unknown, word}}
    end
  end

  defp plain(text, residents) do
    for r <- residents,
        Enum.any?(r.handles, &Regex.match?(~r/(?<![\w@-])@#{Regex.escape(&1)}(?![\w-])/iu, text)),
        do: r.id
  end
end
