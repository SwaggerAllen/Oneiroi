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
      },
      # Influencer's day (xenia#26): the pass held by the resident the
      # opener or the schedule names, the witness's review in front of
      # the delivery, naming its destination and action (sunna/queue#28),
      # and the delivery, the reader sending as the witness's hands.
      "influencer-day" => %{
        title: "A day of presence on Substack",
        layers: [
          [
            %{
              name: "The day's pass",
              type: "influencer-pass",
              plugin: "influencer.pass",
              role: "resident",
              artifact: "day"
            }
          ],
          [
            %{
              name: "His decisions",
              type: "review",
              plugin: "influencer.review",
              role: "witness",
              artifact: "day",
              destination: "substack",
              action: "send"
            }
          ],
          [
            %{
              name: "Send what he approved",
              type: "influencer-deliver",
              plugin: "influencer.deliver",
              role: "witness",
              artifact: "day",
              destination: "substack"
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
            |> resolve(t.layers["layers"], owner, attrs)
            |> then(&{:ok, &1})
        end

      _neither ->
        {:error, Error.new(:sunna_queue_invalid, :sunna_queue_task_no_layers)}
    end
  end

  @doc """
  A template's layers made a task's (§7): roles made members and slots
  made citations; a step held by each resident made one step for each
  resident (`attrs[:residents]`, a schedule's recipients, else every
  resident member now), a layer that would hold none left out
  (sunna/queue#36); each step's settings its template's with the
  opener's (or the schedule's) over them. `layers_for/3` calls it with
  the opener's attrs; a schedule (sunna/checkins#4) with the layers it
  holds already and its `opened_by`.
  """
  def resolve(household_id, layers, owner, attrs) do
    members = Reads.members(household_id)
    scheduled = is_map(attrs[:opened_by])

    defaults = %{
      # A task a schedule opens is the first witness's, its author; a role
      # resolved from its owner (the builder, her Claude Code) resolves to
      # nobody until the schedule names it (sunna/queue#36, A58).
      "author" => owner,
      "witness" => first(members, "witness"),
      "peer" => peer(members, owner),
      "builder" =>
        if(scheduled, do: @unknown, else: claude_code(owner, Reads.builders(household_id))),
      "unknown" => @unknown,
      # An open role the opener or the schedule fills (sunna/queue#36).
      "resident" => @unknown
    }

    roles = Map.merge(defaults, Map.new(attrs[:roles] || %{}, fn {k, v} -> {to_string(k), v} end))
    slots = Map.new(attrs[:slots] || %{}, fn {k, v} -> {to_string(k), v} end)
    given = Map.new(attrs[:settings] || %{}, fn {k, v} -> {to_string(k), v} end)

    residents =
      attrs[:residents] || for(m <- members, to_string(m.kind) == "resident", do: m.assignee)

    layers
    |> Enum.with_index(1)
    |> Enum.map(fn {layer, i} ->
      layer
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {spec, j} ->
        holders(spec, roles, residents)
        |> Enum.map(&step(spec, &1, slots, settings(spec, "#{i}.#{j}", &1, given)))
        |> Enum.map(&Map.put(&1, :position, "#{i}.#{j}"))
      end)
    end)
    |> renumber_throwbacks()
  end

  # Who holds a template step as a task opens: each resident's own step,
  # or its one holder.
  defp holders(spec, roles, residents) do
    case {Household.get(spec, :assignee), Household.get(spec, :role)} do
      {nil, "each-resident"} -> residents
      {nil, role} -> [roles[role] || @unknown]
      {named, _role} -> [named]
    end
  end

  # A step's settings (sunna/queue#36): the template's, then what the
  # opener or the schedule gave for its position, and for a step held by
  # each resident, for her (`<position>/<assignee>`), later winning.
  defp settings(spec, position, assignee, given) do
    template = Household.get(spec, :settings) || %{}

    each =
      case Household.get(template, :each) do
        %{} = per -> Map.get(per, assignee) || %{}
        _none -> %{}
      end

    merged =
      [
        Map.drop(template, [:each, "each"]),
        each,
        given[position] || %{},
        given["#{position}/#{assignee}"] || %{}
      ]
      |> Enum.reduce(%{}, fn m, acc ->
        Map.merge(acc, Map.new(m, fn {k, v} -> {to_string(k), v} end))
      end)

    if merged == %{}, do: nil, else: merged
  end

  # The template's positions made the task's (`"2.1"`, its throwbacks'
  # grammar): each step held by each resident takes as many places as
  # residents, and a layer left with none drops out, so a throwback is
  # read again onto the step it named (its first, for each resident's),
  # or nobody when that step opened none.
  defp renumber_throwbacks(layers) do
    layers = Enum.reject(layers, &(&1 == []))

    places =
      for {layer, i} <- Enum.with_index(layers, 1),
          {spec, j} <- Enum.with_index(layer, 1),
          reduce: %{} do
        acc -> Map.put_new(acc, spec.position, "#{i}.#{j}")
      end

    Enum.map(layers, fn layer ->
      for spec <- layer do
        back = spec.throwback && Map.get(places, spec.throwback)
        spec |> Map.delete(:position) |> Map.put(:throwback, back)
      end
    end)
  end

  defp step(spec, assignee, slots, settings) do
    slot = Household.get(spec, :artifact)

    %{
      name: Household.get(spec, :name),
      slot: slot,
      type: Household.get(spec, :type),
      plugin: Household.get(spec, :plugin),
      # A holder the template names is the holder (sunna#93).
      assignee: assignee,
      artifact: slot && (slots[slot] || "slot:#{slot}"),
      destination: Household.get(spec, :destination),
      surface_additions: Household.get(spec, :surface_additions) || [],
      action: Household.get(spec, :action),
      optional: Household.get(spec, :optional) == true,
      throwback: Household.get(spec, :throwback),
      settings: settings
    }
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
