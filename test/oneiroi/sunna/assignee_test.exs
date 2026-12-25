defmodule Oneiroi.Sunna.AssigneeTest do
  @moduledoc "The queue's assignee, read and written as the string it is stored and sent as."
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Rules.Assignee

  @id "7b0b3c1e-8d0a-4c55-9a43-0f6d1d2d6a10"

  test "every kind prints as its stored string and parses back to itself" do
    for {string, assignee} <- [
          {"unknown", Assignee.unknown()},
          {"resident:" <> @id, Assignee.resident(@id)},
          {"witness:" <> @id, Assignee.witness(@id)},
          {"coder:" <> @id, Assignee.coder(@id)}
        ] do
      assert Assignee.print(assignee) == string
      assert to_string(assignee) == string
      assert Assignee.parse(string) == {:ok, assignee}
    end

    assert Assignee.parse("house:" <> @id) == :error
    assert Assignee.parse(nil) == :error
  end

  test "valid is a known kind with a UUID, or unknown; a member is a resident or a witness" do
    assert Assignee.valid?("unknown")
    assert Assignee.valid?("coder:" <> @id)
    assert Assignee.valid?("witness:" <> @id)
    refute Assignee.valid?("resident:lily")
    refute Assignee.valid?(nil)

    assert Assignee.member?("resident:" <> @id)
    assert Assignee.member?("witness:" <> @id)
    refute Assignee.member?("coder:" <> @id)
    refute Assignee.member?("unknown")
  end

  test "the old spelling reads as her coder (sunna#217)" do
    assert Assignee.parse("claude-code:" <> @id) == {:ok, Assignee.coder(@id)}
    assert Assignee.print(Assignee.coder(@id)) == "coder:" <> @id
  end

  test "a coder is its resident's, and an actor is its assignee string" do
    assert Assignee.coder_of("coder:" <> @id) == "resident:" <> @id
    assert Assignee.coder_of("claude-code:" <> @id) == "resident:" <> @id
    assert Assignee.coder_of("resident:" <> @id) == nil
    assert Assignee.resident_id("coder:" <> @id) == @id
    assert Assignee.resident_id("resident:" <> @id) == @id
    assert Assignee.resident_id("witness:" <> @id) == nil

    assert Assignee.of_actor(%{kind: :resident, id: @id}) == "resident:" <> @id
    assert Assignee.of_actor(%{kind: :witness, id: @id}) == "witness:" <> @id
    assert Assignee.of_actor(%{kind: :job, id: "sunna_work"}) == nil
  end
end
