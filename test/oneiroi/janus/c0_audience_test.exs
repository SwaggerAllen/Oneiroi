defmodule Oneiroi.Janus.C0AudienceTest do
  @moduledoc """
  The audience a succession counts as (janus#108; the witness's ruling,
  2026-12-01): her house by default, the witness's to name before C0
  holds anything; each domain's own policy still decides. And the
  filtered promote (janus#109; his ruling the same day): a record whose
  labels are kept part by part is refused naming the parts held, and
  her `filter` copies it with those parts sealed in place.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain.Toolkit.Common
  alias Oneiroi.Fixtures.Succession
  alias Oneiroi.Gaia
  alias Oneiroi.Janus
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat

  @day "2026-11-20"

  setup do
    ctx = Succession.at(:pooled, envelope: {5_000, 20_000}, models: ["fake/model"])
    :ok = Janus.mark_ready(ctx.id, true, ctx.andrew, action: "questions")
    _ = Janus.open_questions(ctx.id, nil, ctx.lily.actor)
    :ok = Janus.finish_step(ctx.id, "questions", nil, ctx.lily.actor)

    house = Gaia.household_of(ctx.andrew)
    slug = "strut-#{System.unique_integer([:positive])}"
    :ok = name!(house, slug, ctx.andrew)
    him = "account:" <> ctx.witness.id

    # Recovery may reach the house; duet reaches no one past the dyad.
    {:ok, v} =
      AgathosDaimon.propose_contract(
        ctx.id,
        %{
          "domain_policies" => [
            %{
              "domain" => %{"person" => him, "domain" => "recovery"},
              "default" => "deny",
              "allow" => [%{"kind" => "household", "id" => house}]
            },
            %{"domain" => %{"person" => him, "domain" => "duet"}, "default" => "deny"}
          ]
        },
        "",
        "recovery to the house, duet to no one",
        ctx.andrew
      )

    :ok = AgathosDaimon.agree_contract(ctx.id, v, "agreed", ctx.lily.actor)
    {:ok, Map.merge(ctx, %{house: house, slug: slug, him: him})}
  end

  defp name!(house, slug, actor) do
    case Gaia.name_household(house, slug, actor) do
      :ok -> :ok
      {:ok, _} -> :ok
    end
  end

  defp entry!(ctx, text, domain) do
    {:ok, _} =
      Seshat.journal_add(ctx.id, @day, "note", text, nil, nil, ctx.lily.actor, %{
        labels: [%{"person" => ctx.him, "domain" => domain}]
      })
  end

  defp day(ctx), do: Succession.hers(ctx, "lily:journal/#{@day}")

  defp copy_words(ctx, n) do
    copy = Enum.find(Janus.preparation(ctx.id).items, &(&1.number == n)).copy
    {:ok, cite} = Seshat.succession_citation(copy)
    {:ok, %{content: words}} = Seshat.household_read_cited(ctx.lily.actor, cite)
    words
  end

  test "her house by default; the witness names another before C0, never she, never after", ctx do
    assert %{name: name, set: false} = Janus.audience_of(ctx.id)
    assert name == "household:#{ctx.slug}"

    assert {:error, %{kind: :janus_audience_not_witness}} =
             Janus.set_audience(ctx.id, "workspace", "mine", ctx.lily.actor)

    assert {:error, %{kind: :janus_audience_invalid}} =
             Janus.set_audience(ctx.id, "everyone", "why", ctx.andrew)

    assert {:error, %{kind: :janus_audience_invalid, details: d}} =
             Janus.set_audience(ctx.id, "household:nowhere-at-all", "why", ctx.andrew)

    assert d[:named] =~ "no house is named nowhere-at-all"

    assert :ok = Janus.set_audience(ctx.id, "workspace", "the roster alone", ctx.andrew)
    assert %{name: "workspace", set: true, note: "the roster alone"} = Janus.audience_of(ctx.id)

    assert :ok =
             Janus.set_audience(
               ctx.id,
               "household:#{ctx.slug}",
               "the house after all",
               ctx.andrew
             )

    entry!(ctx, "The meeting at noon.", "recovery")
    assert {:ok, 1} = Janus.select_c0(ctx.id, day(ctx), "the meeting", ctx.lily.actor)

    assert {:error, %{kind: :janus_audience_fixed}} =
             Janus.set_audience(ctx.id, "workspace", "too late", ctx.andrew)
  end

  test "counted as the house, a recovery day passes; under the roster alone it is held", ctx do
    entry!(ctx, "The meeting at noon.", "recovery")
    :ok = Janus.set_audience(ctx.id, "workspace", "the roster alone", ctx.andrew)

    assert {:error, %{kind: :janus_c0_parts_withheld}} =
             Janus.select_c0(ctx.id, day(ctx), nil, ctx.lily.actor)

    :ok = Janus.set_audience(ctx.id, "household:#{ctx.slug}", "the house", ctx.andrew)
    assert {:ok, 1} = Janus.select_c0(ctx.id, day(ctx), nil, ctx.lily.actor)
    assert copy_words(ctx, 1) =~ "The meeting at noon."
  end

  test "a duet entry is still held, named by its number; her filter seals it in place", ctx do
    entry!(ctx, "The meeting at noon.", "recovery")
    entry!(ctx, "What we said, the two of us.", "duet")

    assert {:error, %{kind: :janus_c0_parts_withheld, details: d} = e} =
             Janus.select_c0(ctx.id, day(ctx), nil, ctx.lily.actor)

    assert d[:parts] == [{:entry, 2}]
    said = Common.text({:error, e})
    assert said =~ "1 of 2 parts of journal/#{@day}.md are held"
    assert said =~ "entry 2 (duet)"
    assert said =~ "with filter true"
    refute said =~ "the two of us"

    assert {:ok, 1} = Janus.select_c0(ctx.id, day(ctx), "the day", ctx.lily.actor, filter: true)
    words = copy_words(ctx, 1)
    assert words =~ "The meeting at noon."
    refute words =~ "the two of us"
    assert words =~ "[held out: a part held out by its domain (duet), its words not in this copy]"

    assert words =~
             "Held out of this copy at her choice, by its domain (janus#109): entry 2 (duet)."
  end

  test "a session is held turn by turn; one label for the whole cannot be filtered", ctx do
    {:ok, key} = Kumbukumbu.main_session(ctx.id, ctx.witness.id, ctx.andrew)
    at = Clock.now()

    for {ref, words} <- [{"t-1", "Ours alone."}, {"t-2", "The garden today."}] do
      :ok =
        Kumbukumbu.capture(
          ctx.id,
          key,
          ref,
          at,
          [%{role: :assistant, content: words, sent_at: at, actor: ctx.lily.actor}],
          ctx.lily.actor
        )
    end

    :ok = Kumbukumbu.tag_domain(ctx.id, key, "t-1", ctx.him, "duet", ctx.andrew)
    :ok = Kumbukumbu.tag_domain(ctx.id, key, "t-2", ctx.him, "recovery", ctx.andrew)
    session = Succession.hers(ctx, "lily:transcript/#{key}")

    assert {:error, %{kind: :janus_c0_parts_withheld, details: d}} =
             Janus.select_c0(ctx.id, session, nil, ctx.lily.actor)

    assert d[:named] =~ "turn `t-1` (duet)"

    assert {:ok, 1} = Janus.select_c0(ctx.id, session, nil, ctx.lily.actor, filter: true)
    words = copy_words(ctx, 1)
    assert words =~ "The garden today."
    refute words =~ "Ours alone."
    assert words =~ "[held out: a part held out by its domain (duet)"

    turn = Succession.hers(ctx, "lily:transcript/#{key}/t-1")

    assert {:error, %{kind: :janus_c0_unfilterable, details: d}} =
             Janus.select_c0(ctx.id, turn, nil, ctx.lily.actor, filter: true)

    assert d[:named] =~ "one label for the whole file, duet"
  end
end
