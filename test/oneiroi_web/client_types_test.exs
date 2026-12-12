defmodule OneiroiWeb.ClientTypesTest do
  @moduledoc "The client's types are the server's shapes (apsu#45): the generated file is what the schemas render, and an answer is what its schema says."
  use OneiroiWeb.ConnCase, async: true

  import OpenApiSpex.TestAssertions

  alias Oneiroi.Fixtures
  alias OneiroiWeb.ClientTypes
  alias OpenApiSpex.Schema

  # Beside this file, never the process's cwd (CLAUDE.md: an async test
  # elsewhere may have moved it).
  @root Path.expand("../..", __DIR__)

  test "every generated client file is what the server renders" do
    for {path, rendered} <- ClientTypes.files() do
      assert File.read!(Path.join(@root, path)) == rendered,
             "#{path} has drifted from the server: run mix oneiroi.client_types"
    end
  end

  # Task #43, Ex 7: a schema describes every resident's letters, so it names none of them.
  test "a house letter's description names no resident" do
    %{"HouseLetter" => %Schema{description: description}} = OneiroiWeb.MailJSON.schemas()
    assert description =~ "the work log between the resident's conversations"
    refute description =~ ~r/Lily|Scarlett/
  end

  test "the stream names are every router's prefix, as a notice names it" do
    streams = Oneiroi.Apsu.notice_streams()
    assert "conversation" in streams and "threads" in streams and "queue" in streams
    refute "regression" in streams or "task" in streams
    assert streams == Enum.sort(Enum.uniq(streams))
  end

  test "rendering is deterministic and spells each type one way" do
    schemas = %{
      "B" => %Schema{
        type: :object,
        required: [:z],
        properties: %{
          z: %Schema{type: :string, enum: ["x", "y"]},
          a: %Schema{type: :array, items: %Schema{type: :integer}, nullable: true},
          o: %Schema{type: :object, properties: %{n: %Schema{type: :boolean}}},
          r: %Schema{type: :object, additionalProperties: %Schema{type: :integer}}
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
             r?: Record<string, number>;
             z: 'x' | 'y';
           }
           """
  end

  test "every named schema is one an operation answers with (apsu#49)" do
    spec = OneiroiWeb.ApiSpec.spec()
    named = spec.components.schemas |> Map.keys() |> MapSet.new()
    refs = spec.paths |> collect([]) |> MapSet.new()

    # A schema reached only through another is answered with all the same.
    reached = reach(refs, spec.components.schemas)
    # `ApiError` is the body under `error` on every refusal (ErrorJSON,
    # Helpers), which no operation lists among its responses one by one.
    assert MapSet.difference(named, reached) == MapSet.new(["ApiError"])
  end

  describe "the conversation routes answer their schemas" do
    setup do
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

  defp collect(%OpenApiSpex.Reference{"$ref": "#/components/schemas/" <> name}, acc),
    do: [name | acc]

  defp collect(%_{} = struct, acc), do: struct |> Map.from_struct() |> collect(acc)

  defp collect(map, acc) when is_map(map),
    do: Enum.reduce(map, acc, fn {_k, v}, a -> collect(v, a) end)

  defp collect(list, acc) when is_list(list), do: Enum.reduce(list, acc, &collect/2)
  defp collect(_other, acc), do: acc

  defp reach(names, schemas) do
    more =
      names
      |> Enum.flat_map(&collect(Map.get(schemas, &1), []))
      |> MapSet.new()
      |> MapSet.union(names)

    if more == names, do: names, else: reach(more, schemas)
  end
end
