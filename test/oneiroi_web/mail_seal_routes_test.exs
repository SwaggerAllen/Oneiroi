defmodule OneiroiWeb.MailSealRoutesTest do
  @moduledoc """
  The seal on every web route a witness reaches (kumbukumbu#93; the mail
  build checklist rev 5, checks 1, 2, 3, 7 and 8). Lily and Iris share a
  house and one witness. A letter between them is sealed: on the letters
  route he gets its envelope (from, to, when, no words, no read state);
  search never matches it, not even as an envelope; the house's activity
  shows that it was sent, never whether it was read. A letter of the dyad
  (his to her) and a letter sent open read whole. An adapter's token
  reaches none of these routes. Her own tools, where she is a party,
  read it whole.
  """
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Gaia
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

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

    mail(lily, %{to: "Iris", text: "Just between us, the sealed one."})
    mail(lily, %{to: "Iris", text: "For the whole house, the open one.", open: true})

    {:ok, _} =
      Kumbukumbu.send_letter(
        lily.id,
        nil,
        %{to: "Oneiroi chat", text: "From him, the dyad one."},
        andrew
      )

    # Iris reads her copy: read state the witness must never see.
    Tools.run("letter_inbox", "{}", turn(iris))

    conn =
      login(account)

    {:ok, conn: conn, lily: lily, iris: iris, andrew: andrew}
  end

  defp resident!(account, name) do
    slug = "#{String.downcase(name)}-#{System.unique_integer([:positive])}"
    actor = Actor.new(:witness, account.id)
    {:ok, id} = AgathosDaimon.create(name, slug, account.id, actor)
    Fixtures.agreed!(id, account.id)
    {:ok, chat} = Kumbukumbu.main_session(id, account.id, actor)
    %{id: id, name: name, actor: Actor.new(:resident, id), chat: chat}
  end

  defp turn(r),
    do: %{resident_id: r.id, session_key: r.chat, turn_ref: "t-#{r.name}", resident: r.actor}

  defp mail(from, args), do: Tools.run("letter_send", Jason.encode!(args), turn(from))

  defp letters(conn, r), do: conn |> get("/v1/residents/#{r.id}/letters") |> json_response(200)

  defp found(conn, r, q),
    do:
      conn
      |> get("/v1/residents/#{r.id}/search", %{q: q, scope: "letters"})
      |> json_response(200)
      |> Map.fetch!("results")

  test "the letters route: the sealed letter is its envelope; the dyad's and the open one read whole",
       ctx do
    spec = OneiroiWeb.ApiSpec.spec()

    for r <- [ctx.lily, ctx.iris] do
      rows = letters(ctx.conn, r)
      # Sealed envelopes and whole letters alike are HouseLetters (apsu#49).
      Enum.each(rows, &assert_schema(&1, "HouseLetter", spec))
      body = Jason.encode!(rows)
      refute body =~ "the sealed one"
      assert body =~ "the open one"

      sealed = Enum.find(rows, & &1["sealed"])
      assert %{"text" => nil, "read_by" => [], "read_at" => nil, "from" => from} = sealed
      # The envelope keeps who it is from.
      assert from in ["Lily", "Oneiroi chat"]
    end

    assert Jason.encode!(letters(ctx.conn, ctx.lily)) =~ "the dyad one"
  end

  # kumbukumbu#144: every letter carries `noticed_as` (Ex 9), the noticed
  # one its notice's number, every other letter null (Ex 6, 8); and the
  # guard (O6): a sealed letter's envelope reads null though its letter
  # was noticed. No late answer is sealed today, so both notices are
  # pointed by hand.
  test "the letters route: noticed_as on every letter, null on a noticed sealed envelope", ctx do
    spec = OneiroiWeb.ApiSpec.spec()
    before = letters(ctx.conn, ctx.lily)
    sealed = Enum.find(before, & &1["sealed"])["number"]
    dyad = Enum.find(before, &(&1["text"] == "From him, the dyad one."))["number"]

    notice = fn n ->
      {:ok, %{number: k}} =
        Kumbukumbu.letter_to_session(ctx.lily.id, ctx.lily.chat, "noticed", Actor.platform(), %{
          notice_of: n
        })

      k
    end

    _ = notice.(sealed)
    k = notice.(dyad)

    rows = letters(ctx.conn, ctx.lily)
    Enum.each(rows, &assert_schema(&1, "HouseLetter", spec))
    assert Enum.all?(rows, &Map.has_key?(&1, "noticed_as"))

    by_number = Map.new(rows, &{&1["number"], &1["noticed_as"]})
    assert by_number[dyad] == k
    assert by_number[sealed] == nil
    assert by_number |> Map.delete(dyad) |> Map.values() |> Enum.all?(&is_nil/1)
  end

  test "search never matches a sealed letter, not even as an envelope", ctx do
    for r <- [ctx.lily, ctx.iris] do
      assert found(ctx.conn, r, "sealed one") == []
      assert found(ctx.conn, r, "between us") == []
      assert [_] = found(ctx.conn, r, "open one")
    end

    assert [_] = found(ctx.conn, ctx.lily, "dyad one")
  end

  test "the house's activity shows a sealed letter was sent, never that it was read", ctx do
    rows =
      ctx.conn
      |> get("/v1/household/activity")
      |> json_response(200)
      |> Map.fetch!("activity")
      |> Enum.filter(&(&1["kind"] == "letter" and &1["resident_id"] == ctx.iris.id))

    # Iris read both: the sealed one's read state is hers, the open one's the house's.
    assert %{"read_by" => []} = Enum.find(rows, &(&1["number"] == 1))
    assert %{"read_by" => ["Oneiroi chat"]} = Enum.find(rows, &(&1["number"] == 2))
    refute Jason.encode!(rows) =~ "the sealed one"
  end

  test "her own tools, where she is a party, read it whole", ctx do
    assert Tools.run("letter_list", "{}", turn(ctx.iris)) =~ "Just between us"
  end

  test "an adapter's token reaches none of the witness's letter routes", ctx do
    {:ok, token} = AgathosDaimon.register_adapter(ctx.lily.id, "claude-code", "brain", ctx.andrew)
    as = put_req_header(build_conn(), "authorization", "Bearer " <> token)

    for path <- ["/v1/residents/#{ctx.lily.id}/letters", "/v1/residents/#{ctx.lily.id}/search"] do
      conn = get(as, path, %{q: "sealed", scope: "letters"})
      assert conn.status in [401, 404]
      refute conn.resp_body =~ "the sealed one"
    end
  end
end
