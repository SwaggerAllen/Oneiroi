defmodule Oneiroi.AgathosDaimon.CoderSettings do
  @moduledoc """
  Her coder's settings, one set per runtime (sunna#222): the mode,
  `auto` or `ask`, `auto` unless set and one setting for both roles; the
  model for the primary and the model for a secondary, nil for the
  runtime's own default; and, for Codex alone, the network in its
  sandbox, on unless set. Pure: the aggregate checks a set with it and
  the reads fill the defaults in with it.

  A model is a name the runtime takes (`opus`, `gpt-5.5-codex`); the
  platform cannot list what a runtime offers, so it checks the shape and
  the runtime refuses a name it does not know at the start.

  The fallbacks a read carries are the kit's own records of the starts
  that could not read the platform: each its id, when (the machine's
  clock, as written), the command, the runtime, what it used and why,
  and the mode it fell back to.
  """

  alias Oneiroi.AgathosDaimon.CoderNames

  @permissions ~w(auto ask)
  @commands ~w(launcher delegate)
  @used ~w(cache defaults)
  @reasons ~w(unreachable refused malformed)
  @model ~r/\A[A-Za-z0-9][A-Za-z0-9._:\/\[\]-]{0,99}\z/
  @fallback_id ~r/\A[0-9A-Za-z-]{8,64}\z/
  @most_fallbacks 50

  @doc "The runtimes whose card carries a network setting."
  @spec network_runtimes() :: [String.t()]
  def network_runtimes, do: ["codex"]

  @doc "A runtime's settings as never set."
  @spec defaults(String.t()) :: map()
  def defaults(runtime),
    do: %{
      permissions: "auto",
      primary_model: nil,
      secondary_model: nil,
      network: if(runtime in network_runtimes(), do: true)
    }

  @doc """
  A set her witness gives, made whole: `{:ok, settings}` or
  `{:error, field, words}`, the first bad field named.
  """
  @spec check(String.t() | nil, map()) :: {:ok, map()} | {:error, atom(), String.t()}
  def check(runtime, attrs) do
    network? = runtime in network_runtimes()

    with :ok <- runtime_ok(runtime),
         {:ok, permissions} <- permissions(field(attrs, :permissions)),
         {:ok, primary} <- model(:primary_model, field(attrs, :primary_model)),
         {:ok, secondary} <- model(:secondary_model, field(attrs, :secondary_model)),
         {:ok, network} <- network(network?, field(attrs, :network)) do
      {:ok,
       %{
         permissions: permissions,
         primary_model: primary,
         secondary_model: secondary,
         network: network
       }}
    end
  end

  @doc "A read's command and runtime, checked: `:ok` or `{:error, field, words}`."
  @spec check_read(term(), term()) :: :ok | {:error, atom(), String.t()}
  def check_read(command, runtime) do
    cond do
      command not in @commands ->
        {:error, :command, "the command is launcher or delegate"}

      runtime not in CoderNames.runtimes() ->
        {:error, :runtime,
         "the runtime is one the platform knows: #{Enum.join(CoderNames.runtimes(), ", ")}"}

      true ->
        :ok
    end
  end

  @doc """
  The fallback records a read carries: `{kept, acknowledged}`, the
  well-formed ones (string keys) and the ids of every record taken, a
  malformed one among them, so a record the platform cannot keep is
  still answered and never sent for ever; at most #{@most_fallbacks} a
  read, the rest waiting for the next.
  """
  @spec take_fallbacks(term()) :: {[map()], [String.t()]}
  def take_fallbacks(list) when is_list(list) do
    taken = Enum.take(list, @most_fallbacks)
    kept = taken |> Enum.map(&fallback/1) |> Enum.reject(&is_nil/1) |> Enum.uniq_by(& &1["id"])
    ids = for %{} = f <- taken, id = f["id"] || f[:id], is_binary(id), uniq: true, do: id
    {kept, ids}
  end

  def take_fallbacks(_other), do: {[], []}

  @doc "The fallbacks an event may carry, checked: `{:ok, records}` or `{:error, :fallbacks, words}`."
  @spec check_fallbacks(term()) :: {:ok, [map()]} | {:error, atom(), String.t()}
  def check_fallbacks(nil), do: {:ok, []}

  def check_fallbacks(list) when is_list(list) and length(list) <= @most_fallbacks do
    if Enum.all?(list, &(is_map(&1) and fallback(&1) == &1)),
      do: {:ok, list},
      else: {:error, :fallbacks, "each fallback is a record as take_fallbacks/1 keeps it"}
  end

  def check_fallbacks(_other),
    do: {:error, :fallbacks, "the fallbacks are a list of at most #{@most_fallbacks} records"}

  defp fallback(%{} = f) do
    r = Map.new(f, fn {k, v} -> {to_string(k), v} end)

    with id when is_binary(id) <- r["id"],
         true <- Regex.match?(@fallback_id, id),
         {:ok, _at, _offset} <- DateTime.from_iso8601(to_string(r["at"])),
         true <- r["command"] in @commands,
         true <- r["runtime"] in CoderNames.runtimes(),
         true <- r["used"] in @used,
         true <- r["reason"] in @reasons,
         true <- r["mode"] in [nil | @permissions] do
      Map.take(r, ~w(id at command runtime used reason mode))
    else
      _bad -> nil
    end
  end

  defp fallback(_other), do: nil

  defp runtime_ok(runtime) do
    if runtime in CoderNames.runtimes(),
      do: :ok,
      else:
        {:error, :runtime,
         "the runtime is one the platform knows: #{Enum.join(CoderNames.runtimes(), ", ")}"}
  end

  # A set is the whole set: a missing mode is refused, never taken as
  # Auto, so a save that dropped it cannot turn Ask me off.
  defp permissions(p) when p in @permissions, do: {:ok, p}

  defp permissions(nil),
    do: {:error, :permissions, "permissions is missing: a set names auto or ask"}

  defp permissions(_p), do: {:error, :permissions, "permissions is auto or ask"}

  defp model(_name, nil), do: {:ok, nil}
  defp model(_name, ""), do: {:ok, nil}

  defp model(name, m) when is_binary(m) do
    if Regex.match?(@model, m),
      do: {:ok, m},
      else:
        {:error, name,
         "#{name} is a model's name (letters, digits and . _ : / [ ] -), or none for the runtime's own default"}
  end

  defp model(name, _m), do: {:error, name, "#{name} is a model's name, or none"}

  defp network(false, nil), do: {:ok, nil}

  defp network(false, _given),
    do: {:error, :network, "the network setting is Codex's alone; leave it null for this runtime"}

  defp network(true, nil), do: {:ok, true}
  defp network(true, given) when is_boolean(given), do: {:ok, given}
  defp network(true, _given), do: {:error, :network, "network is true or false"}

  defp field(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))
end
