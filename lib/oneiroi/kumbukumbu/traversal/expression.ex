defmodule Oneiroi.Kumbukumbu.Traversal.Expression do
  @moduledoc """
  The traversal language's parser (kumbukumbu#148, #151), pure: an
  expression in, its terms and blocks out, or the one reason it is
  refused before it runs.

  An expression is an optional leading block, a first term, then up to
  five hops, each `|`, an optional block and a term. A term is a
  citation literal or selector, an array `[ ... ]` of members (each an
  optional block and a term), and any term may be wrapped in `( )`,
  which also returns its records' documents. A block is `{key=value,
  ...}` over the keys `citation`, `memory`, `dir` and `results`.

  Refused, by name and before anything runs: an unbalanced bracket, an
  unknown key, a value that is neither a number nor one of `positive`,
  `all`, `off`, `in`, `out` and `both` (or one that is, under a key it
  does not fit), more than five hops, a hop with no term, and a selector
  naming a kind the language does not reach: it reaches exactly the
  kinds common recall admits (kumbukumbu/traversal#4, kumbukumbu#217),
  read from common recall's own rule, never listed here.
  """

  alias Oneiroi.Kumbukumbu.Retrieval

  @max_hops 5
  @keys ~w(citation memory dir results)
  @keywords ~w(positive all off in out both)

  @typedoc "A threshold: a number (an inclusive minimum), or `:positive`, `:all` or `:off`."
  @type threshold :: float() | :positive | :all | :off
  @type block :: %{
          optional(:citation) => threshold(),
          optional(:memory) => threshold(),
          optional(:dir) => :out | :in | :both,
          optional(:results) => pos_integer()
        }
  @typedoc "A selector or literal: its elements, `*` one and `**` zero or more."
  @type atom_term :: %{kind: :atom, text: String.t(), elements: [String.t()], literal: boolean()}
  @type term_t ::
          %{kind: :array, members: [%{block: block(), term: term_t()}], docs: boolean()}
          | %{
              kind: :atom,
              text: String.t(),
              elements: [String.t()],
              literal: boolean(),
              docs: boolean()
            }
  @type t :: %{
          text: String.t(),
          defaults: block(),
          start: term_t(),
          hops: [%{block: block(), term: term_t()}]
        }

  @doc "The built-in defaults every hop runs under, before a leading block (kumbukumbu#148)."
  @spec defaults() :: block()
  def defaults, do: %{citation: :all, memory: :positive, dir: :out}

  @doc "The most hops an expression may hold (kumbukumbu#150): a decision, not a setting."
  @spec max_hops() :: pos_integer()
  def max_hops, do: @max_hops

  @doc "Parses an expression: `{:ok, t}` or `{:refused, reason}`."
  @spec parse(String.t()) :: {:ok, t()} | {:refused, String.t()}
  def parse(text) when is_binary(text) do
    with {:ok, tokens} <- balanced(tokenize(text)),
         {:ok, leading, rest} <- maybe_block(tokens),
         {:ok, start, rest} <- term(rest, :start),
         {:ok, hops} <- hops(rest, []),
         :ok <- hop_count(hops),
         :ok <- kinds([start | Enum.map(hops, & &1.term)]) do
      {:ok,
       %{
         text: String.trim(text),
         defaults: Map.merge(defaults(), leading),
         start: start,
         hops: hops
       }}
    end
  end

  def parse(_other), do: {:refused, "an expression is text: start | hop | hop ..."}

  @doc "The block a hop runs under: the expression's defaults, then the hop's own, key by key."
  @spec in_force(block(), block()) :: block()
  def in_force(defaults, own), do: Map.merge(defaults, own)

  @doc "Whether a selector's elements spell the whole of a citation's (`*` one, `**` zero or more)."
  @spec spells?([String.t()], [String.t()]) :: boolean()
  def spells?([], []), do: true

  def spells?(["**" | rest], els),
    do: spells?(rest, els) or (els != [] and spells?(["**" | rest], tl(els)))

  def spells?(["*" | rest], [_ | els]), do: spells?(rest, els)
  def spells?([e | rest], [e | els]), do: spells?(rest, els)
  def spells?(_selector, _els), do: false

  @doc "A citation's elements: its owner, its kind and each `/`-separated segment after it."
  @spec elements(String.t()) :: [String.t()]
  def elements(text) do
    case String.split(text, ":", parts: 2) do
      [owner, rest] -> [owner | String.split(rest, "/")]
      [rest] -> String.split(rest, "/")
    end
  end

  @doc "The term as written, for a hop's heading and the run's record."
  @spec render(term_t()) :: String.t()
  def render(%{kind: :atom, text: t} = term), do: wrap(t, term)

  def render(%{kind: :array, members: ms} = term),
    do:
      wrap(
        "[" <> Enum.map_join(ms, ", ", &(block_text(&1.block) <> render(&1.term))) <> "]",
        term
      )

  @doc "A block as written back: `{key=value, ...} ` or nothing."
  @spec block_text(block()) :: String.t()
  def block_text(b) when map_size(b) == 0, do: ""

  def block_text(b) do
    inner =
      for k <- [:citation, :memory, :dir, :results], Map.has_key?(b, k), do: "#{k}=#{value(b[k])}"

    "{" <> Enum.join(inner, ", ") <> "} "
  end

  defp value(v) when is_float(v), do: :erlang.float_to_binary(v, [:short])
  defp value(v), do: to_string(v)

  defp wrap(t, %{docs: true}), do: "(" <> t <> ")"
  defp wrap(t, _term), do: t

  # ---- tokens ----

  defp tokenize(text) do
    ~r/\s*([|\[\](){},=]|[^\s|\[\](){},=]+)/u
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
  end

  defp balanced(tokens) do
    pairs = %{"]" => "[", ")" => "(", "}" => "{"}

    tokens
    |> Enum.reduce_while([], fn
      t, stack when t in ["[", "(", "{"] ->
        {:cont, [t | stack]}

      t, [top | stack] when t in ["]", ")", "}"] ->
        if pairs[t] == top, do: {:cont, stack}, else: {:halt, {:unbalanced, t}}

      t, [] when t in ["]", ")", "}"] ->
        {:halt, {:unbalanced, t}}

      _t, stack ->
        {:cont, stack}
    end)
    |> case do
      [] -> {:ok, tokens}
      {:unbalanced, t} -> {:refused, "an unbalanced bracket: #{t} closes nothing it opened"}
      [open | _] -> {:refused, "an unbalanced bracket: #{open} is never closed"}
    end
  end

  # ---- blocks ----

  defp maybe_block(["{" | rest]), do: block(rest, %{})
  defp maybe_block(tokens), do: {:ok, %{}, tokens}

  defp block(["}" | rest], acc), do: {:ok, acc, rest}
  defp block(["," | rest], acc), do: block(rest, acc)

  defp block([key, "=", v | rest], acc) when key not in ["{", "}", ",", "=", "|"] do
    with :ok <- known_key(key),
         {:ok, parsed} <- block_value(key, v) do
      block(rest, Map.put(acc, String.to_existing_atom(key), parsed))
    end
  end

  defp block([key | _], _acc) when key not in ["}", ","] do
    if key in @keys,
      do: {:refused, "a filter term is key=value: #{key} has no value"},
      else: {:refused, "an unknown key: #{key} (the keys are citation, memory, dir and results)"}
  end

  defp block(_tokens, _acc), do: {:refused, "an unbalanced bracket: { is never closed"}

  defp known_key(key) when key in @keys, do: :ok

  defp known_key(key),
    do: {:refused, "an unknown key: #{key} (the keys are citation, memory, dir and results)"}

  defp block_value(key, v) when key in ["citation", "memory"] do
    case number(v) do
      {:ok, n} -> {:ok, n}
      :error when v in ["positive", "all", "off"] -> {:ok, String.to_existing_atom(v)}
      :error -> bad_value(key, v, "a number, positive, all or off")
    end
  end

  defp block_value("dir", v) when v in ["in", "out", "both"],
    do: {:ok, String.to_existing_atom(v)}

  defp block_value("dir", v), do: bad_value("dir", v, "in, out or both")

  defp block_value("results", v) do
    case Integer.parse(v) do
      {n, ""} when n > 0 -> {:ok, n}
      _other -> bad_value("results", v, "a whole number above 0")
    end
  end

  defp bad_value(key, v, wanted) do
    case {number(v), v in @keywords} do
      {:error, false} ->
        {:refused,
         "a value that is neither a number nor one of positive, all, off, in, out and both: #{key}=#{v}"}

      _fits_elsewhere ->
        {:refused, "a value #{key} does not take: #{key}=#{v} (#{key} takes #{wanted})"}
    end
  end

  defp number(v) do
    case Float.parse(v) do
      {f, ""} -> {:ok, f}
      _other -> :error
    end
  end

  # ---- terms ----

  defp term(tokens, place) do
    case tokens do
      ["(" | rest] ->
        with {:ok, inner_block, rest} <- maybe_block(rest),
             {:ok, t, [")" | rest]} <- bare(rest, place) do
          {:ok, Map.put(with_block(t, inner_block), :docs, true), rest}
        else
          {:ok, _t, _rest} -> {:refused, "an unbalanced bracket: ( is never closed"}
          other -> other
        end

      _other ->
        with {:ok, t, rest} <- bare(tokens, place), do: {:ok, Map.put(t, :docs, false), rest}
    end
  end

  # A block written inside `( )` belongs to the hop, as one before it does.
  defp with_block(t, b) when map_size(b) == 0, do: t
  defp with_block(t, b), do: Map.put(t, :inner_block, b)

  defp bare(["[" | rest], place) do
    with {:ok, members, rest} <- members(rest, [], place),
         do: {:ok, %{kind: :array, members: members}, rest}
  end

  defp bare([t | rest], _place) when t not in ["|", "]", ")", "}", ",", "=", "{", "(", "["] do
    els = elements(t)

    {:ok,
     %{kind: :atom, text: t, elements: els, literal: not Enum.any?(els, &(&1 in ["*", "**"]))},
     rest}
  end

  defp bare(_tokens, :start),
    do: {:refused, "an expression starts from a term: a citation or a selector"}

  defp bare(_tokens, _hop),
    do:
      {:refused, "a hop with no term: every | is followed by a citation, a selector or an array"}

  defp members(tokens, acc, place) do
    with {:ok, b, rest} <- maybe_block(tokens),
         {:ok, t, rest} <- term(rest, place) do
      member = %{
        block: Map.merge(b, Map.get(t, :inner_block, %{})),
        term: Map.delete(t, :inner_block)
      }

      case rest do
        ["," | rest] -> members(rest, [member | acc], place)
        ["]" | rest] -> {:ok, Enum.reverse([member | acc]), rest}
        _other -> {:refused, "an unbalanced bracket: [ is never closed"}
      end
    end
  end

  defp hops([], acc), do: {:ok, Enum.reverse(acc)}

  defp hops(["|" | rest], acc) do
    with {:ok, b, rest} <- maybe_block(rest),
         {:ok, t, rest} <- term(rest, :hop) do
      hop = %{
        block: Map.merge(b, Map.get(t, :inner_block, %{})),
        term: Map.delete(t, :inner_block)
      }

      hops(rest, [hop | acc])
    end
  end

  defp hops([t | _], _acc),
    do: {:refused, "a term where a | was wanted: #{t} (one hop to each |)"}

  defp hop_count(hops) when length(hops) > @max_hops,
    do:
      {:refused,
       "more than #{@max_hops} hops: this one has #{length(hops)}, and an expression holds at most #{@max_hops}"}

  defp hop_count(_hops), do: :ok

  # A selector naming a kind common recall does not admit is refused by
  # name (kumbukumbu/traversal#4), never answered empty; so is a literal
  # naming a conversation rather than a turn.
  defp kinds(terms) do
    terms
    |> Enum.flat_map(&atoms/1)
    |> Enum.find_value(:ok, &kind_refusal/1)
  end

  defp atoms(%{kind: :atom} = a), do: [a]
  defp atoms(%{kind: :array, members: ms}), do: Enum.flat_map(ms, &atoms(&1.term))

  defp kind_refusal(%{elements: [_owner, kind | _segs]}) when kind in ["*", "**"], do: nil

  # A house unit is one kind common recall admits whatever the unit's
  # own kind (kumbukumbu/retrieval#3, #14); her access is decided where
  # the graph reads it.
  defp kind_refusal(%{elements: ["house/" <> house, _kind | _segs]}) when house != "", do: nil

  defp kind_refusal(%{elements: [_owner, kind | segs], text: t} = term) do
    cond do
      not Retrieval.common_recall_admits_kind?(kind) ->
        {:refused,
         "a selector naming a kind a traversal does not reach: #{t} names #{kind}, a kind common recall does not admit"}

      term.literal ->
        literal_refusal(kind, segs, t)

      true ->
        nil
    end
  end

  defp kind_refusal(%{elements: [_one], text: t, literal: true}),
    do: {:refused, "a citation is <slug>:<kind>/<ref>: #{t} names no record"}

  defp kind_refusal(_selector), do: nil

  defp literal_refusal("transcript", segs, t) when length(segs) != 2,
    do:
      {:refused,
       "a turn is cited as <slug>:transcript/<conversation>/<turn>: #{t} names no single turn"}

  defp literal_refusal("bookmark", segs, t) do
    if number?(segs),
      do: nil,
      else: {:refused, "a bookmark is cited as <slug>:bookmark/<number>: #{t} names no bookmark"}
  end

  defp literal_refusal(kind, [], t),
    do: {:refused, "a citation is <slug>:#{kind}/<id>: #{t} names no record"}

  defp literal_refusal(_kind, _segs, _t), do: nil

  defp number?([n]), do: match?({_, ""}, Integer.parse(n))
  defp number?(_segs), do: false
end
