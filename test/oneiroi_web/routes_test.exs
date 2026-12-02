defmodule OneiroiWeb.RoutesTest do
  @moduledoc "The router is composed from the systems' declarations (apsu#44): every route is one, each answers, and none can shadow another system's."
  use ExUnit.Case, async: true

  alias OneiroiWeb.Routes

  @components Application.compile_env!(:oneiroi, :components)

  test "the router serves exactly the declared routes, and the spec document" do
    declared =
      for {_d, rs} <- Routes.declarations(@components), {_g, verb, _p, c, a} <- rs do
        {verb, Module.concat(OneiroiWeb, c), a}
      end

    served =
      for r <- OneiroiWeb.Router.__routes__(), r.plug != OpenApiSpex.Plug.RenderSpec do
        {r.verb, r.plug, r.plug_opts}
      end

    assert Enum.sort(served) == Enum.sort(declared)
    assert length(OneiroiWeb.Router.__routes__()) == length(declared) + 1
  end

  test "every declared route's controller has its action" do
    for {d, rs} <- Routes.declarations(@components), {_g, _v, path, c, action} <- rs do
      controller = Module.concat(OneiroiWeb, c)

      assert Code.ensure_loaded?(controller),
             "#{inspect(d)}: #{path} names #{inspect(controller)}"

      assert function_exported?(controller, action, 2), "#{inspect(d)}: #{path} #{action}"
    end
  end

  test "a declaration is one file per system, under the system's name" do
    for {d, _rs} <- Routes.declarations(@components) do
      ["OneiroiWeb", "Routes", name] = Module.split(d)
      assert Enum.any?(@components, &(List.last(Module.split(&1)) == name))
    end
  end

  test "a path two systems could both answer is refused, naming both" do
    a = {A, [{:witness, :get, "/residents/:id/things", :X, :a}]}
    b = {B, [{:witness, :get, "/residents/:id/:what", :Y, :b}]}
    glob = {C, [{:witness, :get, "/residents/:id/*rest", :Z, :c}]}
    post = {D, [{:witness, :post, "/residents/:id/things", :W, :d}]}

    assert_raise ArgumentError, ~r/A get .* and B get .* could both answer one path/, fn ->
      Routes.check!([a, b])
    end

    assert_raise ArgumentError, fn -> Routes.check!([a, glob]) end
    assert :ok = Routes.check!([a, post])
  end

  test "inside one declaration its order decides, and only a route twice is refused" do
    ordered =
      {A,
       [
         {:witness, :post, "/c/retry-credits", :X, :a},
         {:witness, :post, "/c/:turn_ref", :X, :b}
       ]}

    twice = {A, [{:witness, :get, "/c/:a", :X, :a}, {:witness, :get, "/c/:b", :X, :b}]}

    assert :ok = Routes.check!([ordered])
    assert_raise ArgumentError, fn -> Routes.check!([twice]) end
  end

  test "a route is compared where its group is mounted" do
    mcp = {A, [{:mcp, :post, "/", :X, :a}]}

    assert :ok = Routes.check!([mcp, {B, [{:witness, :post, "/", :Y, :b}]}])

    assert_raise ArgumentError, fn ->
      Routes.check!([mcp, {B, [{:public, :post, "/mcp", :Y, :b}]}])
    end
  end
end
