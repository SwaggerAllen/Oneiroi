defmodule Oneiroi.Brain.NoDyadAudienceTest do
  @moduledoc """
  The dyad and a conversation are no audience (kumbukumbu/domains#13):
  every tool that takes an audience keeps it, and refuses either by name,
  dispatching nothing (kumbukumbu/domains#16). A house catalogue's grant
  naming either is refused at proposal and read as no grant once in force
  (gaia#86).
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia.HouseDomains
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.SimaQian

  setup do
    witness = Fixtures.account!()
    andrew = Actor.new(:witness, witness.id)
    slug = "lily-#{System.unique_integer([:positive])}"
    {:ok, id} = AgathosDaimon.create("Lily", slug, witness.id, andrew)
    Fixtures.agreed!(id, witness.id)
    {:ok, key} = Kumbukumbu.main_session(id, witness.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, id: id, key: key, lily: Actor.new(:resident, id)}
  end

  defp run(ctx, name, args),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: ctx.key,
        turn_ref: "t-now",
        resident: ctx.lily
      })

  test "oracle_ask, delivery_redo and disclosure_review refuse the dyad and a conversation by name",
       ctx do
    for kind <- ~w(dyad conversation) do
      calls = [
        {"oracle_ask", %{questions: [%{question: "Q?"}], audience: kind, to: "x"}},
        {"delivery_redo", %{audience: kind, to: "x", ask: "Write it again."}},
        {"disclosure_review", %{text: "Some words.", audience: kind, to: "x"}}
      ]

      for {name, args} <- calls do
        said = run(ctx, name, args)
        assert said =~ kind, "#{name} with #{kind}: #{said}"
        refute said =~ "Queued"
        refute said =~ "Asked"
      end
    end

    assert run(ctx, "oracle_ask", %{questions: [%{question: "Q?"}], audience: "dyad"}) =~
             "Nothing was dispatched"
  end

  defp catalogue(grant),
    do:
      Jason.encode!(%{
        "domains" => [
          %{
            "slug" => "finances",
            "description" => "money",
            "default" => "deny",
            "allow" => [grant, %{"kind" => "household", "id" => "*"}],
            "deny" => []
          }
        ],
        "authority" => %{},
        "reason" => "the house's money"
      })

  test "a house catalogue naming the dyad or a conversation is refused; one in force reads it as no grant" do
    assert HouseDomains.proposable?(catalogue(%{"kind" => "workspace", "id" => "*"}))

    for kind <- ~w(dyad conversation) do
      text = catalogue(%{"kind" => kind, "id" => "*"})
      refute HouseDomains.proposable?(text)

      assert %{"domains" => [%{"allow" => [%{"kind" => "household"}]}]} =
               HouseDomains.catalogue(%{settings: %{"house_domains" => text}})
    end
  end
end
