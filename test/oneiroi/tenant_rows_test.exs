defmodule Oneiroi.TenantRowsTest do
  @moduledoc """
  A resident's reads read her rows alone (apsu#80). The row policy is a
  disjunction, never an index condition, so a read that left the tenant
  to it read every tenant's rows: its cost grew with the platform's whole
  history, not hers. Each read here is run under her scope while another
  resident's history doubles, and the rows it read, counted by the
  transaction's own statistics (`pg_stat_xact_user_tables`), must not
  move. The sequential scan is switched off for the read, so the count
  is the index's: a seeded table this small would be scanned whole
  either way.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Fixtures
  alias Oneiroi.HuginnMuninn
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Nisaba
  alias Oneiroi.Repo
  alias Oneiroi.Scope
  alias Oneiroi.Seshat
  alias Oneiroi.Sunna

  @mine 3
  @theirs 150

  setup do
    witness = Fixtures.account!()
    her = Fixtures.resident!(witness)
    other = Fixtures.resident!(witness)
    {:ok, witness: witness, her: her.id, other: other.id, at: DateTime.utc_now()}
  end

  # {table, schema, row/3 (resident, i, ctx), her read}
  defp cases do
    [
      {"nisaba_usage", Nisaba.Store.Usage,
       fn r, _i, c ->
         %{
           resident_id: r,
           ref: Ecto.UUID.generate(),
           purpose: "chat",
           actor_kind: "resident",
           at: c.at,
           cost_nanos: 1
         }
       end,
       fn c -> Nisaba.Store.spent("chat", DateTime.add(c.at, -60), DateTime.add(c.at, 60)) end},
      {"kumbukumbu_context_injection", Kumbukumbu.ConversationStore.ContextInjection,
       fn r, i, c ->
         %{
           resident_id: r,
           account_id: c.witness.id,
           session_key: "s",
           turn_ref: "t#{i}",
           position: 0,
           label: "plugin:x",
           tokens: 1,
           at: c.at
         }
       end, fn _c -> Kumbukumbu.ConversationStore.shown("plugin:x") end},
      {"kumbukumbu_house_letter", Kumbukumbu.MemoryStore.HouseLetter,
       fn r, i, c ->
         %{
           resident_id: r,
           number: i,
           from_name: "a",
           to_name: "b",
           to_session: "s",
           text: "words",
           sent_at: c.at
         }
       end, fn _c -> Kumbukumbu.MemoryStore.house_letters_to("s") end},
      {"seshat_document", Seshat.Store.Document,
       fn r, i, c ->
         %{
           resident_id: r,
           path: "notes/#{i}.md",
           kind: "note",
           origin: "resident",
           registered_at: c.at
         }
       end, fn _c -> Seshat.Tables.document("notes/1.md") end},
      {"seshat_journal_entry", Seshat.Store.JournalEntry,
       fn r, i, c ->
         %{resident_id: r, day: "2026-12-01", number: i, kind: "entry", text: "words", at: c.at}
       end, fn c -> Seshat.Tables.journal_entries_since(DateTime.add(c.at, -60)) end},
      {"sunna_firing", Sunna.Store.Firing,
       fn r, i, c ->
         %{resident_id: r, key: "k#{i}", day: "2026-12-01", outcome: "fired", at: c.at}
       end, fn _c -> Sunna.Store.firings("2026-12-01") end},
      {"huginn_muninn_run", HuginnMuninn.Store.Run,
       fn r, i, c -> %{resident_id: r, key: "k", sequence: i, at: c.at, tone: "quiet"} end,
       fn _c -> HuginnMuninn.Store.latest_runs() end}
    ]
  end

  test "each read's rows stay hers while another resident's history doubles", c do
    for {table, schema, row, read} <- cases() do
      seed(schema, c.her, row, 1..@mine, c)
      seed(schema, c.other, row, 1..@theirs, c)
      before = read_rows(table, c.her, fn -> read.(c) end)
      seed(schema, c.other, row, (@theirs + 1)..(2 * @theirs), c)
      later = read_rows(table, c.her, fn -> read.(c) end)

      assert later == before,
             "#{table}: #{before} rows read, then #{later} once hers stayed and another's doubled"

      assert before < @theirs, "#{table}: #{before} rows read for #{@mine} of hers"
    end
  end

  defp seed(schema, resident, row, range, c) do
    Scope.resident(resident, fn ->
      Repo.insert_all(schema, Enum.map(range, &row.(resident, &1, c)))
    end)
  end

  # The rows the read fetched from the table, sequentially or through an
  # index, in this test's own transaction.
  defp read_rows(table, resident, fun) do
    Scope.resident(resident, fn ->
      Repo.query!("SET LOCAL enable_seqscan = off")
      before = fetched(table)
      fun.()
      fetched(table) - before
    end)
  end

  defp fetched(table) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT coalesce(seq_tup_read, 0) + coalesce(idx_tup_fetch, 0) FROM pg_stat_xact_user_tables WHERE relname = $1",
        [table]
      )

    n
  end
end
