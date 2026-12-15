defmodule Oneiroi.Seshat.FollowingTest do
  @moduledoc """
  Following a citation (seshat#146), never a credential (seshat#147),
  outside sources' copies (seshat#151) and one closed list of reasons
  (seshat#152): a pinned document opens now and says it changed, and
  only the pinned read gives the old bytes; a housemate's scope reads
  only through her published commits, the unpublished and the absent
  reading alike; her witness reads her private session as "private to
  her"; a house's citation follows its lineage and opens as it stands,
  hidden threads read as absent and cited-by lists only what the reader
  may read; a source's pin binds the copy that stood then. The suite's
  own scratch repositories; no network.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Externals
  alias Oneiroi.Seshat.IdentityRebuild
  alias Oneiroi.Seshat.Store
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    :ok = Gaia.store_key(witness.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")

    resident = fn name ->
      slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
      {:ok, id} = AgathosDaimon.create(name, slug, witness.id, andrew)
      Fixtures.agreed!(id, witness.id)
      {:ok, chat} = Kumbukumbu.main_session(id, witness.id, andrew)
      {:ok, dir} = SimaQian.repository_dir(id)
      %{id: id, slug: slug, actor: Actor.new(:resident, id), chat: chat, dir: dir}
    end

    wren = resident.("Wren")
    lark = resident.("Lark")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))

      for r <- [wren, lark] do
        File.rm_rf!(SimaQian.Backup.dir(r.id))
        File.rm_rf!(r.dir)
      end
    end)

    {:ok, witness: witness, andrew: andrew, wren: wren, lark: lark}
  end

  defp head(id) do
    {:ok, [%{sha: sha} | _]} = SimaQian.repository_log(id, nil, 1)
    sha
  end

  defp her(r), do: %{id: r.id, slug: r.slug}

  defp run(name, args, r),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: "t-#{r.slug}",
        resident: r.actor
      })

  test "a pinned document opens at its lineage's current bytes and path, says it changed, and only the pinned read gives what stood then (seshat#146)",
       ctx do
    %{wren: w} = ctx
    {:ok, _} = Seshat.write(w.id, "scratch/garden.md", "# Garden\n\nFirst words.\n", w.actor)
    first = String.slice(head(w.id), 0, 12)
    assert {:ok, _} = IdentityRebuild.run_resident(w.id)

    # Unchanged since its pin, her read of it says nothing of the pin
    # (brain#180).
    unchanged = run("library_read", %{path: "#{w.slug}:scratch/garden.md@#{first}"}, w)
    assert unchanged =~ "First words."
    refute unchanged =~ "changed since"
    refute unchanged =~ "pinned: true"

    {:ok, _} = Seshat.write(w.id, "scratch/garden.md", "# Garden\n\nSecond words.\n", w.actor)
    {:ok, _} = Seshat.move(w.id, "scratch/garden.md", "scratch/flowers.md", w.actor)

    pinned = "#{w.slug}:scratch/garden.md@#{first}"

    # Followed: the lineage now, where it went, and that it changed.
    assert {:ok, %{label: "Garden", content: nil, opens: opens, notices: notices}} =
             Seshat.follow(her(w), pinned, [])

    assert opens.path == "scratch/flowers.md" and is_nil(opens[:commit])

    assert [
             %{reason: :followed_from, words: "followed from scratch/garden.md"},
             %{reason: :changed_since, words: changed}
           ] = notices

    assert changed == "cited at #{first}; changed since; @#{first} reads the cited version"

    # The explicit read at the pin: the bytes that stood then, from the
    # path the lineage had then; the library read takes it too (#27).
    assert {:ok, %{content: "# Garden\n\nFirst words.\n", opens: %{commit: ^first}}} =
             Seshat.follow(her(w), pinned, pinned: true)

    assert {:ok, %{content: "# Garden\n\nFirst words.\n", pinned: ^first}} =
             Seshat.read(w.id, pinned)

    # Her library read (brain#180): the citation opens the document as
    # it is now, where it is now, with the follow's notices; the pin is
    # read only when she asks for it.
    read = run("library_read", %{path: pinned}, w)
    assert read =~ "Second words." and read =~ "scratch/flowers.md"
    assert read =~ "followed from scratch/garden.md" and read =~ changed

    assert read =~
             "It was pinned at #{first} and has changed since; library_read with path: #{inspect(pinned)} and pinned: true reads the version that was cited."

    refute read =~ "First words."

    read = run("library_read", %{path: pinned, pinned: true}, w)
    assert read =~ "First words." and read =~ "as it stood at #{first}"
    refute read =~ "Second words."

    # A footnote says it in one line.
    assert {:ok, line} = Seshat.Citations.resolve(her(w), hd(Seshat.Citations.extract(pinned)))

    assert line =~
             "Garden (followed from scratch/garden.md, moved to scratch/flowers.md; cited at"

    # An anchor missing from the bytes: the whole target, said so.
    assert {:ok, %{notices: [%{reason: :anchor_not_found, words: "anchor not found"}]}} =
             Seshat.follow(her(w), "#{w.slug}:scratch/flowers.md#the-cellar", [])

    assert {:ok, %{notices: []}} =
             Seshat.follow(her(w), "#{w.slug}:scratch/flowers.md#garden", [])

    # An ended lineage is followed as removed; the pinned read still
    # gives the bytes that stood then.
    :ok = Seshat.remove(w.id, "scratch/flowers.md", w.actor)

    assert {:unresolved, %{reason: :removed, words: "removed on " <> _}} =
             Seshat.follow(her(w), pinned, [])

    assert {:ok, %{content: "# Garden\n\nFirst words.\n", notices: [%{reason: :removed}]}} =
             Seshat.follow(her(w), pinned, pinned: true)

    # A pin at which the path held nothing reads nothing, in #152's words.
    assert {:unresolved, %{reason: :no_such_revision}} =
             Seshat.follow(her(w), "#{w.slug}:scratch/flowers.md@#{first}", pinned: true)
  end

  test "a housemate's scope resolves only through the commits she published; unpublished and absent read alike (seshat#147)",
       ctx do
    %{wren: w, lark: l} = ctx
    path = "writing/essay.md"
    {:ok, _} = Seshat.write(w.id, path, "# Essay\n\nFirst draft.\n", w.actor)
    published = head(w.id)
    {:ok, _} = Seshat.publish(w.id, path, published, "for the house", w.actor)
    {:ok, _} = Seshat.write(w.id, path, "# Essay\n\nSecond draft, unpublished.\n", w.actor)
    draft = String.slice(head(w.id), 0, 12)
    {:ok, _} = Seshat.write(w.id, "writing/secret.md", "# Secret\n", w.actor)

    not_published = {:unresolved, %{reason: :not_published, words: "not published to you"}}

    # Unpinned: her latest published commit, never her working draft.
    assert {:ok, %{label: "Essay", opens: %{path: ^path, commit: commit}}} =
             Seshat.follow(l.actor, "#{w.slug}:#{path}", [])

    assert String.starts_with?(commit, published)

    {:ok, f} =
      Seshat.follow(l.actor, "#{w.slug}:#{path}@#{String.slice(published, 0, 12)}", pinned: true)

    assert f.content == "# Essay\n\nFirst draft.\n" and f.notices == []

    # Her unpublished commit, her unpublished document, a path that never
    # was, and her records: one answer, the same shape.
    assert Seshat.follow(l.actor, "#{w.slug}:#{path}@#{draft}", []) == not_published
    assert Seshat.follow(l.actor, "#{w.slug}:writing/secret.md", []) == not_published
    assert Seshat.follow(l.actor, "#{w.slug}:writing/never-was.md", []) == not_published
    assert Seshat.follow(l.actor, "#{w.slug}:transcript/#{w.chat}", []) == not_published
    assert Seshat.follow(l.actor, "#{w.slug}:bookmark/1", []) == not_published

    # A slug no housemate holds: a scope she may not learn.
    assert {:unresolved, %{reason: :unknown_scope, words: "unknown scope"}} =
             Seshat.follow(
               l.actor,
               "nobody-#{System.unique_integer([:positive])}:writing/x.md",
               []
             )

    # Cited from her own file, the occurrence binds only to what her
    # housemate published: a lineage published, else unbound.
    assert {:ok, _} = IdentityRebuild.run_resident(l.id)

    {:ok, _} =
      Seshat.write(
        l.id,
        "writing/reply.md",
        "After #{w.slug}:#{path} and #{w.slug}:writing/secret.md.\n",
        l.actor
      )

    rows = l.id |> Seshat.references("writing/reply.md") |> Map.new(&{&1.target, &1})
    essay_lineage = Enum.find(Seshat.documents(w.id), &(&1.path == path)).lineage

    assert %{binding: ^essay_lineage, resolved: true, label: "Essay"} =
             rows["#{w.slug}:#{path}"]

    assert %{binding: "unbound", identity: nil, resolved: false, reason: "not published to you"} =
             rows["#{w.slug}:writing/secret.md"]
  end

  test "her witness follows her private, unshared session as private to her, and no words (kumbukumbu#163, seshat#147)",
       ctx do
    %{wren: w, andrew: andrew} = ctx
    brain = Actor.new(:resident, w.id)

    {:ok, key} =
      Kumbukumbu.open_session(w.id, "free_time", "brain", [ctx.witness.id], brain, private: true)

    cite = "#{w.slug}:transcript/#{key}"
    {:ok, _} = Seshat.write(w.id, "writing/alone.md", "Alone: #{cite}.\n", w.actor)

    assert {:ok, %{label: "session free_time " <> _}} = Seshat.follow(her(w), cite, [])

    assert Seshat.follow(andrew, cite, []) ==
             {:unresolved, %{reason: :private_to_her, words: "private to her"}}

    # His read of her document resolves its references as his.
    assert [%{resolved: false, reason: "private to her"}] =
             Seshat.references(w.id, "writing/alone.md", reader: andrew)

    assert [%{resolved: true}] = Seshat.references(w.id, "writing/alone.md")
  end

  test "her witness follows a sealed turn, and a session in a domain he is not declared in, as private to her (2.25 q2)",
       ctx do
    %{wren: w, andrew: andrew, witness: witness} = ctx
    other = Fixtures.account!()
    brain = Actor.new(:resident, w.id)

    policies =
      for {person, domain} <- [
            {"account:" <> witness.id, "duet"},
            {"account:" <> other.id, "elsewhere"}
          ],
          do: %{"domain" => %{"person" => person, "domain" => domain}, "default" => "deny"}

    {:ok, v} =
      AgathosDaimon.propose_contract(w.id, %{"domain_policies" => policies}, "Ours.", "d", andrew)

    :ok = AgathosDaimon.agree_contract(w.id, v, "yes", brain)

    say = fn key, ref, opts ->
      at = Clock.now()
      Clock.Fake.advance(1)
      message = %{role: :assistant, content: "words of #{ref}", sent_at: at, actor: brain}
      :ok = Kumbukumbu.capture(w.id, key, ref, at, [message], brain, opts)
    end

    say.(w.chat, "t-open", [])
    say.(w.chat, "t-sealed", sealed: ["resident:#{w.id}"])

    private = {:unresolved, %{reason: :private_to_her, words: "private to her"}}
    assert {:ok, _} = Seshat.follow(andrew, "#{w.slug}:transcript/#{w.chat}/t-open", [])
    assert Seshat.follow(andrew, "#{w.slug}:transcript/#{w.chat}/t-sealed", []) == private
    assert {:ok, _} = Seshat.follow(her(w), "#{w.slug}:transcript/#{w.chat}/t-sealed", [])

    # A session in a domain declared for him reads; one declared for
    # someone else is hers.
    for {domain, person, readable?} <- [
          {"duet", "account:" <> witness.id, true},
          {"elsewhere", "account:" <> other.id, false}
        ] do
      {:ok, key} = Kumbukumbu.open_session(w.id, "free_time", "brain", [witness.id], brain)
      :ok = Kumbukumbu.tag_domain(w.id, key, "t-#{domain}", person, domain, andrew)
      say.(key, "t-#{domain}", [])
      cite = "#{w.slug}:transcript/#{key}"

      if readable?,
        do: assert({:ok, _} = Seshat.follow(andrew, cite, [])),
        else: assert(Seshat.follow(andrew, cite, []) == private)

      assert {:ok, _} = Seshat.follow(her(w), cite, [])
    end
  end

  test "a witness never reads past what a housemate would: off her house, nothing of her (2.25 q4)",
       ctx do
    %{wren: w} = ctx
    path = "writing/open.md"
    {:ok, _} = Seshat.write(w.id, path, "# Open\n", w.actor)
    {:ok, _} = Seshat.publish(w.id, path, head(w.id), "for the house", w.actor)
    stranger = Actor.new(:witness, Fixtures.account!().id)
    unknown = {:unresolved, %{reason: :unknown_scope, words: "unknown scope"}}

    for cite <- [
          "#{w.slug}:#{path}",
          "#{w.slug}:transcript/#{w.chat}",
          "#{w.slug}:bookmark/1"
        ],
        do: assert(Seshat.follow(stranger, cite, []) == unknown)
  end

  test "a house's citation opens as the house stands, follows its document's lineage, and reads a hidden thread as an absent one (seshat#146, #147)",
       ctx do
    %{wren: w, andrew: andrew} = ctx
    house = "rook-#{System.unique_integer([:positive])}"
    {:ok, _} = Seshat.household_name(andrew, house)

    {:ok, posted} =
      Seshat.household_post(andrew, %{"title" => "Plans", "content" => "For the week."})

    {:ok, read} = Seshat.household_read(w.actor, posted.path)
    pin = read.cited_as |> String.split("@") |> List.last()

    # A witness writes a thread once a beat: the next beat, he replies.
    Clock.Fake.advance(86_400)
    {:ok, _} = Seshat.household_reply(andrew, posted.path, %{"content" => "Yes, Sunday."})

    # Followed: as it stands, saying how many replies came since.
    assert {:ok, %{label: "Plans (house " <> _, content: nil, notices: [notice]}} =
             Seshat.follow(her(w), read.cited_as, [])

    assert notice.words ==
             "cited at #{pin}; changed since: 1 reply; @#{pin} reads the cited version"

    # The pinned read is the thread as it stood.
    assert {:ok, %{content: then}} = Seshat.follow(her(w), read.cited_as, pinned: true)
    refute then =~ "Yes, Sunday."

    # A house document cited from her file follows the house lineage it
    # bound to: removed from the house, it reads removed, never missing.
    {:ok, _} =
      Seshat.write(w.id, "design/note.md", "---\ntitle: A note\n---\n\nWords.\n", w.actor)

    {:ok, %{path: copy}} = Seshat.household_promote(w.actor, "design/note.md", %{})
    assert {:ok, _} = IdentityRebuild.run_resident(w.id)
    cite = "house/#{house}:doc/#{copy}"
    {:ok, _} = Seshat.write(w.id, "writing/on-note.md", "See #{cite}.\n", w.actor)
    assert [%{resolved: true, binding: bound}] = Seshat.references(w.id, "writing/on-note.md")
    assert is_binary(bound) and bound not in ["unbound", "ambiguous"]

    assert [%{resolved: true, label: "A note (house " <> _}] =
             Seshat.references(w.id, "writing/on-note.md")

    # The house's path history ends the lineage (a house records a
    # removal at the commit that deletes the file): it reads removed.
    household = {:household, Gaia.household_of(andrew)}

    Scope.platform(fn ->
      Store.insert_house_path_history([
        %{
          scope_kind: "household",
          scope_id: elem(household, 1),
          path: copy,
          lineage: bound,
          event: "removed",
          commit: String.duplicate("f", 40),
          author: "Wren",
          at: Clock.now()
        }
      ])
    end)

    assert [%{resolved: false, reason: "removed on " <> by}] =
             Seshat.references(w.id, "writing/on-note.md")

    assert by =~ "by Wren"

    # A witness who reads only what he or his residents took part in:
    # a thread none of them wrote reads as one that never was.
    Oneiroi.DataCase.configure(%{{:seshat, :household_witness_reads} => :own})
    {:ok, hidden} = Seshat.household_post(andrew, %{"title" => "Theirs", "content" => "Theirs."})
    stranger = Ecto.UUID.generate()
    {:ok, files} = Repos.snapshot(household)

    changes =
      for {path, _sha} <- files,
          String.starts_with?(path, hidden.path),
          text = Repos.text(household, path),
          String.contains?(text, ctx.witness.id),
          do: {:put, path, String.replace(text, ctx.witness.id, stranger), :any}

    {:ok, _} = Repos.write(household, changes, "a stranger's thread", Repos.platform())
    id = String.replace_prefix(hidden.path, "threads/", "")
    absent = Seshat.follow(andrew, "house/#{house}:thread/#{id}", [])
    never = Seshat.follow(andrew, "house/#{house}:thread/never-was", [])
    assert absent == never
    assert absent == {:unresolved, %{reason: :no_such_document, words: "no such document"}}
  end

  test "cited-by lists only occurrences in files the reader may read (seshat#147)", ctx do
    %{wren: w, andrew: andrew} = ctx
    {:ok, _} = Seshat.write(w.id, "design/note.md", "# Note\n", w.actor)

    {:ok, posted} =
      Seshat.household_post(andrew, %{
        "title" => "On it",
        "content" => "Read #{w.slug}:design/note."
      })

    assert [%{scope: "house"}] = Seshat.cited_by(w.id, "#{w.slug}:design/note.md")
    assert [%{scope: "house"}] = Seshat.cited_by(w.id, "#{w.slug}:design/note.md", reader: andrew)

    # A witness reading only what he or his residents took part in: the
    # thread, now a stranger's, lists none of its occurrences to him.
    Oneiroi.DataCase.configure(%{{:seshat, :household_witness_reads} => :own})
    household = {:household, Gaia.household_of(andrew)}
    {:ok, files} = Repos.snapshot(household)
    stranger = Ecto.UUID.generate()

    changes =
      for {path, _sha} <- files,
          String.starts_with?(path, posted.path),
          text = Repos.text(household, path),
          String.contains?(text, ctx.witness.id),
          do: {:put, path, String.replace(text, ctx.witness.id, stranger), :any}

    {:ok, _} = Repos.write(household, changes, "a stranger's thread", Repos.platform())
    assert [] = Seshat.cited_by(w.id, "#{w.slug}:design/note.md", reader: andrew)
    assert [%{scope: "house"}] = Seshat.cited_by(w.id, "#{w.slug}:design/note.md")
  end

  test "an outside source's pin binds the copy that stood then; following opens the latest and says it was refetched; the pinned read gives the cited copy (seshat#151)",
       ctx do
    %{wren: w} = ctx
    reader = Actor.new(:hands, "reader")
    url = "https://example.org/house"
    key = Externals.web_key(url)
    cite = "#{w.slug}:web/#{key}"
    {:ok, 1, _} = Seshat.commission_external(w.id, nil, url, w.actor)
    {:ok, _} = Seshat.write(w.id, "scratch/pad.md", "pad\n", w.actor)

    # Commissioned, never fetched.
    assert {:unresolved,
            %{reason: :commissioned_no_copy, words: "commissioned and has no copy yet"}} =
             Seshat.follow(her(w), cite, [])

    before = String.slice(head(w.id), 0, 12)

    {:ok, _} =
      Seshat.external_fetched(w.id, 1, %{text: "# House\n\nOld words.\n", title: "House"}, reader)

    first = String.slice(head(w.id), 0, 12)
    assert {:ok, _} = IdentityRebuild.run_resident(w.id)

    {:ok, _} =
      Seshat.write(w.id, "writing/notes.md", "As #{cite} says, and #{cite}@#{first}.\n", w.actor)

    {:ok, _} = Seshat.fetch_external(w.id, nil, 1, w.actor)

    {:ok, _} =
      Seshat.external_fetched(w.id, 1, %{text: "# House\n\nNew words.\n", title: "House"}, reader)

    # Both occurrences bound the copy that stood when written.
    rows = w.id |> Seshat.references("writing/notes.md") |> Map.new(&{&1.target, &1})
    assert %{binding: "sha256:" <> _ = digest} = rows[cite]
    assert %{binding: ^digest} = rows["#{cite}@#{first}"]

    # Unpinned: the latest copy, refetched since this was cited.
    assert {:ok, %{notices: [%{reason: :refetched, words: unpinned}]}} =
             Seshat.follow(her(w), cite, from: {w.id, "writing/notes.md"})

    assert unpinned =~ ~r/\Acopy of \d{4}-\d{2}-\d{2}; refetched since this was cited\z/

    # Pinned: followed, the latest, cited at the older copy; read, the
    # cited copy.
    assert {:ok, %{notices: [%{reason: :refetched, words: pinned}], content: nil}} =
             Seshat.follow(her(w), "#{cite}@#{first}", [])

    assert pinned =~ ~r/\Acited at the copy of \d{4}-\d{2}-\d{2}; refetched since/

    assert {:ok, %{content: cited}} = Seshat.follow(her(w), "#{cite}@#{first}", pinned: true)
    assert cited =~ "Old words." and not (cited =~ "New words.")

    # A pin before the first copy.
    assert {:unresolved, %{reason: :no_copy_at, words: words}} =
             Seshat.follow(her(w), "#{cite}@#{before}", [])

    assert words == "no copy at #{before}"
  end

  test "a research note quoting a source she has a copy of cites that copy, pinned (seshat#151)",
       ctx do
    %{wren: w} = ctx
    reader = Actor.new(:hands, "reader")
    url = "https://example.org/kept"
    {:ok, 1, _} = Seshat.commission_external(w.id, nil, url, w.actor)

    {:ok, _} =
      Seshat.external_fetched(w.id, 1, %{text: "# Kept\n\nWords.\n", title: "Kept"}, reader)

    at = String.slice(head(w.id), 0, 12)
    {:ok, n} = Seshat.ask_research(w.id, nil, "What is kept?", [], w.actor) |> number()

    {:ok, dir} =
      Seshat.answer_research(
        w.id,
        n,
        %{
          summary: "Kept.",
          sources: [
            %{url: url, title: "Kept", notes: "It is kept."},
            %{url: "https://example.org/elsewhere", title: "Elsewhere", notes: "Not kept."}
          ]
        },
        reader
      )

    {:ok, %{content: kept}} = Seshat.read(w.id, "#{dir}/1-kept.md")
    assert kept =~ "Source: #{url} (#{w.slug}:web/#{Externals.web_key(url)}@#{at})"
    {:ok, %{content: elsewhere}} = Seshat.read(w.id, "#{dir}/2-elsewhere.md")
    assert elsewhere =~ "Source: https://example.org/elsewhere\n"
  end

  defp number({:ok, n}) when is_integer(n), do: {:ok, n}
  defp number({:ok, n, _}) when is_integer(n), do: {:ok, n}
  defp number({:ok, %{number: n}}), do: {:ok, n}
  defp number(other), do: other
end
