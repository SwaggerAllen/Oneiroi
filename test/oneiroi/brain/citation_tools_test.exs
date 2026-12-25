defmodule Oneiroi.Brain.CitationToolsTest do
  @moduledoc """
  Her citation tools (brain#180): a write answers with each short form
  it stored canonical, and a refused one names each failing citation
  with its reason; a citation attached to a record of hers afterwards;
  cited-by by the target's identity, with the string, pin and anchor,
  who attached one and when, and a session's cited turns apart; and the
  speech surface (seshat#148): her turn's citations that do not resolve,
  or are short forms, said back in one line after the turn, her words
  untouched. On the suite's scratch repositories, behind the order's
  marks (#149).
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)
    {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
    wren = %{id: id, slug: slug, actor: Actor.new(:resident, id), dir: dir, chat: chat}

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(wren.id))
      File.rm_rf!(wren.dir)
    end)

    {:ok, _} = Seshat.write(id, "writing/target.md", "# Target\n", wren.actor)
    {:ok, _} = IdentityRebuild.run_all()
    configure(%{{:apsu, :server_name} => "home.example"})
    {:ok, %{done: true}} = CitationMigration.run_all()
    assert AtWrite.enforced?()

    {:ok, wren: wren, andrew: andrew}
  end

  defp run(name, args, w),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: w.id,
        slug: w.slug,
        session_key: w.chat,
        turn_ref: "t-1",
        resident: w.actor,
        started_at: Clock.now()
      })

  test "a write answers with each short form it stored canonical; a refused one names each failing citation with its reason, nothing written",
       %{wren: w} do
    short = "#{w.slug}:writing/target"
    full = "#{w.slug}@home.example:writing/target.md"
    stored = "Stored canonical: #{short} as #{full}."

    assert run("document_write", %{path: "writing/a.md", content: "See #{short}.\n"}, w) =~ stored
    assert run("journal_add", %{kind: "note", text: "Read #{short}"}, w) =~ stored
    assert run("bookmark_add", %{line: "About #{short}"}, w) =~ stored

    missing = "#{w.slug}:writing/missing"
    refused = run("document_write", %{path: "writing/b.md", content: "See #{missing}.\n"}, w)
    assert refused =~ "Not done"
    assert refused =~ "#{missing}: no document holds"
    assert SimaQian.repo_text({:resident, w.id}, "writing/b.md") == nil
  end

  test "a citation attached to her record afterwards, and cited-by by any spelling with the string, pin and anchor and who attached it when",
       %{wren: w} do
    full = "#{w.slug}@home.example:writing/target.md"
    assert run("bookmark_add", %{line: "A line"}, w) =~ "Bookmarked as #1."

    refused =
      run(
        "citation_attach",
        %{kind: "bookmark", id: "1", citation: "#{w.slug}:writing/gone", note: "ahead"},
        w
      )

    assert refused =~ "Not done"

    assert run(
             "citation_attach",
             %{kind: "bookmark", id: "1", citation: "#{full}#target", note: "it exists now"},
             w
           ) =~ "Attached #{full}#target to bookmark/1"

    assert %{line: "A line"} = Kumbukumbu.bookmark(w.id, 1) |> elem(1)

    # Any spelling of the target: the short form finds the attached full one.
    listed = run("library_cited_by", %{target: "#{w.slug}:writing/target"}, w)
    assert listed =~ "bookmark/1 cites #{full}#target"
    assert listed =~ "anchor target"
    assert listed =~ ~r/attached \d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC by you/
  end

  test "the speech surface: her turn's citations that do not resolve, with their reason, and short forms with their full form; never a refusal (seshat#148)",
       %{wren: w, andrew: andrew} do
    short = "#{w.slug}:writing/target"
    missing = "#{w.slug}:writing/missing"
    said = Seshat.spoken_citations(w.actor, "I meant #{missing} and #{short}.")

    assert [
             %{citation: ^missing, reason: :no_document_holds, form: nil},
             %{citation: ^short, form: form}
           ] = said

    assert form == "#{w.slug}@home.example:writing/target.md"
    assert Seshat.spoken_citations(Actor.platform(), "#{missing}") == []

    # Her chat turn: her words kept whole, and one line after them.
    words = "I meant #{missing} and #{short}."
    Fake.clear()
    Fake.script(fn _ -> {:ok, words} end, for: w.id)
    {:ok, %{turn_ref: ref}} = Brain.turn(w.id, w.chat, "Which did you mean?", andrew)
    {:ok, _scope, messages} = Kumbukumbu.transcript({:resident, w.id}, w.chat)
    turn = Enum.filter(messages, &(&1.turn_ref == ref))

    assert [%{role: "assistant", content: ^words}, %{role: "system", content: line}] =
             Enum.take(turn, -2)

    assert line =~ "#{missing} does not resolve: no document holds"
    assert line =~ "#{short} is short for #{form}"
  end
end
