defmodule Oneiroi.Sunna.Queue.Templates do
  @moduledoc """
  The house queue's templates (sunna#80, §7): the starters the platform
  ships, a starter's roles made the house's members as it is defined
  when they are named (sunna#93), and a template made a task's layers as
  it opens, its roles resolved from the task's own roles (sunna#150):
  author the task's owner, witness the household's first witness, peer
  (the reviewing resident) a resident other than the author, chosen at
  opening, the one other resident by default when there is exactly one,
  builder the owner's attached Claude Code, unknown as written; and each
  artifact slot made the citation given or left as `slot:<name>` until
  it is filled.
  """

  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue.Household
  alias Oneiroi.Sunna.Queue.Reads
  alias Oneiroi.Sunna.Rules
  alias Oneiroi.Sunna.Rules.Assignee

  # Nobody yet: a role no member answers.
  # `Assignee.print(Assignee.unknown())`, written out: a compile-time call
  # into the rules' facade would make this file wait on all it calls.
  @unknown "unknown"

  # ---- the starter templates (§7) ----

  @doc """
  The templates the platform ships as starting points, by name. None is
  in a household's queue until a member defines it there (the cutover's
  first act, §6.2); `define_template/5` with `from:` copies one.
  """
  def starters do
    %{
      # A behavior proposal, a decision transfer, a build, its conflicts
      # resolved, and its release, in ten layers (sunna#150, #198), every
      # holder a role the task resolves as it opens. The reviews after
      # resolve-conflicts still throw back to the implement.
      "doc-to-pr" => %{
        title: "A behavior proposal, transferred, built and released",
        layers: [
          [
            %{
              name: "Draft the behavior proposal",
              type: "draft",
              role: "author",
              artifact: "design"
            }
          ],
          [
            %{
              name: "Promote it to the house",
              type: "promote-to-house",
              role: "author",
              artifact: "design",
              destination: "house"
            }
          ],
          [
            %{
              name: "Resident behavior review",
              type: "review",
              role: "peer",
              artifact: "design",
              throwback: "1.1"
            }
          ],
          [
            %{
              name: "Final behavior review",
              type: "review",
              role: "witness",
              artifact: "design",
              throwback: "1.1"
            }
          ],
          [
            %{
              name: "Prepare the decision transfer",
              type: "decision-transfer",
              role: "builder",
              artifact: "pr"
            }
          ],
          [
            %{
              name: "Resident transfer review",
              type: "review",
              role: "peer",
              artifact: "pr",
              throwback: "5.1"
            },
            %{
              name: "Witness transfer review",
              type: "review",
              role: "witness",
              artifact: "pr",
              throwback: "5.1"
            }
          ],
          [
            %{
              name: "Implement with maintained docs",
              type: "implement",
              role: "builder",
              artifact: "pr"
            }
          ],
          [
            %{
              name: "Resolve conflicts",
              type: "resolve-conflicts",
              role: "builder",
              artifact: "pr"
            }
          ],
          [
            %{
              name: "As-built review",
              type: "review",
              role: "author",
              artifact: "pr",
              throwback: "7.1"
            },
            %{
              name: "PR review",
              type: "review",
              role: "witness",
              artifact: "pr",
              destination: "staging",
              action: "merge",
              throwback: "7.1"
            }
          ],
          [
            %{
              name: "Release",
              type: "release",
              role: "witness",
              artifact: "pr",
              destination: "main"
            }
          ]
        ]
      }
    }
  end

  @doc """
  A starter's roles made the house's members as it is defined

  (sunna#93): `roles`, role → assignee; the owner's Claude Code builds
  unless named. A role left unnamed stays a role.
  """
  def holders(layers, roles) when is_map(roles) and map_size(roles) > 0 do
    roles = Map.new(roles, fn {k, v} -> {to_string(k), v} end)

    roles =
      case Rules.assignee_parse(roles["author"]) do
        {:ok, %Assignee{kind: :resident, id: id}} ->
          Map.put_new(roles, "builder", Rules.assignee_print(Rules.assignee_coder(id)))

        _other ->
          roles
      end

    Enum.map(layers, fn layer -> Enum.map(layer, &held(&1, roles)) end)
  end

  def holders(layers, _roles), do: layers

  defp held(spec, roles) do
    case roles[to_string(Household.get(spec, :role))] do
      nil ->
        spec

      who ->
        spec
        |> Map.new(fn {k, v} -> {to_string(k), v} end)
        |> Map.delete("role")
        |> Map.put("assignee", who)
    end
  end

  # ---- a template made a task's layers ----

  @doc "A task's layers: given whole, or its template's resolved for the owner (§7)."
  def layers_for(household_id, attrs, owner) do
    case {attrs[:layers], attrs[:template]} do
      {layers, _} when is_list(layers) ->
        {:ok, layers}

      {nil, name} when is_binary(name) ->
        case Reads.template(household_id, name) do
          nil ->
            {:error, Error.new(:sunna_queue_no_such_template, :sunna_queue_task_template)}

          t ->
            household_id
            |> resolve(t.layers["layers"], owner, attrs[:roles] || %{}, attrs[:slots] || %{})
            |> then(&{:ok, &1})
        end

      _neither ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_no_layers)}
    end
  end

  @doc """
  A template's layers made a task's (§7), as `layers_for/3` makes them,
  for a caller that holds the layers already (a schedule's snapshot,
  sunna/checkins#4): roles made members, `each-resident` made one step
  for each of `residents` (every resident member when nil), a layer
  left with no step left out (sunna/queue#36), and slots made
  citations.
  """
  def resolve(household_id, layers, owner, roles, slots, residents \\ nil) do
    members = Reads.members(household_id)

    residents =
      residents || for(%{kind: "resident", assignee: a} <- members, do: a)

    defaults = %{
      "author" => owner,
      "witness" => first(members, "witness"),
      "peer" => peer(members, owner),
      "builder" => claude_code(owner, Reads.builders(household_id)),
      "unknown" => @unknown,
      "resident" => @unknown
    }

    roles = Map.merge(defaults, Map.new(roles, fn {k, v} -> {to_string(k), v} end))
    slots = Map.new(slots, fn {k, v} -> {to_string(k), v} end)

    layers
    |> Enum.map(fn layer -> Enum.flat_map(layer, &each(&1, residents)) end)
    |> Enum.reject(&(&1 == []))
    |> Enum.map(fn layer ->
      for spec <- layer do
        slot = Household.get(spec, :artifact)

        %{
          name: Household.get(spec, :name),
          slot: slot,
          type: Household.get(spec, :type),
          # A holder the template names is the holder (sunna#93).
          assignee:
            Household.get(spec, :assignee) || roles[Household.get(spec, :role)] || @unknown,
          artifact: slot && (slots[slot] || "slot:#{slot}"),
          destination: Household.get(spec, :destination),
          surface_additions: Household.get(spec, :surface_additions) || [],
          action: Household.get(spec, :action),
          optional: Household.get(spec, :optional) == true,
          throwback: Household.get(spec, :throwback)
        }
      end
    end)
  end

  # A step held by each resident: one step for every resident, each hers
  # (sunna/queue#36).
  defp each(spec, residents) do
    if to_string(Household.get(spec, :role)) == "each-resident",
      do: Enum.map(residents, &held_by(spec, &1)),
      else: [spec]
  end

  defp held_by(spec, who) do
    spec
    |> Map.new(fn {k, v} -> {to_string(k), v} end)
    |> Map.delete("role")
    |> Map.put("assignee", who)
  end

  defp first(members, kind),
    do: Enum.find_value(members, @unknown, &(&1.kind == kind && &1.assignee))

  # The peer: the one other resident when there is exactly one.
  defp peer(members, owner) do
    case for(m <- members, m.kind == "resident", m.assignee != owner, do: m.assignee) do
      [one] -> one
      _none_or_many -> @unknown
    end
  end

  # The owner's Claude Code when the owner is a resident who has one
  # attached (§3, sunna#117): it runs on her memories. Otherwise nobody
  # yet; a witness-owned task names its builder in `roles`.
  defp claude_code(owner, builders) do
    case Rules.assignee_parse(owner) do
      {:ok, %Assignee{kind: :resident, id: id}} ->
        if id in builders, do: Rules.assignee_print(Rules.assignee_coder(id)), else: @unknown

      _other ->
        @unknown
    end
  end
end
