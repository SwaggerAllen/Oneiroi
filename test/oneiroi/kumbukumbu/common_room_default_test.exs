defmodule Oneiroi.Kumbukumbu.CommonRoomDefaultTest do
  @moduledoc """
  Nothing writes unclassified where she or her witness can classify
  after (kumbukumbu#134), and both can reclassify every kind those writes
  make (kumbukumbu#110, #135; seshat#102, #103): a tool call with no turn
  takes its conversation's domain or the common room; an imported row, a
  version the witness or the platform writes and an adopted one are the
  common room; a journal day is its rows' labels as they stand.
  """
  use Oneiroi.DataCase, async: true

  alias Oneiroi.Actor
  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Apsu.Clock
  alias Oneiroi.Brain
  alias Oneiroi.Brain.Tools
  alias Oneiroi.Fixtures
  alias Oneiroi.Kumbukumbu
  alias Oneiroi.Seshat
  alias Oneiroi.SimaQian

  @common [%{"kind" => "common_room"}]
  @common_ledger [%{"id" => "label", "labels" => "common_room"}]

  setup do
    account = Fixtures.account!()
    id = account |> Fixtures.resident!() |> Map.fetch!(:id)
    Fixtures.declare_domains!(id, account.id, ~w(recovery))
    andrew = Actor.new(:witness, account.id)
    {:ok, key} = Kumbukumbu.main_session(id, account.id, andrew)
    {:ok, dir} = SimaQian.repository_dir(id)
    on_exit(fn -> File.rm_rf!(dir) end)

    {:ok,
     id: id,
     key: key,
     dir: dir,
     account: account,
     andrew: andrew,
     lily: Actor.new(:resident, id),
     recovery: [%{"person" => "account:" <> account.id, "domain" => "recovery"}]}
  end

  defp run(ctx, name, args, key, ref),
    do:
      Tools.run(name, Jason.encode!(args), %{
        resident_id: ctx.id,
        session_key: key,
        turn_ref: ref,
        resident: ctx.lily
      })

  defp in_recovery(ctx, ref) do
    at = Clock.now()

    :ok =
      Kumbukumbu.capture(
        ctx.id,
        ctx.key,
        ref,
        at,
        [
          %{role: :user, content: "the meeting", sent_at: at, actor: ctx.andrew},
          %{role: :assistant, content: "Noon.", sent_at: at, actor: ctx.lily}
        ],
        ctx.lily
      )

    :ok = Kumbukumbu.tag_domain(ctx.id, ctx.key, ref, nil, "recovery", ctx.andrew)
  end

  defp today(ctx), do: Oneiroi.Sunna.today(ctx.id).day
  defp rows(ctx), do: Seshat.journal_day(ctx.id, today(ctx)).entries
  defp row(ctx, text), do: Enum.find(rows(ctx), &(&1.text == text))

  defp ledger(ctx, path),
    do: Seshat.written_ledger(ctx.id, path, File.read!(Path.join(ctx.dir, path)))

  describe "a tool call with no turn (over MCP with none open)" do
    test "writes the common room in a conversation with no domain", ctx do
      assert run(ctx, "journal_add", %{kind: "note", text: "No turn here."}, nil, nil) =~ "Added"
      assert row(ctx, "No turn here.").labels == @common

      assert run(ctx, "self_letter_write", %{text: "To you, next."}, nil, nil) =~ "written"
      assert [%{labels: @common}] = AgathosDaimon.self_letters(ctx.id)

      assert run(ctx, "letter_send", %{to: "house", text: "Hello, house."}, ctx.key, nil) =~
               "Sent"

      assert Enum.find(Kumbukumbu.letters(ctx.id), &(&1.text == "Hello, house.")).labels ==
               @common

      run(ctx, "document_write", %{path: "design/plain.md", content: "Plain.\n"}, nil, nil)
      assert ledger(ctx, "design/plain.md") == @common_ledger
    end

    test "takes its conversation's current domain", ctx do
      in_recovery(ctx, "t-rec")

      assert run(ctx, "journal_add", %{kind: "note", text: "After noon."}, ctx.key, nil) =~
               "Added"

      assert row(ctx, "After noon.").labels == ctx.recovery
    end
  end

  test "an imported journal row is the common room", ctx do
    day = today(ctx)

    {:ok, 1} =
      Seshat.import_journal(ctx.id, [%{day: day, kind: "note", text: "From before."}], ctx.andrew)

    assert row(ctx, "From before.").labels == @common
  end

  test "a resident's row with no provenance is the common room", ctx do
    {:ok, _} = Seshat.journal_add(ctx.id, nil, "note", "Plain row.", ctx.lily)
    assert row(ctx, "Plain row.").labels == @common
  end

  describe "a document no turn of hers wrote" do
    test "his write and the reactions file are the common room", ctx do
      {:ok, _} = Seshat.write(ctx.id, "design/his.md", "His words.\n", ctx.andrew)
      assert ledger(ctx, "design/his.md") == @common_ledger

      :ok = Brain.set_react_vocabulary(ctx.id, [{"👍", "yes"}], ctx.andrew)
      assert ledger(ctx, "REACTIONS.md") == @common_ledger
    end

    test "an adopted file is the common room", ctx do
      File.mkdir_p!(Path.join(ctx.dir, "design"))
      File.write!(Path.join(ctx.dir, "design/found.md"), "Found.\n")
      {:ok, _} = Seshat.adopt(ctx.id, "design/found.md", ctx.lily)
      assert ledger(ctx, "design/found.md") == @common_ledger
    end
  end

  describe "a journal day file" do
    test "is its rows' labels as they stand, and follows a row reclassified", ctx do
      in_recovery(ctx, "t-rec")
      run(ctx, "journal_add", %{kind: "note", text: "The meeting."}, ctx.key, "t-rec")
      {:ok, _} = Seshat.journal_add(ctx.id, nil, "note", "His row.", ctx.andrew)
      path = "journal/#{today(ctx)}.md"

      held = ledger(ctx, path)
      assert %{"id" => "label", "labels" => "common_room"} in held
      assert Enum.any?(held, &match?(%{"labels" => [%{"domain" => "recovery"}]}, &1))

      n = row(ctx, "The meeting.").number

      assert run(
               ctx,
               "record_classify",
               %{kind: "journal", id: "#{today(ctx)}/#{n}", domain: "none", note: "plain"},
               ctx.key,
               "t-cl"
             ) =~ "Classified"

      assert ledger(ctx, path) == @common_ledger
    end
  end

  describe "reclassifying, hers and his" do
    setup ctx do
      run(ctx, "journal_add", %{kind: "note", text: "A row."}, ctx.key, "t-w")
      run(ctx, "self_letter_write", %{text: "Next self."}, ctx.key, "t-w")
      run(ctx, "letter_send", %{to: "house", text: "To the house."}, ctx.key, "t-w")

      %{
        journal: "#{today(ctx)}/#{row(ctx, "A row.").number}",
        letter:
          to_string(Enum.find(Kumbukumbu.letters(ctx.id), &(&1.text == "To the house.")).number),
        self_letter: to_string(hd(AgathosDaimon.self_letters(ctx.id)).number)
      }
    end

    test "she classifies each record kind herself", ctx do
      for kind <- ~w(journal letter self_letter) do
        id = Map.fetch!(ctx, String.to_atom(kind))

        assert run(
                 ctx,
                 "record_classify",
                 %{kind: kind, id: id, domain: "recovery", note: "hers"},
                 ctx.key,
                 "t-c"
               ) =~ "Classified"

        assert %{^id => [%{"domain" => "recovery"}]} =
                 Kumbukumbu.classified_labels(ctx.id, kind, [id])
      end
    end

    test "he proposes each record kind's classification; her accept is hers, her decline leaves it",
         ctx do
      for kind <- ~w(journal letter self_letter) do
        id = Map.fetch!(ctx, String.to_atom(kind))

        assert {:ok, %{domain: "recovery"}} =
                 Kumbukumbu.propose_record_classification(
                   ctx.id,
                   kind,
                   id,
                   {"account:" <> ctx.account.id, "recovery"},
                   "this was about the meeting",
                   ctx.andrew
                 )

        # Nothing classified until she answers.
        assert Kumbukumbu.classified_labels(ctx.id, kind, [id]) == %{}
      end

      listed = run(ctx, "classification_list", %{}, ctx.key, "t-a")
      assert listed =~ "kind journal, id #{ctx.journal}"
      assert listed =~ "kind self_letter, id #{ctx.self_letter}"

      assert Enum.count(
               Brain.waiting_on_her(ctx.id),
               &(&1.kind == "classification_proposal")
             ) == 3

      assert run(
               ctx,
               "classification_answer",
               %{kind: "journal", id: ctx.journal, accept: true, note: "yes"},
               ctx.key,
               "t-a"
             ) =~ "Accepted."

      journal = ctx.journal

      assert %{^journal => [%{"domain" => "recovery"}]} =
               Kumbukumbu.classified_labels(ctx.id, "journal", [journal])

      assert run(
               ctx,
               "classification_answer",
               %{kind: "letter", id: ctx.letter, accept: false, note: "no"},
               ctx.key,
               "t-a"
             ) =~ "Declined"

      assert Kumbukumbu.classified_labels(ctx.id, "letter", [ctx.letter]) == %{}
      assert [%{kind: "self_letter"}] = Kumbukumbu.record_proposals(ctx.id)

      # An answer with nothing waiting is refused by name.
      assert run(
               ctx,
               "classification_answer",
               %{kind: "letter", id: ctx.letter, accept: true},
               ctx.key,
               "t-a"
             ) =~ "no classification proposal is waiting"
    end

    test "his proposal is refused for an undeclared domain, a missing record, or from her", ctx do
      assert {:error, %{kind: :kumbukumbu_domain_undeclared}} =
               Kumbukumbu.propose_record_classification(
                 ctx.id,
                 "letter",
                 ctx.letter,
                 {"account:" <> ctx.account.id, "poetry"},
                 nil,
                 ctx.andrew
               )

      assert {:error, %{kind: :kumbukumbu_no_such_record}} =
               Kumbukumbu.propose_record_classification(
                 ctx.id,
                 "letter",
                 "999",
                 {nil, nil},
                 nil,
                 ctx.andrew
               )

      assert {:error, %{kind: :kumbukumbu_record_proposal_invalid}} =
               Kumbukumbu.propose_record_classification(
                 ctx.id,
                 "letter",
                 ctx.letter,
                 {nil, nil},
                 nil,
                 ctx.lily
               )
    end

    test "a document, his write or a day file among them: hers to classify, his to propose",
         ctx do
      {:ok, _} = Seshat.write(ctx.id, "design/his.md", "His words.\n", ctx.andrew)
      day_file = "journal/#{today(ctx)}.md"

      for path <- ["design/his.md", day_file] do
        assert {:ok, _} =
                 Seshat.propose_classification(
                   ctx.id,
                   path,
                   "account:" <> ctx.account.id,
                   "recovery",
                   "his",
                   ctx.andrew
                 )

        assert run(ctx, "classification_answer", %{path: path, accept: true}, ctx.key, "t-d") =~
                 "Accepted."

        assert run(ctx, "document_classify", %{path: path, domain: "none"}, ctx.key, "t-d") =~
                 "Classified"
      end
    end
  end
end
