defmodule Oneiroi.Seshat.AtWriteTest do
  @moduledoc """
  The refusal at write (seshat#148), on only behind the rebuild's mark
  and the migration's (#149's order): each write path refuses a citation
  that does not resolve for its writer and writes nothing; a short form
  is stored canonical with its rewrites; a carried string is never the
  refusal (#149). Records nobody edits as citers (#145): a journal row's
  citations bound at its writing and found by cited-by; a citation
  attached to a bookmark, resolving when attached, with who and why; the
  rebuild's sweep binding records from before it. And the migration's
  respelling of a house's legacy pull request artifacts (sunna#212).
  All on the suite's scratch repositories.
  """
  use Oneiroi.DataCase, async: false

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Citations.AtWrite
  alias Oneiroi.Seshat.Citations.Canonical
  alias Oneiroi.Seshat.Citations.CitationMigration
  alias Oneiroi.Seshat.Citations.IdentityRebuild
  alias Oneiroi.Seshat.Sources.Externals
  alias Oneiroi.Seshat.Store
  alias Oneiroi.Seshat.Tables
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna
  alias Oneiroi.Sunna.Queue.Service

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

    {:ok, andrew: andrew, wren: wren, household: witness.id}
  end

  # The order (#149): the rebuild over every scope, this server named,
  # the migration done; then the refusal is on.
  defp enforce! do
    {:ok, _} = IdentityRebuild.run_all()
    configure(%{{:apsu, :server_name} => "home.example"})
    {:ok, %{done: true}} = CitationMigration.run_all()
    assert AtWrite.enforced?()
  end

  defp failures(%{details: details}), do: Keyword.fetch!(details, :failures)

  test "a document write: passed before the order's marks; then refused naming each failing citation, nothing written; a short form stored canonical; a carried string never the refusal (seshat#148, #149)",
       %{wren: w} do
    s = w.slug
    {:ok, _} = Seshat.write(w.id, "writing/target.md", "# Target\n", w.actor)

    # Before the marks a write passes as written.
    {:ok, %{rewrites: []}} =
      Seshat.write(w.id, "writing/old.md", "Once #{s}:writing/gone.\n", w.actor)

    enforce!()

    assert {:error, %{kind: :seshat_citation_refused} = e} =
             Seshat.write(w.id, "writing/new.md", "See #{s}:writing/missing.\n", w.actor)

    missing = "#{s}:writing/missing"
    assert [%{citation: ^missing, reason: :no_document_holds}] = failures(e)
    assert SimaQian.repo_text({:resident, w.id}, "writing/new.md") == nil

    # Another server (apsu#64), a turn the session never held
    # (kumbukumbu#163), a source commissioned with no copy yet (seshat#151).
    url = "https://example.org/later"
    {:ok, _, _} = Seshat.commission_external(w.id, nil, url, w.actor)

    for {cite, reason} <- [
          {"#{s}@other.example:writing/target.md", :unreachable_server},
          {"#{s}:transcript/#{w.chat}/t-never", :turn_not_found},
          {"#{s}:web/#{Externals.web_key(url)}", :commissioned_no_copy}
        ] do
      assert {:error, %{kind: :seshat_citation_refused} = e} =
               Seshat.write(w.id, "writing/new.md", "See #{cite}.\n", w.actor)

      assert [%{citation: ^cite, reason: ^reason}] = failures(e)
    end

    # A short form stored canonical, the answer listing the rewrite.
    full = "#{s}@home.example:writing/target.md"

    {:ok, %{rewrites: [%{from: from, to: ^full}]}} =
      Seshat.write(w.id, "writing/b.md", "See #{s}:writing/target.\n", w.actor)

    assert from == "#{s}:writing/target"
    assert SimaQian.repo_text({:resident, w.id}, "writing/b.md") == "See #{full}.\n"

    # A carried string: kept as written, never the refusal.
    {:ok, %{rewrites: []}} =
      Seshat.write(w.id, "writing/old.md", "Once #{s}:writing/gone.\nAnd more.\n", w.actor)

    assert SimaQian.repo_text({:resident, w.id}, "writing/old.md") =~ "#{s}:writing/gone"
  end

  test "a platform write passes unchecked, and a citation in it that would not resolve is a finding in her migration report (seshat#148's exemption)",
       %{wren: w} do
    enforce!()
    platform = Actor.new(:platform, "letters")
    missing = "#{w.slug}:writing/missing"

    assert {:ok, %{rewrites: []}} =
             Seshat.write(w.id, "writing/from-platform.md", "See #{missing}.\n", platform)

    assert SimaQian.repo_text({:resident, w.id}, "writing/from-platform.md") =~ missing

    assert [
             %{
               "citation" => ^missing,
               "reason" => "no_document_holds",
               "by" => "platform:letters"
             }
           ] =
             CitationMigration.report(w.id).platform_writes

    assert [%{"citation" => ^missing}] = Seshat.citation_platform_findings()
  end

  test "every other write path refuses a citation that does not resolve for its writer: a journal row, a scene, a bookmark, a letter, a house post and reply, a queue note, a decision's note (seshat#148)",
       %{wren: w, household: h} do
    enforce!()
    bad = "see #{w.slug}:writing/missing"

    refused? = fn result ->
      assert {:error, %{kind: :seshat_citation_refused}} = result
    end

    refused?.(Seshat.journal_add(w.id, nil, "note", bad, w.actor))
    refused?.(Seshat.scene_write(w.id, %{"title" => "A scene", "summary" => bad}, w.actor))

    refused?.(Kumbukumbu.add_bookmark(w.id, %{anchor_at: DateTime.utc_now(), line: bad}, w.actor))

    refused?.(Kumbukumbu.send_letter(w.id, w.chat, %{to: "house", text: bad}, w.actor))
    refused?.(Seshat.household_post(w.actor, %{"title" => "T", "content" => bad}))
    refused?.(Seshat.household_reply(w.actor, "t", %{"content" => bad}))
    refused?.(HouseQueue.finish(h, 1, "1.1", %{note: bad}, w.actor))
    refused?.(HouseQueue.decide(h, 1, "1.2", %{outcome: "approved", note: bad}, w.actor))

    # Nothing written: no row, no bookmark, no letter of hers.
    assert Kumbukumbu.bookmarks(w.id) == []

    assert Scope.resident(w.id, fn ->
             {Tables.all_journal_entries(), Tables.all_scenes()}
           end) == {[], []}

    refute Enum.any?(Kumbukumbu.letters(w.id), &(&1.text == bad))
  end

  test "records as citers: a journal row's citation bound at its writing and found by cited-by; a citation attached to a bookmark resolves when attached, with who and why, the bookmark's words untouched (seshat#145, #148)",
       %{wren: w} do
    s = w.slug
    {:ok, _} = Seshat.write(w.id, "writing/target.md", "# Target\n", w.actor)
    enforce!()
    full = "#{s}@home.example:writing/target.md"

    {:ok, %{day: day, number: n, rewrites: [%{to: ^full}]}} =
      Seshat.journal_add(w.id, nil, "note", "Read #{s}:writing/target today", w.actor)

    [row] = Seshat.record_citations_of(w.id, "journal", "#{day}/#{n}")
    assert %{target: ^full, attached_by: nil} = row
    assert is_binary(row.binding) and row.binding not in ["unbound", "ambiguous"]

    {:ok, number} =
      Kumbukumbu.add_bookmark(
        w.id,
        %{session_key: w.chat, anchor_ref: "t-1", anchor_at: DateTime.utc_now(), line: "a line"},
        w.actor
      )

    b = to_string(number)

    assert {:error, %{kind: :seshat_attach_refused}} =
             Seshat.attach_citation(w.id, "bookmark", b, "#{s}:writing/missing", w.actor, "why")

    assert {:error, %{kind: :seshat_attach_refused}} =
             Seshat.attach_citation(w.id, "bookmark", b, full, w.actor, " ")

    assert {:error, %{kind: :seshat_attach_refused}} =
             Seshat.attach_citation(w.id, "position", "1", full, w.actor, "why")

    assert {:error, %{kind: :seshat_attach_refused}} =
             Seshat.attach_citation(w.id, "bookmark", "999", full, w.actor, "why")

    {:ok, %{attached_by: by}} =
      Seshat.attach_citation(w.id, "bookmark", b, full, w.actor, "it exists now")

    assert by == "resident:#{w.id}"

    assert [%{target: ^full, note: "it exists now"}] =
             Seshat.record_citations_of(w.id, "bookmark", b)

    assert %{line: "a line"} = Kumbukumbu.bookmark(w.id, number) |> elem(1)

    records = for r <- Seshat.cited_by(w.id, full), r.record, do: {r.record.kind, r.record.id}
    assert {"journal", "#{day}/#{n}"} in records
    assert {"bookmark", b} in records
  end

  test "the rebuild's sweep records a record from before it, bound at its event's instant (seshat#145, #149)",
       %{wren: w} do
    s = w.slug
    {:ok, _} = Seshat.write(w.id, "writing/target.md", "# Target\n", w.actor)

    {:ok, %{day: day, number: n}} =
      Seshat.journal_add(w.id, nil, "note", "Read #{s}:writing/target", w.actor)

    id = "#{day}/#{n}"

    # As if written before this build: no row at all.
    Scope.resident(w.id, fn ->
      Oneiroi.Repo.delete_all(Store.RecordReference)
    end)

    assert Seshat.record_citations_of(w.id, "journal", id) == []
    {:ok, figures} = IdentityRebuild.run_resident(w.id)
    assert figures["record_occurrences"] >= 1
    [row] = Seshat.record_citations_of(w.id, "journal", id)
    assert is_binary(row.binding) and row.binding not in ["unbound", "ambiguous"]
    assert row.moment =~ "at:"
  end

  test "the migration respells a house's legacy pull request artifacts to the full form, one queue event a task (sunna#212, seshat#150)",
       %{andrew: andrew, household: h, wren: w} do
    :ok = Service.open_project(h, %{slug: "q", name: "Q"}, andrew)

    layers = [
      [%{name: "Build it", type: "implement", role: "builder", artifact: "pr"}],
      [%{name: "Release", type: "release", role: "witness", artifact: "pr", destination: "main"}]
    ]

    :ok = Service.define_template(h, "flow", %{title: "Flow", layers: layers}, andrew)

    {:ok, t} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "q",
          slug: "t",
          title: "T",
          outcome: "done",
          owner: "resident:#{w.id}",
          template: "flow"
        },
        w.actor
      )

    :ok = Sunna.queue_fill_slot(h, t, "pr", "github:pr/777", andrew)
    full = "github/#{Canonical.pulls_repo()}:pr/777"

    :ok = CitationMigration.queue({:household, h})
    artifacts = Sunna.queue_artifacts(h)
    assert artifacts != []
    assert Enum.all?(artifacts, &(&1.artifact == full))

    # Again, nothing left to respell.
    :ok = CitationMigration.queue({:household, h})
    assert Enum.all?(Sunna.queue_artifacts(h), &(&1.artifact == full))
  end
end
