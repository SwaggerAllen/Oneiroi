defmodule Oneiroi.Seshat.RenderedGoldenTest do
  @moduledoc """
  The files rendered from rows, byte for byte (the no-impact brief's E4
  proof): one synthetic resident's journal day, its split day, a scenes
  day, a digest and a book's history, each read back from her
  repository after the write that renders it, held to the file they
  were recorded in. The renderer refactor that gives the four one
  shared write shows here that no rendered file changed. Ids are
  normalised; nothing else is. A change meant to change a rendered file
  records it again, on purpose, in its own commit:

      GOLDEN_RENDERED=record mix test test/oneiroi/seshat/rendered_golden_test.exs
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.Brain.Tools
  alias Oneiroi.EpubFixture
  alias Oneiroi.Fixtures
  alias Oneiroi.Nisaba.Provider.Fake
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @path Path.expand("../../fixtures/seshat/rendered.json", __DIR__)
  @store {Oneiroi.Config, :values}

  setup do
    witness = Fixtures.account!()
    resident = Fixtures.resident!(witness, "golden-render")
    him = Actor.new(:witness, witness.id)
    her = Actor.new(:resident, resident.id, "fake/model")
    :ok = Oneiroi.Gaia.store_key(witness.id, "sk-or-test", him)
    {:ok, dir} = SimaQian.repository_dir(resident.id)
    Fake.clear()

    on_exit(fn ->
      Fake.clear(for: resident.id)
      File.rm_rf!(dir)
    end)

    {:ok, id: resident.id, him: him, her: her}
  end

  defp text(id, path), do: SimaQian.repo_text({:resident, id}, path)

  test "the journal, scenes, digest and book history files are the recorded ones", ctx do
    id = ctx.id

    {:ok, _} = Seshat.journal_add(id, "2026-10-26", "plan", "Bake for the fair.", ctx.her)
    {:ok, _} = Seshat.journal_add(id, "2026-10-26", "todo", "Buy flour", ctx.her)
    {:ok, _} = Seshat.journal_add(id, "2026-10-26", "note", "The oven\nruns hot.", ctx.him)
    {:ok, _} = Seshat.journal_add(id, "2026-10-26", "wrap", "A good day.", ctx.her)

    # A day past the library's bound is split into parts (seshat#26).
    values = :persistent_term.get(@store)
    configure_values(Map.put(values, {:seshat, :document_bytes}, 1_400))

    try do
      for n <- 1..6,
          do:
            {:ok, _} =
              Seshat.journal_add(
                id,
                "2026-10-27",
                "note",
                "Note #{n}: " <> String.duplicate("the long field, ", 20),
                ctx.her
              )
    after
      configure(%{{:seshat, :document_bytes} => values[{:seshat, :document_bytes}]})
    end

    for {title, mood} <- [{"The bake-off", "proud"}, {"The walk home", "tired"}] do
      {:ok, _} =
        Seshat.scene_write(
          id,
          %{
            "day" => "2026-10-26",
            "title" => title,
            "from_turn" => "t1",
            "to_turn" => "t2",
            "summary" => "#{title}, as it went.",
            "register" => "his",
            "mood" => mood,
            "people" => ["Andrew"]
          },
          ctx.her
        )
    end

    {:ok, 1, :asked} = Seshat.ask_digest(id, nil, ctx.her)

    {:ok, digest} =
      Seshat.answer_digest(
        id,
        1,
        %{
          summary: "A quiet morning.",
          items: [
            %{source: "a", title: "One", link: "https://example.org/one", notes: "n"},
            %{source: "b", title: "Two", notes: "m"}
          ]
        },
        ctx.him
      )

    {:ok, book} =
      Seshat.book_import(
        id,
        EpubFixture.build([
          {"I. The Gate", ["The heron stood at the weir."]},
          {"II. The Field", ["Marrowfield lay under frost."]}
        ]),
        %{"rights" => "public-domain", "source" => "field.epub"},
        ctx.him
      )

    turn = %{resident_id: id, session_key: "s", turn_ref: "t", resident: ctx.her}
    _ = Tools.run("book_read", Jason.encode!(%{slug: book.slug}), turn)
    # The history file is written by its job, after the reading (seshat#142).
    drain(:seshat_books, with_scheduled: true)

    files =
      [
        "journal/2026-10-26.md",
        "journal/2026-10-27.md",
        "journal/2026-10-27-2.md",
        "scenes/2026-10-26.md",
        digest,
        "books/#{book.slug}/history.md"
      ]
      |> Map.new(&{&1, text(id, &1)})

    assert Enum.all?(files, fn {_path, words} -> is_binary(words) end), inspect(files)

    case System.get_env("GOLDEN_RENDERED") do
      "record" ->
        File.mkdir_p!(Path.dirname(@path))
        File.write!(@path, Jason.encode!(files, pretty: true) <> "\n")

      _hold ->
        assert files == @path |> File.read!() |> Jason.decode!()
    end
  end
end
