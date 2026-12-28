defmodule Oneiroi.Sunna.WaiverNotesTest do
  @moduledoc """
  A waiver's note, and an unwaive's, may be left out (sunna#180, #184),
  through the whole path the screens take, command layer included: on
  2026-12-09 "Waive all my reviews" with no note was refused there as a
  decision without its note, and read as not recorded.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian
  alias Oneiroi.Sunna

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Wren", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, dir} = SimaQian.repository_dir(id)

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(witness.id))
      File.rm_rf!(SimaQian.Backup.dir(id))
      File.rm_rf!(dir)
    end)

    wren = Actor.new(:resident, id, "fake/model")
    h = Gaia.household_of(andrew)
    {:ok, _} = Seshat.household_name(andrew, "rook-#{System.unique_integer([:positive])}")
    :ok = Sunna.queue_open_project(h, %{slug: "p", name: "P"}, wren)
    {:ok, _} = Seshat.write(id, "design/note.md", "---\ntitle: A note\n---\n\nThe words.\n", wren)
    me = "witness:#{witness.id}"

    {:ok, n} =
      Oneiroi.Fixtures.queue_open_task(
        h,
        %{
          project: "p",
          slug: "t#{System.unique_integer([:positive])}",
          title: "Read it",
          outcome: "read",
          layers: [
            [%{type: "review", assignee: me, artifact: "#{slug}:design/note.md"}],
            [%{type: "notes", assignee: me}]
          ]
        },
        wren
      )

    %{andrew: andrew, h: h, n: n}
  end

  test "waive all, unwaive one and unwaive all, each with no note, are recorded with one said for her",
       %{andrew: andrew, h: h, n: n} do
    review = "#{n}.1"

    assert :ok = Sunna.queue_stand_waiver(h, n, nil, andrew)
    assert %{status: "done", waived_by: "witness:" <> _} = act(h, n, review)

    assert :ok = Sunna.queue_withdraw_waiver(h, n, review, nil, andrew)
    assert %{waived_by: nil} = act(h, n, review)

    assert :ok = Sunna.queue_stand_waiver(h, n, "  ", andrew)
    assert :ok = Sunna.queue_withdraw_waiver(h, n, nil, nil, andrew)
  end

  defp act(h, n, id),
    do: Enum.find(List.flatten(Sunna.queue_task(h, n).layers), &(&1.act_id == id))
end
