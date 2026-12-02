defmodule OneiroiWeb.ClientTypesTest do
  @moduledoc "The client's types are the server's shapes (apsu#45): the generated file is what the schemas render, and an answer is what its schema says."
  use OneiroiWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  alias Ecto.Adapters.SQL.Sandbox
  alias Oneiroi.Fixtures
  alias OneiroiWeb.ClientTypes
  alias OpenApiSpex.Schema

  # Beside this file, never the process's cwd (CLAUDE.md: an async test
  # elsewhere may have moved it).
  @generated Path.expand("../../" <> ClientTypes.path(), __DIR__)

  test "client/src/api/generated.ts is what the server's schemas render" do
    assert File.read!(@generated) == ClientTypes.render(),
           "the client's generated types have drifted from the server's schemas: run mix oneiroi.client_types"
  end

  test "rendering is deterministic and spells each type one way" do
    schemas = %{
      "B" => %Schema{
        type: :object,
        required: [:z],
        properties: %{
          z: %Schema{type: :string, enum: ["x", "y"]},
          a: %Schema{type: :array, items: %Schema{type: :integer}, nullable: true},
          o: %Schema{type: :object, properties: %{n: %Schema{type: :boolean}}}
        }
      },
      "A" => %Schema{type: :string, description: "an a"}
    }

    rendered = ClientTypes.render(schemas)
    assert rendered == ClientTypes.render(Map.new(Enum.reverse(Map.to_list(schemas))))

    assert rendered =~ """
           /** an a */
           export type A = string;

           export interface B {
             a?: number[] | null;
             o?: { n?: boolean; };
             z: 'x' | 'y';
           }
           """
  end

  describe "the conversation routes answer their schemas" do
    setup do
      Sandbox.start_owner!(Oneiroi.Repo, shared: true)
      |> then(&on_exit(fn -> Sandbox.stop_owner(&1) end))

      account = Fixtures.account!()
      resident = Fixtures.resident!(account)
      {:ok, conn: login(account), id: resident.id}
    end

    test "every session in the list is a Session", %{conn: conn, id: id} do
      conn |> post("/v1/residents/#{id}/sessions", %{kind: "main"}) |> json_response(201)
      sessions = conn |> get("/v1/residents/#{id}/sessions") |> json_response(200)

      assert [_ | _] = sessions
      spec = OneiroiWeb.ApiSpec.spec()
      for session <- sessions, do: assert_schema(session, "Session", spec)
    end
  end
end
