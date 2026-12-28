defmodule Oneiroi.Seshat.GoalsControlsTest do
  @moduledoc """
  His controls on the goals and projects page (task #64, the 64.10
  review's D.10 to D.13, the offers list and E): each payload is the one
  client/src/next/records/Nouns.tsx builds, sent through the witness's
  route, against kumbukumbu/memory#7 and agathos-daimon#78.
  """
  use OneiroiWeb.ConnCase, async: true
  alias Oneiroi.{Actor, AgathosDaimon, Fixtures, Kumbukumbu, SimaQian}
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Seshat.Library.Goals
  alias Oneiroi.Seshat.Library.Nouns

  @sam """
  Sam's goals, as he keeps them.

  # Projects

  ## Lantern

  A lamp for the night market.
  Done looks like: twenty lamps sold by spring.

  # Life outside the projects

  Family first, then the sea.
  """

  @said "Lantern needs funding before the fair."

  setup do
    a = Fixtures.account!()
    w = Actor.new(:witness, a.id)
    r = Fixtures.resident!(a)
    Fixtures.declare_domains!(r.id, a.id, ~w(recovery))
    her = Actor.new(:resident, r.id, "fake/model")
    {:ok, key} = Kumbukumbu.main_session(r.id, a.id, w)
    {:ok, dir} = SimaQian.repository_dir(r.id)
    on_exit(fn -> File.rm_rf!(dir) end)
    :ok = Kumbukumbu.tag_domain(r.id, key, "start", nil, nil, w)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        r.id,
        key,
        "start",
        at,
        [
          %{role: :user, content: @said, sent_at: at, actor: w},
          %{role: :assistant, content: "Heard.", sent_at: at, actor: her}
        ],
        her
      )

    {:ok,
     conn: login(a),
     id: r.id,
     w: w,
     her: her,
     account: a.id,
     key: key,
     house: Kumbukumbu.audience("household", a.id),
     turn: "transcript/#{key}/start"}
  end

  # ---- helpers ----

  defp migrate!(c, content \\ @sam) do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", content, %{origin: "authored"}, c.w)
    assert :ok = Goals.migrate(c.id)
  end

  defp page(c), do: c.conn |> get("/v1/residents/#{c.id}/nouns") |> json_response(200)
  defp doc(c, name), do: Enum.find(page(c)["documents"], &(&1["name"] == name))
  defp rendered(c), do: elem(AgathosDaimon.file(c.id, "GOALS.md"), 1).content

  # The page's act, as the client sends it.
  defp act(c, payload), do: post(c.conn, "/v1/residents/#{c.id}/nouns/statement", payload)

  defp ok!(c, payload), do: act(c, payload) |> json_response(200)
  defp no!(c, payload), do: act(c, payload) |> json_response(422)

  defp her(c, op, fields) do
    assert {:ok, rows} = Nouns.write(c.id, Map.put(fields, "op", op), c.her)
    rows
  end

  defp placeholder(c, name) do
    [create | _] =
      her(c, "create", %{"text" => name, "kind" => "goal", "source" => c.turn, "quote" => @said})

    create["noun"]
  end

  # ---- D.10 ----

  test "D.10 sign off sends the proposed side's statement part, and the split follows", c do
    funded = placeholder(c, "Lantern funded")
    pays = placeholder(c, "Lantern pays its way")

    for noun <- [funded, pays] do
      [cand] = Enum.find(page(c)["documents"], &(noun in &1["sides"]))["candidates"]
      ok!(c, %{op: "confirm", noun: noun, part: cand["id"]})
    end

    ok!(c, %{op: "merge", noun: funded, other: pays})
    %{"rows" => [late]} = ok!(c, %{op: "state", noun: funded, part: "why", text: "So it stands"})
    her(c, "propose_side", %{"noun" => funded, "part" => late["id"], "side" => funded})

    merged = Enum.find(page(c)["documents"], &(funded in &1["sides"]))
    [s] = Enum.filter(merged["placements"], &(&1["state"] == "open"))
    # The row the page reads carries the part as "statement", never "part".
    refute Map.has_key?(s, "part")
    ok!(c, %{op: "sign_side", noun: merged["noun"], part: s["statement"], side: pays})
    ok!(c, %{op: "split", noun: merged["noun"]})

    assert Enum.any?(
             Enum.find(page(c)["documents"], &(&1["noun"] == pays))["statement"],
             &(&1["text"] == "So it stands")
           )
  end

  # ---- D.11 ----

  test "D.11 the list goes back whole after a framing part is withdrawn", c do
    migrate!(c)
    goals = page(c)["goals"]
    [first | _] = Enum.filter(goals["framing"], &(&1["state"] == "current"))
    ok!(c, %{op: "withdraw", part: first["id"]})

    list = page(c)["goals"]["list"]
    assert Enum.any?(list, &(&1["framing"] == first["statement"]))
    # Down on the first entry, as the page builds it.
    [a, b | rest] = list
    ok!(c, %{op: "list", entries: [b, a | rest]})
    assert page(c)["goals"]["list"] == [b, a | rest]
    refute rendered(c) =~ first["text"]
  end

  test "D.11 the list goes back whole while a framing line of hers is on offer", c do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", @sam, %{origin: "authored"}, c.w)
    hers = @sam <> "[Added by the resident at Sam's request.]\n"
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", hers, %{}, c.her)
    assert :ok = Goals.migrate(c.id)

    goals = page(c)["goals"]
    [offer] = Enum.filter(goals["framing"], &(&1["state"] == "offered"))
    assert Enum.any?(goals["list"], &(&1["framing"] == offer["statement"]))
    lantern = Enum.find_index(goals["list"], & &1["noun"])

    ok!(c, %{op: "list", entries: List.delete_at(goals["list"], lantern)})
    refute rendered(c) =~ "A lamp for the night market."
    # A new entry still has to be his: a framing id nobody wrote is refused.
    no!(c, %{op: "list", entries: [%{framing: "framing/nobody"}]})
  end

  test "D.11 a noun on his list stays acceptable after she changes its kind", c do
    migrate!(c)
    lantern = doc(c, "Lantern")
    her(c, "kind", %{"noun" => lantern["noun"], "kind" => "idea"})
    [a, b | rest] = page(c)["goals"]["list"]
    ok!(c, %{op: "list", entries: [b, a | rest]})
    # A noun not on it that is not a goal or project is still refused.
    marta = her(c, "create", %{"text" => "Marta", "kind" => "person", "source" => c.turn})
    no!(c, %{op: "list", entries: [b, a | rest] ++ [%{noun: hd(marta)["noun"]}]})
  end

  # ---- D.12 ----

  test "D.12 he writes, changes, sets the domain of and withdraws his framing text", c do
    migrate!(c)

    %{"rows" => [f, _list]} = ok!(c, %{op: "framing", text: "Evenings are for the boat.\n"})
    assert List.last(page(c)["goals"]["list"]) == %{"framing" => f["statement"]}
    assert rendered(c) =~ "Evenings are for the boat."

    %{"rows" => [_marker, v]} =
      ok!(c, %{op: "framing", text: "Evenings are for sailing.\n", revises: f["statement"]})

    assert rendered(c) =~ "Evenings are for sailing."
    refute rendered(c) =~ "for the boat"

    ok!(c, %{op: "domain", part: v["id"], domain: "recovery"})
    refute Goals.render(c.id, c.house) =~ "Evenings"
    assert rendered(c) =~ "Evenings are for sailing."

    ok!(c, %{op: "withdraw", part: v["id"]})
    refute rendered(c) =~ "Evenings"
  end

  # ---- D.13 ----

  test "D.13 the status picker's payloads are accepted; a status written as text is not", c do
    migrate!(c)
    lantern = doc(c, "Lantern")
    ok!(c, %{op: "state", noun: lantern["noun"], part: "status", status: "met"})
    [st] = Enum.filter(doc(c, "Lantern")["statement"], &(&1["part"] == "status"))
    assert st["status"] == "met"

    no!(c, %{
      op: "state",
      noun: lantern["noun"],
      part: "status",
      text: "Met",
      revises: st["statement"]
    })

    ok!(c, %{
      op: "state",
      noun: lantern["noun"],
      part: "status",
      status: "set_aside",
      revises: st["statement"]
    })

    %{"rows" => _} =
      ok!(c, %{
        op: "create",
        name: "Lantern two",
        kind: "project",
        part: "what",
        text: "Brighter."
      })

    two = doc(c, "Lantern two")

    ok!(c, %{
      op: "state",
      noun: lantern["noun"],
      part: "status",
      status: "replaced",
      replaced_by: two["noun"],
      revises: st["statement"]
    })

    assert [%{"status" => "replaced", "replaced_by" => replaced}] =
             Enum.filter(doc(c, "Lantern")["statement"], &(&1["part"] == "status"))

    assert replaced == two["noun"]
  end

  # ---- the offers list ----

  test "an offered line on a goal is adopted from the list with the page's payload", c do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", @sam, %{origin: "authored"}, c.w)
    line = "[Added by the resident at Sam's request.]\n"

    hers =
      String.replace(@sam, "sold by spring.\n", "sold by spring.\n" <> line)

    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", hers, %{}, c.her)
    assert :ok = Goals.migrate(c.id)
    lantern = doc(c, "Lantern")
    [o] = Enum.filter(lantern["offers"], &(&1["state"] == "offered"))
    ok!(c, %{op: "adopt", noun: lantern["noun"], part: o["id"]})
    assert rendered(c) == hers
  end

  # ---- E: 64.8/q2 on its lean ----

  test "E he starts a goal himself: his name, kind and first part, in effect at once", c do
    migrate!(c)

    %{"rows" => rows} =
      ok!(c, %{
        op: "create",
        name: "Learn to sail",
        kind: "goal",
        part: "what",
        text: "Out by June."
      })

    assert Enum.map(rows, & &1["op"]) == ~w(create first state list)
    assert Enum.all?(rows, &(&1["actor"] == "witness:" <> c.account))
    sail = doc(c, "Learn to sail")
    assert sail["kind"] == "goal"
    assert [%{"part" => "what", "text" => "Out by June."} = p] = sail["statement"]
    # The screen's domain: the common room, so the household reads it.
    assert p["labels"] == [%{"kind" => "common_room"}]
    assert Goals.render(c.id, c.house) =~ "Out by June."
    # It joins the end of his list at once (64.8/q3's lean).
    assert List.last(page(c)["goals"]["list"]) == %{"noun" => sail["noun"]}
    assert rendered(c) =~ "## Learn to sail\n\nOut by June."
  end

  test "E a goal he starts in a domain he names is in that domain, name and part", c do
    migrate!(c)

    ok!(c, %{
      op: "create",
      name: "Stay sober",
      kind: "goal",
      part: "why",
      text: "For the kids.",
      domain: "recovery"
    })

    assert doc(c, "Stay sober")
    refute Goals.render(c.id, c.house) =~ "sober"
    assert rendered(c) =~ "For the kids."
  end

  test "E he starts only a goal or project, named, with words", c do
    migrate!(c)
    before = page(c)
    no!(c, %{op: "create", name: "Marta", kind: "person", part: "what", text: "A friend."})
    no!(c, %{op: "create", name: " ", kind: "goal", part: "what", text: "x"})
    no!(c, %{op: "create", name: "Sail", kind: "goal", part: "what", text: " "})
    no!(c, %{op: "create", text: "Sail", kind: "goal", source: c.turn})
    assert page(c) == before
  end

  test "a refusal of his act names the check that fired, the words the page shows", c do
    migrate!(c)

    assert %{"error" => %{"kind" => "seshat_noun_invalid", "meaning" => meaning}} =
             no!(c, %{op: "create", name: "Sail", kind: "goal", text: "Out past the harbour."})

    assert meaning =~ "A statement part is what, why or done"

    assert %{"error" => %{"meaning" => "Give the words."}} =
             no!(c, %{op: "create", name: "Sail", kind: "goal", part: "what", text: " "})
  end

  # ---- third round, 3: the domain choice on Start and Rewrite ----

  test "3 Start's preset payload puts the name and first part in the common room", c do
    migrate!(c)

    ok!(c, %{
      op: "create",
      name: "Learn to sail",
      kind: "goal",
      part: "what",
      text: "Out by June.",
      domain: "common_room"
    })

    assert [p] = doc(c, "Learn to sail")["statement"]
    assert p["labels"] == [%{"kind" => "common_room"}]
    assert Goals.render(c.id, c.house) =~ "Out by June."
  end

  test "3 Rewrite's preset payload keeps a candidate's own domain and person", c do
    migrate!(c)
    said = "I want to stay sober at the fair."
    :ok = Kumbukumbu.tag_domain(c.id, c.key, "quiet", nil, "recovery", c.w)
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        c.id,
        c.key,
        "quiet",
        at,
        [
          %{role: :user, content: said, sent_at: at, actor: c.w},
          %{role: :assistant, content: "Heard.", sent_at: at, actor: c.her}
        ],
        c.her
      )

    lantern = doc(c, "Lantern")

    her(c, "candidate", %{
      "noun" => lantern["noun"],
      "text" => said,
      "source" => "transcript/#{c.key}/quiet"
    })

    [cand] = doc(c, "Lantern")["candidates"]
    [%{"domain" => "recovery", "person" => person}] = cand["labels"]

    # The payload the page builds from the candidate's label.
    %{"rows" => [_made, part]} =
      ok!(c, %{
        op: "rewrite",
        noun: lantern["noun"],
        part: cand["id"],
        text: "I want to stay sober at the fair, and after.",
        statement_part: "what",
        domain: "recovery",
        person: person
      })

    assert part["labels"] == cand["labels"]
    refute Goals.render(c.id, c.house) =~ "sober"
    assert rendered(c) =~ "and after."
  end

  # ---- third round, small: a withdrawn framing part comes off his list ----

  test "a withdrawn framing part is taken off his list with the page's payload", c do
    migrate!(c)
    [first | _] = Enum.filter(page(c)["goals"]["framing"], &(&1["state"] == "current"))
    ok!(c, %{op: "withdraw", part: first["id"]})
    list = page(c)["goals"]["list"]
    i = Enum.find_index(list, &(&1["framing"] == first["statement"]))
    ok!(c, %{op: "list", entries: List.delete_at(list, i)})
    refute Enum.any?(page(c)["goals"]["list"], &(&1["framing"] == first["statement"]))
  end

  # ---- third round, 5: what he lists before the cutover stays listed ----

  test "a goal and a framing part he writes before the cutover stay on his list after it", c do
    :ok = AgathosDaimon.write_file(c.id, "GOALS.md", @sam, %{origin: "authored"}, c.w)

    %{"rows" => [kiln | _]} =
      ok!(c, %{op: "create", name: "Kiln", kind: "goal", part: "what", text: "A kiln of my own."})

    # One the migration also finds: on his list once, where the file has it.
    %{"rows" => [lantern | _]} =
      ok!(c, %{op: "create", name: "Lantern", kind: "project", part: "why", text: "Light sells."})

    %{"rows" => [f, _]} = ok!(c, %{op: "framing", text: "Mornings are slow.\n"})
    assert :ok = Goals.migrate(c.id)

    list = page(c)["goals"]["list"]
    assert Enum.take(list, -2) == [%{"noun" => kiln["noun"]}, %{"framing" => f["statement"]}]
    assert Enum.count(list, &(&1["noun"] == lantern["noun"])) == 1
    assert Enum.find(list, &(&1["noun"] == lantern["noun"]))["heading"] == "## Lantern\n\n"
    assert Enum.count(list, &(&1["noun"] == kiln["noun"])) == 1

    text = rendered(c)
    assert text =~ "A kiln of my own."
    assert text =~ "Mornings are slow."
    assert text =~ "A lamp for the night market."
  end
end
