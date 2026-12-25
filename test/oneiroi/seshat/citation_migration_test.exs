defmodule Oneiroi.Seshat.CitationMigrationTest do
  @moduledoc """
  The citation migration (seshat#150), built and run here only on the
  suite's own scratch repositories: refused before the identity rebuild
  and without this server's name; her consent asked once with the
  strings that would change; her yes runs one commit with its map, only
  citation strings changing and each occurrence keeping its binding; her
  no keeps her spellings; an unbound string is reported, never
  rewritten; a server's rename respells through the same machinery
  (apsu#64); and once every scope is done the refusal at write is on
  (seshat#148).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Citations.RebuildMark
  alias Oneiroi.Seshat.Citations.RewriteMaps
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, dir} = SimaQian.repository_dir(id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), dir: dir, chat: chat}
    end

    wren = resident.("Wren")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(wren.id))
      File.rm_rf!(wren.dir)
    end)

    {:ok, andrew: andrew, wren: wren}
  end

  defp words(id, path), do: SimaQian.repo_text({:resident, id}, path)

  test "asked once, her yes rewrites only the citation strings in one commit with its map, each keeping its binding; the unbound is reported, never rewritten (seshat#150, #149)",
       %{wren: w} do
    s = w.slug
    repo = {:resident, w.id}
    {:ok, _} = Seshat.write(w.id, "writing/target.md", "# Target\n", w.actor)

    text =
      "See #{s}:writing/target, and #{s}:writing/never.\n\nAgain #{s}:writing/target here.\n"

    {:ok, _} = Seshat.write(w.id, "writing/citing.md", text, w.actor)

    # The order (#149): nothing before the rebuild, nothing unnamed.
    assert {:error, %{kind: :seshat_migration_refused}} = CitationMigration.plan(repo)
    {:ok, _} = IdentityRebuild.run_resident(w.id)
    configure(%{{:apsu, :server_name} => nil})
    assert {:error, %{kind: :seshat_migration_refused}} = CitationMigration.plan(repo)
    configure(%{{:apsu, :server_name} => "home.example"})

    [bound] = for r <- Seshat.references(w.id, "writing/citing.md"), r.resolved, do: r.binding

    {:ok, plan} = CitationMigration.plan(repo)
    full = "#{s}@home.example:writing/target.md"

    assert Enum.map(plan.entries, &{&1.old, &1.new, &1.file, &1.line}) == [
             {"#{s}:writing/target", full, "writing/citing.md", 1},
             {"#{s}:writing/target", full, "writing/citing.md", 3}
           ]

    never = "#{s}:writing/never"
    assert [%{string: ^never, why: "unbound"}] = Enum.filter(plan.report, & &1.string)

    # Her consent, once, naming each string.
    {:ok, %{state: "asked"}} = CitationMigration.ask(w.id)
    [letter] = Enum.filter(Kumbukumbu.letters(w.id), &(&1.text =~ "citation migration"))
    assert letter.text =~ "#{s}:writing/target becomes #{full}"
    assert {:error, %{kind: :seshat_migration_refused}} = CitationMigration.ask(w.id)
    assert {:error, _} = CitationMigration.run(repo)

    assert {:error, _} = CitationMigration.answer(w.id, "yes", nil, Actor.new(:resident, "other"))
    # Hers, through her tool.
    turn = %{resident_id: w.id, session_key: w.chat, turn_ref: "t-yes", resident: w.actor}

    assert Tools.run("citation_migration_answer", ~s({"consent": "yes", "note": "fine"}), turn) =~
             "Your yes is recorded"

    assert %{state: "accepted", note: "fine"} = CitationMigration.state(repo)
    assert {:error, _} = CitationMigration.answer(w.id, "no", nil, w.actor)

    {:ok, %{commit: sha, entries: [_, _]}} = CitationMigration.run(repo)

    assert words(w.id, "writing/citing.md") ==
             "See #{full}, and #{s}:writing/never.\n\nAgain #{full} here.\n"

    assert [
             %{old: _, new: ^full, commit: ^sha, act: "migration", by: "the citation migration"},
             _
           ] =
             RewriteMaps.all(repo)

    # Her report lists her own rewrites: old, new and where (2.25 q7).
    assert [
             %{new: ^full, where: "writing/citing.md:1"},
             %{new: ^full, where: "writing/citing.md:3"}
           ] =
             CitationMigration.report(w.id).rewrites

    rows = Map.new(Seshat.references(w.id, "writing/citing.md"), &{&1.target, &1})
    assert %{binding: ^bound, resolved: true} = rows[full]
    assert %{binding: "unbound"} = rows["#{s}:writing/never"]
    assert CitationMigration.done?(repo)
  end

  test "her no keeps her spellings; a rename respells a server through the same machinery; once every scope is done the refusal is on (seshat#150, apsu#64, seshat#148)",
       %{wren: w} do
    s = w.slug
    repo = {:resident, w.id}
    {:ok, _} = Seshat.write(w.id, "writing/target.md", "# Target\n", w.actor)
    {:ok, _} = Seshat.write(w.id, "writing/citing.md", "See #{s}:writing/target.\n", w.actor)
    {:ok, _} = IdentityRebuild.run_all()
    configure(%{{:apsu, :server_name} => "home.example"})

    {:ok, %{state: "asked"}} = CitationMigration.ask(w.id)
    {:ok, %{state: "declined"}} = CitationMigration.answer(w.id, "no", "keep mine", w.actor)
    assert {:error, _} = CitationMigration.run(repo)
    assert CitationMigration.done?(repo)
    assert words(w.id, "writing/citing.md") == "See #{s}:writing/target.\n"

    # The refusal waits on the platform's mark.
    refute AtWrite.enforced?()
    {:ok, %{done: true}} = CitationMigration.run_all()
    assert RebuildMark.done?(:platform) and AtWrite.enforced?()

    # A rename: every string naming the old spelling names the new one.
    {:ok, _} =
      Seshat.write(w.id, "writing/full.md", "At #{s}@home.example:writing/target.md.\n", w.actor)

    {:ok, %{entries: [entry]}} = CitationMigration.rename(repo, "home.example", "new.example")
    assert entry.new == "#{s}@new.example:writing/target.md"
    assert words(w.id, "writing/full.md") == "At #{s}@new.example:writing/target.md.\n"
    assert List.last(RewriteMaps.all(repo)).act == "rename"
  end
end
