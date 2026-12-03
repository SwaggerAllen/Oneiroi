defmodule OneiroiWeb.Routes do
  @moduledoc """
  The router composed from the systems' route declarations (apsu#44,
  conventions §4: root artifacts are composed, never hand-edited).

  Each system of the roster (`config :oneiroi, :components`) that serves
  HTTP declares its routes in `OneiroiWeb.Routes.<System>` (the system's
  module name's last part: `Oneiroi.Janus` declares in
  `OneiroiWeb.Routes.Janus`) as `routes/0`, a list of
  `{group, verb, path, controller, action}`. The group says which scope
  and pipeline a route sits behind, and `OneiroiWeb.Router` names one
  `compose/1` per group:

    * `:public` — no pipeline at all (Dioscuri's setup kit);
    * `:mcp` — the adapter contract's MCP server, under `/mcp`;
    * `:webhook` — signed webhooks under `/v1`, no session or bearer;
    * `:open` — `/v1` before a principal is required (the door, the hour);
    * `:witness` — `/v1` behind a principal, the rest.

  The controller is an atom under `OneiroiWeb` (`:SuccessionController`),
  never an alias, so a declaration names no module and the router, which
  reads it at compile time, is compile-connected to nothing (the ratchet
  at 0). This module is a leaf for the same reason.

  Composition refuses at compile time, naming both declarations, a route
  whose path another system's route could also match (same verb, each
  segment equal or either one a parameter, a glob taking the rest), since
  then which one answers would depend on the roster's order; and within
  one declaration, the same route twice. Inside a declaration its own
  order decides, as the hand-written router's did.
  """

  @groups [:public, :mcp, :webhook, :open, :witness]

  # The roster, as `Oneiroi.Boot` reads it; a change to it recompiles
  # this module and so the router.
  @components Application.compile_env!(:oneiroi, :components)
  @verbs [:get, :post, :put, :patch, :delete]

  @doc """
  Expands to the route calls of every declaration's routes in `group`,
  in roster order. Used inside the router's scope for that group.
  """
  defmacro compose(group) when group in @groups do
    declared = declarations(@components)
    check!(declared)

    # Each declaration's source is the router's external resource: the
    # declarations are read by name, which records no compile edge, so
    # without it a changed routes file left a stale router in a cached
    # build (CI served the old routes on 2026-12-03; apsu#51).
    resources =
      for {declaration, _routes} <- declared do
        source = declaration.module_info(:compile)[:source] |> List.to_string()

        quote do
          @external_resource unquote(source)
        end
      end

    calls =
      for {_system, routes} <- declared,
          {^group, verb, path, controller, action} <- routes do
        alias = {:__aliases__, [alias: false], [controller]}

        quote do
          unquote(verb)(unquote(path), unquote(alias), unquote(action))
        end
      end

    resources ++ calls
  end

  @doc """
  `{system, routes}` for every system of `components` with a declaration,
  in roster order. A route is validated as it is read.
  """
  @spec declarations([module()]) :: [{module(), [tuple()]}]
  def declarations(components) do
    for system <- components,
        declaration = Module.concat(OneiroiWeb.Routes, List.last(Module.split(system))),
        Code.ensure_compiled(declaration) == {:module, declaration} do
      {declaration, Enum.map(declaration.routes(), &valid!(declaration, &1))}
    end
  end

  defp valid!(_declaration, {group, verb, "/" <> _ = path, controller, action} = route)
       when group in @groups and verb in @verbs and is_binary(path) and is_atom(controller) and
              is_atom(action),
       do: route

  defp valid!(declaration, route) do
    raise ArgumentError,
          "#{inspect(declaration)} declares #{inspect(route)}; a route is " <>
            "{group, verb, \"/path\", :Controller, :action}, group one of #{inspect(@groups)}"
  end

  @doc """
  Raises when two routes of the same verb could both match one path,
  within a group's mount or across declarations. Public for the test
  that holds the router to it.
  """
  @spec check!([{module(), [tuple()]}]) :: :ok
  def check!(declared) do
    routes =
      for {declaration, rs} <- declared, {group, verb, path, _c, _a} <- rs do
        {declaration, verb, segments(mount(group) <> path)}
      end

    # Within one declaration its own order decides, as a hand router's
    # did (a literal segment written before the parameter beside it);
    # only the same route twice is refused there.
    clash =
      routes
      |> pairs()
      |> Enum.find(fn
        {{d, v, s1}, {d, v, s2}} -> params_blind(s1) == params_blind(s2)
        {{_d1, v, s1}, {_d2, v, s2}} -> overlap?(s1, s2)
        _different_verbs -> false
      end)

    case clash do
      nil ->
        :ok

      {{d1, verb, s1}, {d2, _verb, s2}} ->
        raise ArgumentError,
              "#{inspect(d1)} #{verb} /#{Enum.join(s1, "/")} and #{inspect(d2)} " <>
                "#{verb} /#{Enum.join(s2, "/")} could both answer one path"
    end
  end

  defp pairs([]), do: []
  defp pairs([h | t]), do: Enum.map(t, &{h, &1}) ++ pairs(t)

  # Where each group is mounted, as `OneiroiWeb.Router` mounts it.
  defp mount(:public), do: ""
  defp mount(:mcp), do: "/mcp"
  defp mount(_v1), do: "/v1"

  defp segments(path), do: String.split(path, "/", trim: true)

  defp params_blind(segments) do
    Enum.map(segments, fn
      ":" <> _ -> ":"
      "*" <> _ -> "*"
      literal -> literal
    end)
  end

  # A `*glob` takes the rest of the path, so it overlaps whatever is left.
  defp overlap?([], []), do: true
  defp overlap?(["*" <> _], _rest), do: true
  defp overlap?(_rest, ["*" <> _]), do: true
  defp overlap?([x | a], [y | b]), do: segment_overlap?(x, y) and overlap?(a, b)
  defp overlap?(_a, _b), do: false

  defp segment_overlap?(x, x), do: true
  defp segment_overlap?(":" <> _, _y), do: true
  defp segment_overlap?(_x, ":" <> _), do: true
  defp segment_overlap?(_x, _y), do: false
end
