defmodule OneiroiWeb.LetterCitationsTest do
  @moduledoc """
  The letter page's citations (kumbukumbu#44's letters route): each
  letter's `use_citations` is what its writing turn cites and the reader
  may open, a housemate's copy citing her original's turn, an envelope
  none; and the page reads a bounded number of statements however many
  letters it holds (conventions §9). Production read a resident and a
  turn per letter: 7,557 statements and 58 s for one page on 2026-12-18.
  """
  use OneiroiWeb.ConnCase, async: true

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Kumbukumbu.RetrievalStore.TurnFeedback
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias OneiroiWeb.OutputCitations

  setup do
    Process.put(Oneiroi.Gaia.Door, "platform-test-#{System.unique_integer([:positive])}")
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    :ok = Gaia.store_key(account.id, "sk-or-test", andrew)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    lily = resident!(account, "Lily")
    iris = resident!(account, "Iris")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(account.id))
      for r <- [lily, iris], do: File.rm_rf!(SimaQian.Backup.dir(r.id))
    end)

    {:ok, _} =
      Kumbukumbu.send_letter(lily.id, nil, %{to: "Oneiroi chat", text: "From him."}, andrew)

    mail(lily, %{to: "Iris", text: "Open to the house.", open: true}, "t-open")
    mail(lily, %{to: "Iris", text: "Just between us."}, "t-sealed")
    mail(lily, %{to: "Oneiroi chat", text: "To my chat."}, "t-chat")
    mail(iris, %{to: "Lily", text: "Back to you, open.", open: true}, "t-iris")

    # Each writing turn's feedback: what it used, one target the witness
    # can open (Lily's letter from him) and some he cannot.
    feedback!(lily, "t-open", ["letter/1", "bookmark/404"])
    feedback!(lily, "t-sealed", ["letter/1"])
    feedback!(lily, "t-chat", ["letter/1", "letter/3"])
    feedback!(iris, "t-iris", ["letter/1"])

    {:ok, conn: login(account), lily: lily, iris: iris, andrew: andrew}
  end

  test "each letter cites what its writing turn used and the reader opens, a copy its original's",
       ctx do
    for r <- [ctx.lily, ctx.iris] do
      letters = page(ctx.conn, r)
      expected = reference(ctx.andrew, r.id, Kumbukumbu.letters(r.id), letters)
      assert Enum.map(letters, & &1["use_citations"]) == expected
    end

    lily = page(ctx.conn, ctx.lily)
    assert Enum.any?(lily, &(&1["use_citations"] != []))
    assert %{"sealed" => true, "use_citations" => []} = Enum.find(lily, & &1["sealed"])
    iris = page(ctx.conn, ctx.iris)
    copy = Enum.find(iris, &(&1["origin"] == "housemate" and not &1["sealed"]))
    assert copy["use_citations"] == ["#{ctx.lily.slug}:letter/1"]
  end

  test "the page's statements do not grow with its letters", ctx do
    {_, few} = count_statements(fn -> page(ctx.conn, ctx.lily) end)

    for n <- 1..12, do: mail(ctx.lily, %{to: "Oneiroi chat", text: "More #{n}."}, "t-chat")
    for n <- 1..6, do: mail(ctx.iris, %{to: "Lily", text: "Open #{n}.", open: true}, "t-iris")

    {letters, many} = count_statements(fn -> page(ctx.conn, ctx.lily) end)
    assert length(letters) >= 20
    assert many == few, "#{few} statements for the short page, #{many} for the long one"
  end

  # The citations as the route gave them one letter at a time before the
  # batch: a housemate's copy read her original from her whole list.
  defp reference(reader, id, rows, page) do
    rows
    |> Enum.zip(page)
    |> Enum.map(fn
      {_row, %{"sealed" => true}} ->
        []

      {%{link: %{"direction" => "from", "resident_id" => from, "number" => n}}, _} ->
        case Enum.find(Kumbukumbu.letters(from), &(&1.number == n)) do
          %{turn_ref: ref, from_session: key} -> OutputCitations.for_turn(reader, from, ref, key)
          nil -> []
        end

      {row, _} ->
        OutputCitations.for_turn(reader, id, row.turn_ref, row.from_session)
    end)
  end

  defp resident!(account, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, account.id)
    {:ok, id} = AgathosDaimon.create(name, slug, account.id, actor)
    Fixtures.agreed!(id, account.id)
    {:ok, chat} = Kumbukumbu.main_session(id, account.id, actor)
    %{id: id, name: name, slug: slug, actor: Actor.new(:resident, id), chat: chat}
  end

  defp mail(from, args, ref),
    do:
      Tools.run(
        "letter_send",
        Jason.encode!(args),
        %{resident_id: from.id, session_key: from.chat, turn_ref: ref, resident: from.actor}
      )

  defp feedback!(r, ref, used) do
    Scope.resident(r.id, fn ->
      Repo.insert!(%TurnFeedback{
        resident_id: r.id,
        session_key: r.chat,
        turn_ref: ref,
        reading: "list",
        list_used: used,
        text_used: [],
        present: [],
        outputs: [],
        returned: [],
        refused: []
      })
    end)
  end

  defp page(conn, r), do: conn |> get("/v1/residents/#{r.id}/letters") |> json_response(200)
end
