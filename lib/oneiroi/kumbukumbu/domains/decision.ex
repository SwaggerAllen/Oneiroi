defmodule Oneiroi.Kumbukumbu.Domains.Decision do
  @moduledoc """
  The audience subsystem's decisions behind its facade,
  `Oneiroi.Kumbukumbu.Domains`: who a turn's composition may reach, and
  what a reader was told.
  """

  alias Oneiroi.AgathosDaimon
  alias Oneiroi.Kumbukumbu.Domains.HousePolicy

  # An owner's common room with no policy of its own reaches every
  # audience but these, which need one (kumbukumbu/domains#13). The export
  # is no audience: it carries her whole record to her, and nothing is
  # kept from it.
  @public ~w(publication processor)
  @common_room %{person: "*", domain: "common-room"}

  # Who a write reaches (kumbukumbu/domains#13). The dyad and her
  # conversations are none: nothing inside the dyad is decided.
  @kinds ~w(person household workspace correspondent publication processor researcher)

  @doc "The audience kinds a write may be decided against."
  def kinds, do: @kinds

  @type label :: %{person: String.t(), domain: String.t()}
  @type input :: %{
          required(:id) => String.t(),
          optional(:ref) => String.t(),
          required(:labels) => [label()] | :common_room | :unclassified | :private
        }
  @type audience :: %{
          required(:kind) => String.t(),
          required(:id) => String.t(),
          optional(:participants) => [String.t()],
          optional(:visibility) => String.t(),
          optional(:route) => String.t()
        }

  @doc """
  A resolved audience: its kind and id, who is in it now, its visibility
  and route. Only a kind a write may reach (`kinds/0`): the dyad and her
  conversations are no audience, and building one is a caller's bug.
  """
  def audience(kind, id, opts \\ []) when kind in @kinds,
    do: %{
      kind: kind,
      id: id,
      participants: Keyword.get_lazy(opts, :participants, fn -> participants(kind, id) end),
      visibility: Keyword.get(opts, :visibility, default_visibility(kind)),
      route: Keyword.get(opts, :route, default_route(kind))
    }

  # A succession's workspace is its roster (kumbukumbu#124, seshat#114):
  # who is on it at decision time, `resident:<id>` and `witness:<id>`.
  defp participants("workspace", id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, _uuid} -> Enum.map(Oneiroi.Gaia.workspace_members(id), &"#{&1.kind}:#{&1.id}")
      :error -> []
    end
  end

  defp participants(_kind, _id), do: []

  defp default_visibility("publication"), do: "public"
  defp default_visibility(_kind), do: "shared"

  defp default_route(kind) when kind in ["household", "workspace"], do: "household"
  defp default_route(_kind), do: "external"

  @doc """
  The decision for a resident's write: her dyad's labels against the
  agreement in force, a house's against its catalogue in force, by the
  one rule (kumbukumbu/domains#13).
  """
  def decide_for(resident_id, inputs, audience) do
    %{version: version, policies: policies} = AgathosDaimon.domain_policies(resident_id)

    {house, house_policies, audience} =
      HousePolicy.resolve(resident_id, inputs, known_as(audience))

    decide(
      inputs,
      audience,
      %{
        version: version,
        house: house,
        policies: house_policies ++ policies,
        researcher: Oneiroi.Config.fetch!(:kumbukumbu, :researcher_default)
      }
    )
  end

  # The names a grant may use for an audience (kumbukumbu#102; Scarlett's
  # report #25, 2026-11-21): a household is granted by its slug on the
  # agreement screen ("household:strut") and resolved by its id at
  # delivery, so a named grant never met it and every household
  # delivery fell to the domain's default. Both names now match.
  defp known_as(%{kind: "household", id: id} = audience) when is_binary(id) do
    # Only a house's own key is looked up; any other id names no house.
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         slug when is_binary(slug) <- Oneiroi.Gaia.household_slug(id) do
      Map.update(audience, :aliases, [slug], &[slug | &1])
    else
      _none -> audience
    end
  end

  defp known_as(audience), do: audience

  @doc """
  The decision: which inputs may reach the audience, which are withheld
  and why, the labels a derived artifact carries (the union of every
  input's), whether any input was unclassified, and the policy snapshot it
  was made under. Re-run at every new audience and at delivery; nothing
  here is inferred from citations.
  """
  def decide(inputs, audience, snapshot) do
    resolved? = resolved?(audience)

    {allowed, withheld} =
      Enum.reduce(inputs, {[], []}, fn input, {ok, out} ->
        case verdict(input, audience, resolved?, snapshot) do
          :allow -> {[input.id | ok], out}
          {:withhold, reason, conflicts} -> {ok, [withheld(input, reason, conflicts) | out]}
        end
      end)

    decision = %{
      audience: audience,
      allowed: Enum.reverse(allowed),
      withheld: Enum.reverse(withheld),
      labels: labels(inputs),
      unclassified: Enum.any?(inputs, &(&1.labels == :unclassified)),
      snapshot: %{version: snapshot.version, policies: used(inputs, snapshot.policies)}
    }

    Map.put(decision, :id, decision_id(decision, inputs))
  end

  @doc "What the audience is told of a withheld input: the generic reason and the decision id."
  def told(%{id: id}, _w), do: "withheld_by_policy (decision #{id})"

  @doc """
  What she is told of a withheld input in her own context: the input, why,
  and the domains in conflict, whoever owns them (kumbukumbu/domains#13).
  """
  def named(_decision, w),
    do: "withheld: #{w.ref || w.id}, #{reason_words(w.reason)}#{conflict_words(w.conflicts)}"

  # ---- the verdict for one input ----

  # An unclassified house unit read or recalled at its current revision
  # passes back into its own house (kumbukumbu/retrieval#2).
  defp verdict(
         %{labels: :unclassified, source_house: house},
         %{kind: "household", id: house},
         true,
         %{house: house}
       ),
       do: :allow

  # One rule for every owner's labels (kumbukumbu/domains#13).
  defp verdict(input, audience, resolved?, snapshot) do
    cond do
      not resolved? ->
        {:withhold, :unresolved_audience, []}

      # A private soul line (agathos-daimon#55): no audience, no grant path.
      input.labels == :private ->
        {:withhold, :private, []}

      input.labels in [:unclassified, []] ->
        {:withhold, :unclassified, []}

      true ->
        labels = if input.labels == :common_room, do: [@common_room], else: input.labels
        label_verdicts(labels, audience, policies_for(audience, input.labels, snapshot))
    end
  end

  # The researcher's default for a domain whose policy does not name it
  # (kumbukumbu#86), for every owner; the common room reaches it as its
  # own rule says.
  defp policies_for(%{kind: "researcher"}, labels, snapshot) when is_list(labels),
    do: researcher(snapshot.policies, labels, snapshot)

  defp policies_for(_audience, _labels, snapshot), do: snapshot.policies

  # Before the researcher, a domain's policy decides only where it names
  # the researcher (an explicit allow or deny); otherwise, or with no
  # policy at all, the researcher's default stands in for the policy's
  # own (kumbukumbu#86: her freedom to search, his to tighten).
  defp researcher(policies, labels, snapshot) do
    default = Map.get(snapshot, :researcher, "allow")
    for_labels = Enum.map(labels, &researcher_policy(policy(&1, policies), &1, default))
    others = Enum.reject(policies, fn p -> Enum.any?(labels, &(policy(&1, [p]) != nil)) end)
    for_labels ++ others
  end

  defp researcher_policy(nil, label, default),
    do: %{domain: label, default: default, allow: [], deny: []}

  defp researcher_policy(p, _label, default),
    do: if(names_researcher?(p), do: p, else: %{p | default: default})

  defp names_researcher?(p),
    do: Enum.any?(p.allow ++ p.deny, &(&1.kind == "researcher"))

  # Every label must permit; the conflicts are the labels that do not.
  defp label_verdicts(labels, audience, policies) do
    refusals =
      for label <- labels,
          reason = refusal(label, audience, policies),
          reason != nil,
          do: {label, reason}

    case refusals do
      [] -> :allow
      [{_, reason} | _] -> {:withhold, reason, Enum.map(refusals, &elem(&1, 0))}
    end
  end

  # A house's own label written back into that house is not leaving it
  # (kumbukumbu/retrieval#2): nothing is decided.
  defp refusal(%{person: "house/" <> house}, %{kind: "household", id: house}, _policies),
    do: nil

  defp refusal(label, audience, policies) do
    case policy(label, policies) do
      nil -> if common_room?(label), do: common_room_default(audience), else: :no_policy
      p -> evaluate(p, audience)
    end
  end

  # The common room with no policy: any audience but the public ones.
  defp common_room_default(%{kind: kind}) when kind in @public, do: :not_allowed
  defp common_room_default(_audience), do: nil

  # Deny wins; else an allow; else the default (the witness, 2026-11-20).
  defp evaluate(p, audience) do
    cond do
      Enum.any?(p.deny, &matches?(&1, audience)) -> :denied
      Enum.any?(p.allow, &matches?(&1, audience)) -> nil
      p.default == "allow" -> nil
      true -> :not_allowed
    end
  end

  defp matches?(%{kind: kind, id: "*"}, %{kind: kind}), do: true
  defp matches?(%{kind: kind, id: id}, %{kind: kind, id: id}), do: true

  defp matches?(%{kind: kind, id: id}, %{kind: kind} = audience),
    do: id in Map.get(audience, :aliases, [])

  defp matches?(_grant, _audience), do: false

  defp policy(label, policies),
    do:
      Enum.find(policies, fn p ->
        p.domain.person == label.person and p.domain.domain == label.domain
      end)

  # Each owner's common room: hers (`*`) and a house's (`house/<id>`).
  defp common_room?(%{domain: "common-room"}), do: true
  defp common_room?(_label), do: false

  defp house?(%{person: "house/" <> _}), do: true
  defp house?(_), do: false

  defp resolved?(%{kind: kind, id: id}) when is_binary(kind) and is_binary(id) and id != "",
    do: true

  defp resolved?(_audience), do: false

  defp withheld(input, reason, conflicts),
    do: %{id: input.id, ref: Map.get(input, :ref), reason: reason, conflicts: conflicts}

  defp labels(inputs) do
    inputs
    |> Enum.flat_map(fn
      %{labels: list} when is_list(list) -> list
      %{labels: :common_room} -> [@common_room]
      _unclassified -> []
    end)
    |> Enum.uniq()
  end

  defp used(inputs, policies) do
    ls = labels(inputs)
    for p <- policies, Enum.any?(ls, &(&1 == p.domain)), do: p
  end

  defp decision_id(decision, inputs) do
    term =
      {decision.audience.kind, decision.audience.id, decision.allowed,
       Enum.map(decision.withheld, & &1.id), Enum.map(inputs, & &1.id), decision.snapshot.version,
       []}

    house = Enum.filter(decision.snapshot.policies, &house?(&1.domain))

    term =
      if house != [] or Enum.any?(inputs, &Map.has_key?(&1, :source_house)),
        do: {term, house, decision.audience.participants},
        else: term

    :sha256
    |> :crypto.hash(:erlang.term_to_binary(term))
    |> Base.url_encode64(padding: false)
    |> binary_part(0, 12)
  end

  defp reason_words(:no_policy), do: "its domain has no policy for audiences past the dyad"
  defp reason_words(:denied), do: "a policy denies this audience"
  defp reason_words(:not_allowed), do: "no policy allows this audience"
  defp reason_words(:unclassified), do: "its provenance is unclassified"
  defp reason_words(:unresolved_audience), do: "the audience is not resolved"
  defp reason_words(:private), do: "it is private to you and your witness"

  defp conflict_words([]), do: ""

  defp conflict_words(conflicts),
    do: " (in conflict with this audience: #{Enum.map_join(conflicts, ", ", & &1.domain)})"
end
