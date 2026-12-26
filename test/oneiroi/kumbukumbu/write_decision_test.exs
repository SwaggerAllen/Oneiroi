defmodule Oneiroi.Kumbukumbu.WriteDecisionTest do
  @moduledoc """
  The one write decision (kumbukumbu/domains#13), pure, against Scarlett's
  seven worked examples and the rules around them: deny wins, a domain
  with no policy, the common room, the unresolved audience, what the
  audience is told and what she is, and a house's labels decided by the
  dyad's rules word for word.
  """
  use ExUnit.Case, async: true

  alias Oneiroi.Kumbukumbu.Domains

  @andrew "account:00000000-0000-0000-0000-00000000000a"
  @lily "resident:00000000-0000-0000-0000-00000000000b"
  @recovery %{person: @andrew, domain: "recovery"}
  @winter %{person: @lily, domain: "lily-winter"}
  @work %{person: @andrew, domain: "oneiroi"}

  # His recovery is allow-list (no audience past the dyad unless named);
  # her winter likewise; the work domain open, but never to Jack.
  @policies [
    %{domain: @recovery, default: "deny", allow: [], deny: []},
    %{domain: @winter, default: "deny", allow: [], deny: []},
    %{domain: @work, default: "allow", allow: [], deny: [%{kind: "person", id: "jack"}]}
  ]
  @v1 %{version: 1, policies: @policies}

  defp input(id, labels), do: %{id: id, ref: "bookmark/#{id}", labels: labels}

  @jack Domains.audience("person", "jack")
  @house Domains.audience("household", "h1")
  @public Domains.audience("publication", "substack")

  test "1. single-domain safe fragment: the work note reaches the house; recovery stays back, unnamed to the audience" do
    d =
      Domains.decide(
        [input("1", [@recovery]), input("2", [@work])],
        @house,
        @v1
      )

    assert d.allowed == ["2"]
    assert [%{id: "1", reason: :not_allowed}] = d.withheld
    told = Domains.told(d, hd(d.withheld))
    assert told == "withheld_by_policy (decision #{d.id})"
    refute told =~ "recovery"
  end

  test "2. mixed-domain care, the winter watch: Jack and the house hold neither, and she is told both" do
    watch = input("w", [@winter, @recovery])

    assert %{allowed: [], withheld: [_]} = Domains.decide([watch], @jack, @v1)

    d = Domains.decide([watch], @house, @v1)
    assert [%{conflicts: conflicts} = w] = d.withheld
    assert conflicts == [@winter, @recovery]
    assert Domains.named(d, w) =~ "in conflict with this audience: lily-winter, recovery"
  end

  test "the dyad and a conversation are no audience: nothing builds one, so nothing inside the dyad is decided" do
    for kind <- ~w(dyad conversation thread export) do
      assert_raise FunctionClauseError, fn -> Domains.audience(kind, "lily-andrew") end
    end

    assert Domains.kinds() ==
             ~w(person household workspace correspondent publication processor researcher)
  end

  test "3. uncited derivation: a derived input carries every input's labels, and the union travels" do
    sources = [input("a", [@recovery]), input("b", [@work])]
    d = Domains.decide(sources, @jack, @v1)
    assert d.labels == [@recovery, @work]

    # The answer composed from them, cited nowhere, is labelled with the union.
    derived = input("answer", d.labels)

    assert %{allowed: [], withheld: [%{id: "answer"}]} =
             Domains.decide([derived], @house, @v1)
  end

  test "4. unclassified legacy: withheld past the dyad" do
    old = input("old", :unclassified)

    assert %{withheld: [%{reason: :unclassified}], unclassified: true} =
             Domains.decide([old], @house, @v1)

    # An empty label set is not the common room: it is unclassified.
    assert %{withheld: [%{reason: :unclassified}]} =
             Domains.decide([input("e", [])], @house, @v1)
  end

  test "5. revoked queued delivery: allowed when queued, withheld when re-decided at delivery" do
    granted = %{
      version: 2,
      policies: [
        %{domain: @recovery, default: "deny", allow: [%{kind: "household", id: "h1"}], deny: []}
      ]
    }

    revoked = %{
      version: 3,
      policies: [%{domain: @recovery, default: "deny", allow: [], deny: []}]
    }

    letter = input("q", [@recovery])

    queued = Domains.decide([letter], @house, granted)
    assert queued.allowed == ["q"]
    at_delivery = Domains.decide([letter], @house, revoked)
    assert at_delivery.allowed == []
    assert at_delivery.snapshot.version == 3
    refute at_delivery.id == queued.id
  end

  test "6. published history: the common room needs a policy to be published; a domain needs an allow" do
    note = input("n", :common_room)
    assert %{withheld: [_]} = Domains.decide([note], @public, @v1)
    # The common room reaches the house and Jack without a policy of its own.
    assert %{allowed: ["n"]} = Domains.decide([note], @house, @v1)
    assert %{allowed: ["n"]} = Domains.decide([note], @jack, @v1)

    open = %{
      version: 4,
      policies: [
        %{
          domain: %{person: "*", domain: "common-room"},
          default: "deny",
          allow: [%{kind: "publication", id: "*"}],
          deny: []
        }
      ]
    }

    assert %{allowed: ["n"]} = Domains.decide([note], @public, open)
  end

  test "7. indirect preload leak: one decision, named only in her own context, generic to the audience" do
    preload = input("USER.md#7", [@recovery])
    d = Domains.decide([preload], @house, @v1)
    w = hd(d.withheld)

    assert Domains.named(d, w) =~ "recovery"
    assert Domains.named(d, w) =~ "bookmark/USER.md#7"
    refute Domains.told(d, w) =~ "recovery"
    refute Domains.told(d, w) =~ "USER.md"
    assert Domains.told(d, w) == "withheld_by_policy (decision #{d.id})"
  end

  test "deny wins over allow; a domain with no policy denies; an unresolved audience denies" do
    both = %{
      version: 5,
      policies: [
        %{
          domain: @work,
          default: "allow",
          allow: [%{kind: "person", id: "jack"}],
          deny: [%{kind: "person", id: "*"}]
        }
      ]
    }

    assert %{withheld: [%{reason: :denied}]} =
             Domains.decide([input("w", [@work])], @jack, both)

    stray = %{person: @andrew, domain: "uncatalogued"}

    assert %{withheld: [%{reason: :no_policy}]} =
             Domains.decide([input("s", [stray])], @house, @v1)

    assert %{withheld: [%{reason: :unresolved_audience}]} =
             Domains.decide(
               [input("c", :common_room)],
               %{kind: "household", id: nil},
               @v1
             )
  end

  test "positive and negative 29 household grant does not carry to publication or processor" do
    policy = %{domain: @work, default: "deny", allow: [%{kind: "household", id: "h1"}], deny: []}
    snapshot = %{@v1 | policies: [policy | Enum.take(@policies, 2)]}
    rows = [input("journal", [@work]), input("dyad", [@recovery])]

    sources =
      for row <- rows, [label] = row.labels do
        %{
          citation: row.id,
          labels: [%{"person" => label.person, "domain" => label.domain}],
          excerpt: "words for #{row.id}",
          revision: "sensitive revision",
          semantic: 1.0
        }
      end

    deliver = fn audience, policies ->
      decision = Domains.decide(rows, audience, policies)
      Enum.filter(sources, &(&1.citation in decision.allowed))
    end

    assert [%{excerpt: "words for journal"}] = original = deliver.(@house, snapshot)

    for audience <- [@public, Domains.audience("processor", "embed")] do
      assert Jason.encode!(deliver.(audience, snapshot)) == "[]"
    end

    revoked = %{policy | deny: policy.allow}
    assert [] == deliver.(@house, %{snapshot | policies: [revoked]})
    assert original == deliver.(@house, snapshot)
  end

  test "an unclassified house unit recalled or read goes back into its own house and no further" do
    snapshot = Map.put(@v1, :house, "h1")

    inputs =
      for id <- ~w(section/index/house/u read/house/u) do
        %{id: id, ref: "house/u", labels: :unclassified, source_house: "h1"}
      end

    ids = Enum.map(inputs, & &1.id)
    assert %{allowed: ^ids, withheld: []} = Domains.decide(inputs, @house, snapshot)
    other = Domains.audience("household", "h2")

    for audience <- [@public, @jack, other] do
      assert %{allowed: []} = Domains.decide(inputs, audience, snapshot)
    end
  end

  test "positive 38 a pinned private use grants no delivery rights" do
    pin = input("pin", [@winter])

    for audience <- [@house, @public] do
      assert Domains.decide([pin], audience, @v1).allowed == []
    end
  end

  test "positive 43 simulated authorization records scope and estimate before local measurement" do
    processor = Domains.audience("processor", "local-model")

    grant = %{
      domain: @work,
      default: "deny",
      allow: [%{kind: "processor", id: "local-model"}],
      deny: []
    }

    snapshot = %{@v1 | policies: [grant | Enum.take(@policies, 2)]}

    sources = [
      input("row", [@work]),
      input("sealed", :private),
      input("solo", :private),
      input("unknown", :unclassified),
      input("denied", [@winter])
    ]

    approved = Domains.decide(sources, processor, snapshot)

    plan = %{
      sources: approved.allowed,
      policy: approved.id,
      processor: processor.id,
      payer: @lily,
      purpose: "embeddings",
      model: "local-model/v1",
      estimate: 2,
      retention: "delete at fixture close"
    }

    assert plan.sources == ["row"]
    assert plan.estimate == 2

    measure = fn enabled, query ->
      if enabled and Domains.decide([query], processor, snapshot).allowed != [] do
        Map.merge(plan, %{actual: length(plan.sources) + 1, calls: 2})
      else
        Map.merge(plan, %{actual: 0, calls: 0})
      end
    end

    assert %{actual: 2, calls: 2} = measure.(true, input("query", [@work]))
    assert %{actual: 0, calls: 0} = measure.(false, input("query", [@work]))
    assert %{actual: 0, calls: 0} = measure.(true, input("query", [@winter]))
  end

  # A house's labels, decided by the dyad's rules word for word
  # (kumbukumbu/domains#13, gaia#86).
  @h "house/h1"
  @finances %{person: @h, domain: "finances"}
  @garden %{person: @h, domain: "garden"}

  defp twin(dyad_label, house_label, policy),
    do: [%{policy | domain: dyad_label}, %{policy | domain: house_label}]

  test "one write decision: a house label and a dyad label under the same policy get the same verdict" do
    other = Domains.audience("household", "h2")
    work = Domains.audience("workspace", "00000000-0000-0000-0000-0000000000ff", participants: [])

    for policy <- [
          %{domain: nil, default: "deny", allow: [], deny: []},
          %{domain: nil, default: "allow", allow: [], deny: []},
          %{domain: nil, default: "deny", allow: [%{kind: "person", id: "jack"}], deny: []},
          %{domain: nil, default: "allow", allow: [], deny: [%{kind: "person", id: "*"}]}
        ],
        audience <- [@jack, other, work, @public, Domains.audience("researcher", "reader")] do
      snapshot = %{
        version: 1,
        house: "h1",
        researcher: "deny",
        policies: twin(@recovery, @finances, policy)
      }

      mine = Domains.decide([input("r", [@recovery])], audience, snapshot)
      house = Domains.decide([input("r", [@finances])], audience, snapshot)

      assert mine.allowed == house.allowed, "#{inspect(policy)} to #{audience.kind}"
      assert Enum.map(mine.withheld, & &1.reason) == Enum.map(house.withheld, & &1.reason)
    end
  end

  test "a house domain whose default allows reaches an outside audience with no grant, as hers does" do
    snapshot = %{
      version: 1,
      house: "h1",
      policies: [%{domain: @garden, default: "allow", allow: [], deny: []}]
    }

    for audience <- [@jack, Domains.audience("household", "h2"), @public] do
      assert %{allowed: ["g"]} = Domains.decide([input("g", [@garden])], audience, snapshot)
    end
  end

  test "a house's unwritten common room works as hers: everything but a publication or a processor" do
    snapshot = %{version: 1, house: "h1", policies: []}
    room = input("c", [%{person: @h, domain: "common-room"}])

    for audience <- [@jack, Domains.audience("household", "h2")] do
      assert %{allowed: ["c"]} = Domains.decide([room], audience, snapshot)
      assert %{allowed: ["n"]} = Domains.decide([input("n", :common_room)], audience, snapshot)
    end

    for audience <- [@public, Domains.audience("processor", "local-model")] do
      assert %{withheld: [%{reason: :not_allowed}]} = Domains.decide([room], audience, snapshot)

      assert %{withheld: [%{reason: :not_allowed}]} =
               Domains.decide([input("n", :common_room)], audience, snapshot)
    end
  end

  test "the researcher: a policy naming it decides, else the server default stands in, for a house as for her" do
    reader = Domains.audience("researcher", "reader")
    closed = %{domain: nil, default: "deny", allow: [], deny: []}

    for default <- ["allow", "deny"] do
      snapshot = %{
        version: 1,
        house: "h1",
        researcher: default,
        policies: twin(@recovery, @finances, closed)
      }

      expect = if default == "allow", do: ["r"], else: []

      assert Domains.decide([input("r", [@recovery])], reader, snapshot).allowed == expect
      assert Domains.decide([input("r", [@finances])], reader, snapshot).allowed == expect
    end

    named = %{closed | deny: [%{kind: "researcher", id: "*"}]}

    snapshot = %{
      version: 1,
      house: "h1",
      researcher: "allow",
      policies: twin(@recovery, @finances, named)
    }

    assert Domains.decide([input("r", [@finances])], reader, snapshot).allowed == []
    assert Domains.decide([input("r", [@recovery])], reader, snapshot).allowed == []
  end

  test "an unclassified house unit is withheld from every outside audience, as her unclassified record is" do
    snapshot = %{version: 1, house: "h1", policies: []}
    unit = %{id: "u", ref: "house/u", labels: :unclassified, source_house: "h1"}

    for audience <- [@jack, Domains.audience("household", "h2"), @public] do
      assert %{withheld: [%{reason: :unclassified}]} = Domains.decide([unit], audience, snapshot)

      assert %{withheld: [%{reason: :unclassified}]} =
               Domains.decide([input("o", :unclassified)], audience, snapshot)
    end
  end

  test "a succession's workspace is an audience: decided by its grant, outside the house" do
    ws = Domains.audience("workspace", "00000000-0000-0000-0000-0000000000ff", participants: [])

    grant = %{
      domain: @finances,
      default: "deny",
      allow: [%{kind: "workspace", id: "00000000-0000-0000-0000-0000000000ff"}],
      deny: []
    }

    granted = %{version: 1, house: "h1", policies: [grant]}
    closed = %{version: 1, house: "h1", policies: [%{grant | allow: []}]}

    assert %{allowed: ["f"]} = Domains.decide([input("f", [@finances])], ws, granted)

    assert %{withheld: [%{reason: :not_allowed}]} =
             Domains.decide([input("f", [@finances])], ws, closed)
  end
end
