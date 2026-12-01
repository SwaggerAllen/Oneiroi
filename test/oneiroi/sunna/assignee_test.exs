defmodule Oneiroi.Sunna.AssigneeTest do
  @moduledoc "The queue's assignee, read and written as the string it is stored and sent as."
  use ExUnit.Case, async: true

  alias Oneiroi.Sunna.Assignee

  @id "7b0b3c1e-8d0a-4c55-9a43-0f6d1d2d6a10"

  test "every kind prints as its stored string and parses back to itself" do
    for {string, assignee} <- [
          {"unknown", Assignee.unknown()},
          {"resident:" <> @id, Assignee.resident(@id)},
          {"witness:" <> @id, Assignee.witness(@id)},
          {"claude-code:" <> @id, Assignee.claude_code(@id)}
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
    assert Assignee.valid?("claude-code:" <> @id)
    assert Assignee.valid?("witness:" <> @id)
    refute Assignee.valid?("resident:lily")
    refute Assignee.valid?(nil)

    assert Assignee.member?("resident:" <> @id)
    assert Assignee.member?("witness:" <> @id)
    refute Assignee.member?("claude-code:" <> @id)
    refute Assignee.member?("unknown")
  end

  test "a Claude Code is its resident's, and an actor is its assignee string" do
    assert Assignee.claude_code_of("claude-code:" <> @id) == "resident:" <> @id
    assert Assignee.claude_code_of("resident:" <> @id) == nil
    assert Assignee.resident_id("claude-code:" <> @id) == @id
    assert Assignee.resident_id("resident:" <> @id) == @id
    assert Assignee.resident_id("witness:" <> @id) == nil

    assert Assignee.of_actor(%{kind: :resident, id: @id}) == "resident:" <> @id
    assert Assignee.of_actor(%{kind: :witness, id: @id}) == "witness:" <> @id
    assert Assignee.of_actor(%{kind: :job, id: "sunna_work"}) == nil
  end
end
