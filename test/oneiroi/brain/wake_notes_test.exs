Code.require_file("../../support/wake_notes/check.exs", __DIR__)
Code.require_file("../../support/wake_notes/scan.exs", __DIR__)
Code.require_file("../../support/wake_notes/inventory.exs", __DIR__)
Code.require_file("../../support/wake_notes/fixtures.exs", __DIR__)

defmodule Oneiroi.WakeNotesTest do
  @moduledoc """
  Wake notes name tools as they are called now (task #225,
  house/strut:doc/shared/lily/design/wake-notes-current-tool-names.md@d5aa98b0f5d0,
  section 5.3). One inventory (Oneiroi.WakeNotes.Inventory) feeds every
  test here; the check of the words is Oneiroi.WakeNotes.Check, the scan
  of the tree Oneiroi.WakeNotes.Scan.
  """
  # Builds a house with its files, as the sheet's own suite does.
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit
  alias Oneiroi.Brain.Tools.Verbs
  alias Oneiroi.Brain.Tools.Verbs.Mapping
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Replies
  alias Oneiroi.Seshat.Sheet
  alias Oneiroi.Seshat.Sheet.Checkins
  alias Oneiroi.SimaQian
  alias Oneiroi.WakeNotes.Check
  alias Oneiroi.WakeNotes.Fixtures, as: Notes
  alias Oneiroi.WakeNotes.Inventory
  alias Oneiroi.WakeNotes.Scan

  @template_placeholder ~r/\{\{[^}]+\}\}/

  setup_all do
    {:ok, units: Scan.tree()}
  end

  # ---- 1. the inventory is complete ----

  test "every unit the scan requires is listed, no entry is stale, and no note calls an other", %{
    units: units
  } do
    assert unlisted(units, Inventory.entries()) == []
    assert stale(units, Inventory.entries()) == []
    assert misplaced(Inventory.entries()) == []
    assert notes_calling_others(units, Inventory.entries()) == []

    for e <- Inventory.entries(), e.kind != :note do
      assert is_binary(e.reason) and e.reason != "", "#{e.file} #{e.unit} needs a reason"
    end
  end

  # ---- 2. rendered notes ----

  describe "rendered notes" do
    setup :house

    test "every note renders in the current form, and every literal of its that names a tool is rendered",
         ctx do
      %{units: units} = ctx
      notes = for e <- Inventory.entries(), e.kind == :note, do: e
      files = notes |> Enum.map(& &1.file) |> Enum.uniq()
      renders = Map.new(files, &{&1, Notes.render(&1, ctx)})

      faults =
        for {file, texts} <- renders,
            text <- texts,
            p <- Check.problems(text),
            do: "#{file}: #{p}"

      assert faults == []

      unrendered =
        for e <- notes,
            u <- units,
            u.file == e.file and u.unit == e.unit,
            literal <- Scan.naming(u),
            piece <- Scan.pieces(literal),
            not Enum.any?(renders[e.file], &String.contains?(&1, piece)),
            do: "#{e.file} #{e.unit}: #{inspect(String.slice(piece, 0, 80))}"

      assert unrendered == []
    end

    # brain/tools#10: under verbs each note and prompt is respelled. No
    # noun call is left but the succession process's own, and each target
    # it prints is a form its tool takes, placeholders filled.
    test "under verbs every note and prompt names only calls she can send", ctx do
      files = for e <- Inventory.entries(), e.kind == :note, uniq: true, do: e.file
      prompts = for p <- Path.wildcard("priv/prompts/**/*"), File.regular?(p), do: File.read!(p)
      texts = Enum.flat_map(files, &Notes.render(&1, ctx)) ++ prompts

      faults =
        for text <- texts,
            words = Verbs.respell(text),
            fault <- verb_faults(words),
            uniq: true,
            do: fault

      assert faults == []

      # The succession note's reply keeps its space, whose succession and
      # thread in the address, and the words she writes in text.
      words =
        "lib/oneiroi/seshat/turns/household_rounds.ex"
        |> Notes.render(ctx)
        |> Enum.map_join("\n", &Verbs.respell/1)

      assert words =~ ~s|reply(target: "succession/Mira:threads/|
      assert words =~ ~r/reply\(target: "succession\/Mira:threads\/[a-z0-9-]+", text: "…"\)/
    end

    test "quoted words come through byte for byte", ctx do
      quoted = "I said household_reply, and meant it."
      {:ok, view} = Oneiroi.Seshat.Household.read_view(ctx.household_id)
      t = %{turn_id: "t1", expires_at: ~U[2026-12-24 14:00:00Z], resident_id: ctx.resident_id}
      post = Sheet.turn_note(ctx.household_id, view, t, "s1", [], quoted)
      s = %{"label" => "Morning", "day" => "2026-12-24"}

      prompt =
        Checkins.note(ctx.resident_id, s, %{"prompt" => quoted, "parts" => []}, "threads/c")

      turn = %{
        turn_id: "rt1",
        thread: "threads/a",
        round: 1,
        expires_at: ~U[2026-12-24 14:00:00Z]
      }

      kept = Replies.kept_words(turn, "", quoted)

      for text <- [post, prompt, kept], do: assert(String.contains?(text, quoted))
    end
  end

  # ---- 3. source words ----

  test "the literals of every note and forwards unit name no retired tool", %{units: units} do
    assert source_problems(units, Inventory.entries(), Inventory.exceptions()) == []
    assert idle_exceptions(units, Inventory.exceptions()) == []
  end

  # ---- 4. prompt templates ----

  test "every prompt template names tools in the current form; a sealed one by its file alone" do
    faults =
      for path <- Path.wildcard("priv/prompts/**/*") |> Enum.sort(),
          File.regular?(path),
          problems = Check.problems(File.read!(path), placeholder: @template_placeholder),
          problems != [] do
        if String.starts_with?(Path.basename(path), "judge_"),
          do: "#{path}: #{length(problems)} problem(s) in a sealed template",
          else: Enum.map_join(problems, "\n", &"#{path}: #{&1}")
      end

    assert faults == []
  end

  # ---- 6. the shell line ----

  test "the line letter-watch.sh prints names tools in the current form" do
    script = File.read!("sdk/claude-code/scripts/letter-watch.sh")
    [line] = Regex.run(~r/\+ "(\. letter[^\n]*)"\n/, script, capture: :all_but_first)
    printed = String.replace(line, ~S(\"), ~S("))

    assert printed =~ "letter (action:"
    assert Check.problems(printed) == []
    assert Check.problems(script, calls: false) == []
  end

  # ---- 7. the checks can fail ----

  describe "the checks can fail" do
    test "a retired name as an action, quoted or not" do
      for text <- [
            ~S|household (action: "household_reply")|,
            "household (action: household_reply)"
          ] do
        problems = Check.problems(text)
        assert Enum.any?(problems, &(&1 =~ "no such action")), inspect(problems)
        assert Enum.any?(problems, &(&1 =~ "a retired name, household_reply")), inspect(problems)
      end
    end

    test "an argument the action does not take, a value of the wrong type, a required argument missing beside a given one" do
      assert [_ | _] = Check.problems(~S|household (action: "reply", colour: "red")|)
      assert [_ | _] = Check.problems(~S|household (action: "profile", digest: "often")|)
      assert [_ | _] = Check.problems(~S|succession (action: "c0", operation: "day_shape")|)
      assert Check.problems(~S|succession (action: "c0", operation: "day_shape", text)|) == []
    end

    test "a second pair of parentheses holding an argument" do
      assert [p] = Check.problems(~S|succession (action: "status") (resident: "Mira")|)
      assert p =~ "second pair of parentheses"
    end

    test "a bare flat-name literal that is not a template's name" do
      [unit] = sample(~S|def words, do: "household_reply"|)
      entries = [%{file: unit.file, unit: unit.unit, kind: :note, reason: nil}]
      assert [_] = source_problems([unit], entries, [])

      [keyed] = sample(~S|def words, do: Oneiroi.Nisaba.Prompt.render!("household_reply")|)
      refute Scan.required?(keyed)
    end

    test "a new unlisted function naming a tool, in the old shape and in the current one" do
      for words <- [
            ~S|"household_reply posts it."|,
            ~S|"household (action: \"reply\") posts it."|
          ] do
        units = sample("def words, do: " <> words)
        assert [_] = unlisted(units, Inventory.entries())
      end
    end

    test "a listed exception that matches nothing" do
      units = sample(~S|def words, do: "household (action: \"reply\") posts it."|)
      [unit] = units
      idle = %{file: unit.file, unit: unit.unit, literal: "no such words", reason: "a fixture"}
      assert [_] = idle_exceptions(units, [idle])
      used = %{idle | literal: hd(unit.literals)}
      assert idle_exceptions(units, [used]) == []
    end

    test "a new unlisted wake call made through a variable" do
      units = sample(~S|def poke(session), do: session.wake("hello")|)
      assert [_] = unlisted(units, Inventory.entries())
    end
  end

  # ---- the checks, as the tests apply them ----

  defp unlisted(units, entries) do
    listed = MapSet.new(entries, &{&1.file, &1.unit})

    for u <- units,
        Scan.required?(u),
        not MapSet.member?(listed, {u.file, u.unit}),
        not (whole_file?(entries, u.file) and not u.wakes),
        do: "#{u.file}:#{u.line}: #{u.unit} is not listed"
  end

  defp stale(units, entries) do
    known = MapSet.new(units, &{&1.file, &1.unit})
    files = MapSet.new(units, & &1.file)

    for e <- entries,
        if(e.unit == :all,
          do: not MapSet.member?(files, e.file),
          else: not MapSet.member?(known, {e.file, e.unit})
        ),
        do: "#{e.file} #{inspect(e.unit)} is listed but does not exist"
  end

  defp misplaced(entries) do
    for e <- entries,
        e.unit == :all,
        not Enum.any?(Inventory.whole_file_roots(), &String.starts_with?(e.file, &1)),
        do: "#{e.file} may not be listed whole"
  end

  defp whole_file?(entries, file), do: Enum.any?(entries, &(&1.file == file and &1.unit == :all))

  # A note may not call an other unit, or a unit in a whole-file other,
  # directly (one call, not a chain).
  defp notes_calling_others(units, entries) do
    by_mfa = Map.new(units, fn u -> {{u.module, u.unit}, u} end)
    kind = Map.new(entries, &{{&1.file, &1.unit}, &1.kind})

    for e <- entries,
        e.kind == :note,
        u <- units,
        u.file == e.file and u.unit == e.unit,
        {module, name, arity} <- u.calls,
        callee = by_mfa[{module, "#{name}/#{arity}"}],
        callee != nil and callee.unit != u.unit,
        kind[{callee.file, callee.unit}] == :other or whole_file?(entries, callee.file),
        do: "#{e.file} #{e.unit} calls #{callee.file} #{callee.unit}, an other"
  end

  defp source_problems(units, entries, exceptions) do
    kinds = Map.new(entries, &{{&1.file, &1.unit}, &1.kind})

    for u <- units,
        kind = kinds[{u.file, u.unit}],
        kind in [:note, :forwards],
        literal <- u.literals,
        not excepted?(exceptions, u, literal),
        problem <- literal_problems(kind, literal),
        do: "#{u.file}:#{u.line}: #{u.unit}: #{problem}"
  end

  defp literal_problems(:note, literal), do: Check.problems(literal, calls: false)

  defp literal_problems(:forwards, literal) do
    if Check.names_tool?(literal),
      do: ["its own words name a tool: " <> inspect(String.slice(literal, 0, 80))],
      else: []
  end

  defp excepted?(exceptions, u, literal),
    do:
      Enum.any?(exceptions, &(&1.file == u.file and &1.unit == u.unit and &1.literal == literal))

  defp idle_exceptions(units, exceptions) do
    for x <- exceptions,
        not Enum.any?(
          units,
          &(&1.file == x.file and &1.unit == x.unit and x.literal in &1.literals)
        ),
        do: "#{x.file} #{x.unit}: the exception #{inspect(x.literal)} matches nothing"
  end

  defp sample(body) do
    Scan.units("lib/oneiroi/sample.ex", "defmodule Oneiroi.Sample do\n  " <> body <> "\nend\n")
  end

  # ---- a house to render in ----

  defp house(_ctx) do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    Clock.Fake.put(~U[2026-12-24 12:00:00.000000Z])
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)

    {:ok, _} =
      Seshat.household_propose_contract(andrew, "We share this house.", "the founding version")

    resident = Fixtures.resident!(witness)
    _housemate = Fixtures.resident!(witness)
    household_id = Gaia.household_of(andrew)
    on_exit(fn -> File.rm_rf!(SimaQian.Household.dir(witness.id)) end)

    row = %Oneiroi.Janus.Store.Succession{
      resident_id: resident.id,
      episode: System.unique_integer([:positive]),
      nominee: "model-a",
      dry_run: false,
      state: "open",
      envelope_max_models: 3
    }

    {:ok, household_id: household_id, resident_id: resident.id, row: row}
  end

  # A noun call left in verbs words, or a printed target its tool refuses.
  @noun_call ~r/\b([a-z_]+) (?:\(action: "?|with action: "?)([a-z_0-9]+)/
  @printed ~r/\b([a-z_]+)\(target: "((?:[^"\\]|\\.)*)"/
  @examples %{
    "n" => "3",
    "id" => "x1",
    "step" => "12.3",
    "question" => "12.3/q1",
    "day" => "2026-12-01",
    "session" => "s1",
    "turn" => "t1",
    "key" => "k1",
    "slug" => "lily",
    "ref" => "3",
    "path" => "notes/a.md",
    "name" => "n1",
    "file" => "SOUL.md",
    "record" => "bookmark/3",
    "notice" => "filing:3",
    "item" => "x1",
    "unit" => "u1",
    "buffer" => "b1"
  }

  defp verb_faults(words) do
    kept = Mapping.succession_kept()

    left =
      for [{at, _}, _, _] <- Regex.scan(@noun_call, words, return: :index),
          [_, family, action] =
            Regex.run(@noun_call, binary_part(words, at, byte_size(words) - at)),
          %{key: key} <- [Toolkit.action_resolve(family, action)],
          key not in kept,
          do:
            "noun call left: " <>
              String.slice(binary_part(words, at, byte_size(words) - at), 0, 160)

    tools = MapSet.new(Map.keys(Verbs.compiled().by_tool))

    printed =
      for [_whole, tool, target] <- Regex.scan(@printed, words),
          MapSet.member?(tools, tool),
          filled = fill(target),
          refusal = Verbs.address_refusal(tool, "target", filled),
          refusal != nil,
          do: "#{tool}(target: #{inspect(target)}) is refused: #{String.slice(refusal, 0, 160)}"

    left ++ printed
  end

  defp fill(target) do
    target
    |> String.replace("…", "x1")
    |> then(&Regex.replace(~r/<([a-z_ ]+)>/, &1, fn whole, p -> Map.get(@examples, p, whole) end))
  end
end
