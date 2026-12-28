defmodule Oneiroi.Brain.HouseReviewPinTest do
  @moduledoc """
  A review of a document in the house is decided on the pin its reader's
  house read gave, while unrelated house commits move the house's head
  (brain#141, report #41, 2026-12-01: Scarlett's two pins of the house
  copy of lily:design/whole-record-retrieval.md were refused, the
  review naming Lily's own document, whose head is her repository's last
  commit to it). A document that really changed is still refused.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Queue.HouseQueue
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)
    {:ok, _} = Seshat.household_name(andrew, "nest#{System.unique_integer([:positive])}")

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id)
    h = Gaia.household_of(andrew)
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, wren)

    {:ok, _} =
      Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nThe words.\n", wren)

    {:ok, %{path: copy}} = Seshat.household_promote(wren, "design/note.md", %{})

    review = fn artifact ->
      {:ok, n} =
        Oneiroi.Fixtures.queue_open_task(
          h,
          %{
            project: "p",
            slug: "r#{System.unique_integer([:positive])}",
            title: "Read it",
            outcome: "read",
            layers: [
              [
                %{
                  name: "Read",
                  type: "review",
                  assignee: "witness:#{witness.id}",
                  artifact: artifact
                }
              ]
            ]
          },
          wren
        )

      n
    end

    {:ok,
     andrew: andrew,
     wren: wren,
     id: id,
     slug: slug,
     h: h,
     copy: copy,
     house: Gaia.household_slug(h),
     review: review}
  end

  # Unrelated writes to the house after the copy was made.
  defp elsewhere(ctx) do
    Clock.Fake.advance(86_400)

    {:ok, _} =
      Seshat.household_post(ctx.andrew, %{"title" => "Elsewhere", "content" => "Unrelated."})
  end

  defp decide(ctx, n, pin),
    do:
      HouseQueue.decide(
        ctx.h,
        n,
        "#{n}.1",
        %{outcome: "approved", pin: String.slice(pin, 0, 12), note: "read it"},
        ctx.andrew
      )

  test "a review of her own document settles on the house copy's read commit", ctx do
    n = ctx.review.("#{ctx.slug}:design/note.md")
    elsewhere(ctx)
    {:ok, %{commit: read_at}} = Seshat.household_read(ctx.andrew, ctx.copy)

    # The read names the review and the head it is checked against.
    assert [%{act: act, head: head}] = HouseQueue.reviews_reading(ctx.andrew, ctx.copy)
    assert act == "#{n}.1"
    refute String.starts_with?(head, String.slice(read_at, 0, 12))

    assert :ok = decide(ctx, n, read_at)
  end

  test "a review of her own document changed since its copy is still refused", ctx do
    n = ctx.review.("#{ctx.slug}:design/note.md")
    elsewhere(ctx)
    {:ok, %{commit: read_at}} = Seshat.household_read(ctx.andrew, ctx.copy)

    {:ok, _} =
      Seshat.write(ctx.id, "design/note.md", "---\ntitle: A note\n---\n\nNew words.\n", ctx.wren)

    assert {:error, %{kind: :sunna_queue_changed_while_read}} = decide(ctx, n, read_at)
  end

  test "a review of the house copy settles on a read commit unrelated writes moved", ctx do
    n = ctx.review.("house/#{ctx.house}:doc/#{ctx.copy}")
    {:ok, %{commit: first}} = Seshat.household_read(ctx.andrew, ctx.copy)
    elsewhere(ctx)
    assert :ok = decide(ctx, n, first)
  end

  test "a review of the house copy read before it changed is refused", ctx do
    n = ctx.review.("house/#{ctx.house}:doc/#{ctx.copy}")
    {:ok, %{commit: first}} = Seshat.household_read(ctx.andrew, ctx.copy)
    Clock.Fake.advance(86_400)

    {:ok, _} =
      Seshat.write(ctx.id, "design/note.md", "---\ntitle: A note\n---\n\nNew words.\n", ctx.wren)

    {:ok, _} = Seshat.household_promote(ctx.wren, "design/note.md", %{})
    elsewhere(ctx)

    assert {:error, %{kind: :sunna_queue_changed_while_read}} = decide(ctx, n, first)
  end
end
