defmodule Oneiroi.Brain.StructureBoundsTest do
  @moduledoc """
  brain/tools#19: every bound a hand-kept rule states (brain/tools#7,
  #8) is refused by the structure check before the handler runs, read
  off the rule's own sentence, in both grammars, naming the field, its
  length and the bound.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools.Family
  alias Oneiroi.Brain.Tools.Runtime
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Brain.Tools.Verbs.Rules

  @fault ~r/characters; at most|bytes; at most|; at most [\d,]+: send fewer/

  defp spec(key), do: Enum.find(Runtime.specs(), &(&1.name == key))

  # The handler's own check, as the runtime runs it on a noun call and
  # on a translated verb call.
  defp noun_check(key, args) do
    action = Toolkit.action_handler(key)
    spec = spec(key)

    Toolkit.structure_validate(Family.action_spec(action, spec), args, %{
      action: action,
      bounds: Rules.bounds(spec)
    })
  end

  defp words({:refused, words, _}), do: words
  defp words({:refused, words}), do: words
  defp words(_ok), do: ""

  # A call the rule's own valid (or refused) call starts from, with the
  # bound's condition met and its field set to `n` units.
  defp sized(key, b, n) do
    r = Enum.find(Rules.all(), &(&1.key == key and &1.text == b.rule))
    base = Map.drop(if(is_map(r.valid), do: r.valid, else: r.call), ["action"])
    base = with_condition(base, key, b.when)

    case b.sub do
      nil -> Map.put(base, b.field, sized_value(b.unit, n))
      sub -> Map.put(base, b.field, [%{sub => sized_value(b.unit, n)}])
    end
  end

  defp with_condition(base, _key, nil), do: base
  defp with_condition(base, key, {:value, v}), do: Map.put(base, cond_param(key, v), v)
  defp with_condition(base, _key, {:given, f}), do: Map.put(base, f, true)

  defp sized_value({:items, _}, n), do: for(i <- 1..n//1, do: "https://example.com/#{i}")
  defp sized_value(_text, n), do: String.duplicate("x", n)

  defp cond_param(key, v) do
    {param, _} = Enum.find(spec(key).params, fn {_p, s} -> v in (Map.get(s, :enum) || []) end)
    to_string(param)
  end

  defp at(b), do: if(b.sub, do: "#{b.field}[1].#{b.sub}", else: b.field)

  defp bounds, do: for({key, bs} <- Rules.bounds_read(), b <- bs, do: {key, b})

  test "every rule stating a bound of characters, bytes or items is read as one, or says why the handler alone checks it" do
    read = Rules.bounds_read()

    unread =
      for r <- Rules.all(),
          Rules.states_bound?(r.text),
          not r.state?,
          is_nil(r.structure),
          not Enum.any?(Map.get(read, r.key, []), &(&1.rule == r.text)),
          do: {r.key, r.text}

    assert unread == []
    assert length(bounds()) > 80
  end

  test "every bound read applies to its handler: its condition names a field of the handler" do
    for {key, bs} <- Rules.bounds_read() do
      assert length(Rules.bounds(spec(key))) == length(bs), key
    end
  end

  test "every bound read is refused by the structure check past it, and never at it, naming the field, its length and the bound" do
    for {key, b} <- bounds() do
      words = words(noun_check(key, sized(key, b, b.max + 1)))
      unit = with {:items, noun} <- b.unit, do: noun

      assert words =~ Toolkit.structure_opening(), "#{key}: #{b.rule}"

      assert words =~ "#{at(b)} #{if is_binary(unit), do: "holds", else: "is"} ",
             "#{key}: #{b.rule}\n#{words}"

      assert words =~ ~r/; at most [\d,]+: /, "#{key}: #{b.rule}\n#{words}"

      refute words(noun_check(key, sized(key, b, b.max))) =~ @fault, "#{key}: #{b.rule}"
    end
  end

  property "a bound refuses exactly the values past it" do
    check all({key, b} <- member_of(bounds()), d <- integer(-3..3), max_runs: 300) do
      n = max(b.max + d, 0)
      refused? = words(noun_check(key, sized(key, b, n))) =~ @fault
      assert refused? == n > b.max, "#{key} #{b.field} at #{n}: #{b.rule}"
    end
  end

  test "under verbs a call past a bound never reaches the handler, and one at it is never refused for it" do
    spelled =
      for {key, b} <- bounds(),
          {tool, args} <- [Verbs.verb_args(key, sized(key, b, b.max + 1), own: "lily")],
          do: {key, b, tool, args}

    failures =
      for {key, b, tool, args} <- spelled,
          verdict = verb_verdict(key, tool, args),
          not (verdict =~ @fault),
          do: {key, tool, b.rule, String.slice(verdict, 0, 300)}

    assert failures == []

    at_bound =
      for {key, b} <- bounds(),
          {tool, args} <- [Verbs.verb_args(key, sized(key, b, b.max), own: "lily")],
          verb_verdict(key, tool, args) =~ @fault,
          do: {key, b.rule}

    assert at_bound == []
    # Most bounds are spelled under verbs; the rest are the noun tools'.
    assert length(spelled) > 60
  end

  defp verb_verdict(key, tool, args) do
    case Verbs.translate(tool, args) do
      {:ok, %{key: ^key}, back} -> words(noun_check(key, back))
      refused -> words(refused)
    end
  end

  test "under verbs the bound is named by the verb's own field" do
    target = "question/12.1/q1"

    assert {:refused, words, _} =
             Verbs.translate("answer", %{
               "target" => target,
               "text" => String.duplicate("x", 4_312)
             })

    assert words =~
             "- text is 4,312 characters; at most 4,000: shorten it, or put the detail in a document and cite it."

    assert words =~ "Send the call again with text at most 4,000 characters."
    refute words =~ "answer is"

    assert {:ok, _e, _old} =
             Verbs.translate("answer", %{
               "target" => target,
               "text" => String.duplicate("x", 4_000)
             })
  end

  test "a short bound asks only for a shorter value, a count for fewer items" do
    words =
      words(noun_check("bookmark_add", %{"line" => String.duplicate("y", 121), "summary" => "s"}))

    assert words =~ "- line is 121 characters; at most 120: shorten it."

    urls = for i <- 1..11, do: "https://example.com/#{i}"
    words = words(noun_check("research_ask", %{"question" => "q", "urls" => urls}))
    assert words =~ "- urls holds 11 pages; at most 10: send fewer."
  end

  test "a bound held under a condition holds only under it" do
    long = String.duplicate("r", 501)
    base = %{"task" => 12, "act" => "12.1", "reason" => long}

    assert words(noun_check("queue_move", Map.put(base, "move", "block"))) =~
             "reason is 501 characters"

    refute words(noun_check("queue_move", Map.put(base, "move", "take"))) =~ @fault
  end

  test "text is measured trimmed, as the most a handler reads it" do
    padded = "  " <> String.duplicate("x", 120) <> "  "
    refute words(noun_check("bookmark_add", %{"line" => padded, "summary" => "s"})) =~ @fault
  end
end
