defmodule Oneiroi.Sunna.QueueTemplates do
  @moduledoc """
  The house queue's templates (sunna#80, §7): the starters the platform
  ships, a starter's roles made the house's members as it is defined
  (sunna#93), and a template made a task's layers as it opens: each role
  made a member (author the task's owner, witness the household's first
  witness, peer the one other resident, builder the owner's Claude Code,
  unknown as written), each artifact slot made the citation given or
  left as `slot:<name>` until it is filled.
  """

  alias Oneiroi.Sunna.Assignee
  alias Oneiroi.Sunna.Error
  alias Oneiroi.Sunna.Queue
  alias Oneiroi.Sunna.QueueReads

  # Nobody yet: a role no member answers.
  @unknown Assignee.print(Assignee.unknown())

  # ---- the starter templates (§7) ----

  @doc """
  The templates the platform ships as starting points, by name. None is
  in a household's queue until a member defines it there (the cutover's
  first act, §6.2); `define_template/5` with `from:` copies one.
  """
  def starters do
    %{
      "doc-to-pr" => %{
        title: "A design, reviewed, built",
        layers: [
          [%{name: "Draft the design", type: "draft", role: "author", artifact: "design"}],
          [
            %{
              name: "Witness review",
              type: "review",
              role: "witness",
              artifact: "design",
              destination: "house",
              action: "promote-to-house",
              throwback: "1.1"
            }
          ],
          [
            %{
              name: "Share with the house",
              type: "promote-to-house",
              role: "author",
              artifact: "design",
              destination: "house",
              optional: true
            }
          ],
          [
            %{
              name: "Peer review",
              type: "review",
              role: "peer",
              artifact: "design",
              throwback: "1.1"
            }
          ],
          [%{name: "Build it", type: "implement", role: "builder", artifact: "design"}],
          [
            %{
              name: "PR review",
              type: "review",
              role: "witness",
              artifact: "pr",
              destination: "main",
              action: "merge",
              throwback: "5.1"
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
      case Assignee.parse(roles["author"]) do
        {:ok, %Assignee{kind: :resident, id: id}} ->
          Map.put_new(roles, "builder", Assignee.print(Assignee.claude_code(id)))

        _other ->
          roles
      end

    Enum.map(layers, fn layer -> Enum.map(layer, &held(&1, roles)) end)
  end

  def holders(layers, _roles), do: layers

  defp held(spec, roles) do
    case roles[to_string(Queue.get(spec, :role))] do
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
        case QueueReads.template(household_id, name) do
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

  # Roles made members and slots made citations (§7).
  defp resolve(household_id, layers, owner, roles, slots) do
    members = QueueReads.members(household_id)

    defaults = %{
      "author" => owner,
      "witness" => first(members, "witness"),
      "peer" => peer(members, owner),
      "builder" => claude_code(owner, QueueReads.builders(household_id)),
      "unknown" => @unknown
    }

    roles = Map.merge(defaults, Map.new(roles, fn {k, v} -> {to_string(k), v} end))
    slots = Map.new(slots, fn {k, v} -> {to_string(k), v} end)

    for layer <- layers do
      for spec <- layer do
        slot = Queue.get(spec, :artifact)

        %{
          name: Queue.get(spec, :name),
          slot: slot,
          type: Queue.get(spec, :type),
          # A holder the template names is the holder (sunna#93).
          assignee: Queue.get(spec, :assignee) || roles[Queue.get(spec, :role)] || @unknown,
          artifact: slot && (slots[slot] || "slot:#{slot}"),
          destination: Queue.get(spec, :destination),
          action: Queue.get(spec, :action),
          optional: Queue.get(spec, :optional) == true,
          throwback: Queue.get(spec, :throwback)
        }
      end
    end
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
    case Assignee.parse(owner) do
      {:ok, %Assignee{kind: :resident, id: id}} ->
        if id in builders, do: Assignee.print(Assignee.claude_code(id)), else: @unknown

      _other ->
        @unknown
    end
  end
end
