defmodule Oneiroi.Seshat.SuccessionDraftLinesTest do
  @moduledoc """
  A succession workspace's draft-changed lines (seshat#83) once its space
  is imported (seshat#162): the threads on the changed document are found
  from the read model's rows, one query, never by reading every thread,
  and each gets its line as before.
  """
  # Sync: the import's events are folded by the projection's own
  # process, as in production.
  use Oneiroi.DataCase, async: false

  import Oneiroi.StatementBudget

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Seshat
  alias Oneiroi.Seshat.Household.Core
  alias Oneiroi.Seshat.Household.Model
  alias Oneiroi.Seshat.Household.ModelImport
  alias Oneiroi.SimaQian
  alias Oneiroi.SimaQian.Repos

  setup do
    account = Fixtures.account!()
    andrew = Actor.new(:witness, account.id)
    {:ok, _} = Seshat.household_propose_contract(andrew, "We share this house.", "founding")
    slug = "wren-#{System.unique_integer([:positive])}"
    {:ok, wren_id} = AgathosDaimon.create("Wren", slug, account.id, andrew)
    household = Gaia.household_id(account.id)

    {:ok, id} =
      Gaia.open_workspace(
        %{kind: "succession", household_id: household, resident_id: wren_id, episode: 1},
        "the succession opened",
        Actor.platform()
      )

    :ok = Gaia.admit(id, {:resident, wren_id}, "her own", Actor.platform())

    on_exit(fn ->
      File.rm_rf!(SimaQian.Household.dir(household))
      File.rm_rf!(Repos.Local.dir({:workspace, id}))
      {:ok, dir} = SimaQian.repository_dir(wren_id)
      File.rm_rf!(dir)
    end)

    {:ok, space: {:succession, id}, wren: Actor.new(:resident, wren_id)}
  end

  defp write(ctx, words),
    do:
      Seshat.write(
        ctx.wren.id,
        "design/note.md",
        "---\ntitle: A note\n---\n\n#{words}\n",
        ctx.wren
      )

  test "a promotion's draft line reaches the copy's threads, found from the rows", ctx do
    opts = [space: ctx.space]
    {:ok, _} = write(ctx, "First words.")

    assert {:ok, %{new: true, thread: on_copy}} =
             Seshat.household_promote(ctx.wren, "design/note.md", %{}, opts)

    # Other threads, none on the copy.
    for n <- 1..4,
        do:
          {:ok, _} =
            Seshat.household_post(ctx.wren, %{"title" => "Other #{n}", "content" => "Hi."}, opts)

    {:ok, w} = Core.workspace(ctx.wren, ctx.space)
    assert :ok = ModelImport.import_space(w)
    assert eventually(fn -> Model.imported?(w) end)

    {:ok, _} = write(ctx, "Second words.")

    {{:ok, %{new: false}}, statements} =
      statements(fn -> Seshat.household_promote(ctx.wren, "design/note.md", %{}, opts) end)

    # The threads on the copy from the rows, no thread's posts read to
    # find them: the copy's own reads alone by blob.
    assert Enum.any?(statements, &(&1 =~ ~s(FROM "seshat_house_thread")))
    blob_reads = Enum.count(statements, &(&1 =~ ~s("blob_sha" = ANY)))
    assert blob_reads <= 2, "#{blob_reads} reads by blob"

    {:ok, read} = Seshat.household_read(ctx.wren, on_copy, opts)
    assert [%{meta: %{"draft" => "changed"}, body: "Draft changed: " <> _}] = read.replies
  end
end
