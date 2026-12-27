defmodule Oneiroi.Sunna.Wakes.TaskMentions do
  @moduledoc """
  The task mentions a post's words carry (seshat/turns#3): `@T<n>`,
  `@T<n>-<resident>` and `@T<n>-<resident>-coder`, and a resident's plain
  `@<name>`. Each matches ignoring case and never inside a longer one:
  `@T9` is neither in `@T90` nor in `@T9-<resident>`. The `<resident>`
  part is her name or her slug. Reads the house's residents; decides no
  wake.
  """

  alias Oneiroi.AgathosDaimon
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

  @t ~r/(?<![\w@])@T(\d+)(?![\d\p{L}_])/iu

  @doc "The house's residents with their handles, as `parse/2` reads them."
  @spec residents(String.t()) :: [resident()]
  def residents(household_id) do
    for %{kind: kind, id: id, name: name} <- Queue.reads_members(household_id),
        to_string(kind) == "resident" do
      slug =
        case AgathosDaimon.fetch(id) do
          {:ok, r} -> r.slug
          _gone -> nil
        end

      handles =
        [name, slug]
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.uniq()
        |> Enum.sort_by(&(-String.length(&1)))

      %{id: id, name: name, handles: handles}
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

  defp unknown(n, rest) do
    word = Regex.run(~r/^-([\w.'-]+)/u, rest, capture: :all_but_first) |> List.first() || ""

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
