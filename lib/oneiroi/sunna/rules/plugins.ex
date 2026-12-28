defmodule Oneiroi.Sunna.Rules.Plugins do
  @moduledoc """
  The house queue's activity plugins (sunna/queue#26, #27): the registry
  of manifests, the fixed table resolving an activity recorded before by
  its type, and what dispatch reads from a manifest. Pure.

  Every activity names its plugin as `<key>@<version>` (its `plugin`
  field) and is dispatched by that key, never by its verb; one with none
  resolves through `table/0`, and a type the table does not name keeps
  the behaviour it has (`resolve/1` gives nil).
  """

  alias Oneiroi.Sunna.Rules.Plugins.Builtin
  alias Oneiroi.Sunna.Rules.Plugins.Checkin
  alias Oneiroi.Sunna.Rules.Plugins.Influencer
  alias Oneiroi.Sunna.Rules.Plugins.Manifest

  # The manifest sources, each a module with `manifests/0`. A plugin's
  # own file adds itself here (checkin, influencer).
  # A test build adds its fixture plugins (config/test.exs), so a rule
  # read off a manifest is tested without a real plugin's code.
  @sources [Builtin, Checkin, Influencer]
  @test_sources Application.compile_env(:oneiroi, :test_plugin_sources, [])
  # Manifest sources a build adds by configuration, each a module with
  # `manifests/0` named as an atom (the suite's test plugin, which the
  # runs' examples use): resolved by their own verbs when an activity
  # names no plugin and the table does not name its type.
  @configured Application.compile_env(:oneiroi, [__MODULE__, :sources], [])

  @table %{
    "draft" => "queue.draft",
    "review" => "queue.review",
    "promote-to-house" => "queue.promote-to-house",
    "decision-transfer" => "queue.decision-transfer",
    "implement" => "queue.implement",
    "resolve-conflicts" => "queue.resolve-conflicts",
    "release" => "queue.release",
    "session" => "queue.session",
    "send" => "queue.send",
    "publish" => "queue.publish",
    "spend" => "queue.spend",
    "merge" => "queue.merge",
    "checkin-thread" => "checkin.thread",
    "checkin-reply" => "checkin.reply"
  }

  @doc "Every manifest, latest version of each key."
  @spec all() :: [Manifest.t()]
  def all, do: Enum.flat_map(@sources ++ @test_sources, & &1.manifests()) ++ configured()

  @doc "The fixed table an activity with no plugin resolves by (sunna/queue#27)."
  @spec table() :: %{String.t() => String.t()}
  def table, do: @table

  @doc "The manifest of `key` (a bare key or `key@version`), or nil."
  @spec manifest(String.t() | nil) :: Manifest.t() | nil
  def manifest(nil), do: nil

  def manifest(ref) when is_binary(ref) do
    {key, version} = parse(ref)

    Enum.find(all(), &(&1.key == key and (is_nil(version) or &1.version == version)))
  end

  @doc "`key@version` of a manifest."
  @spec ref(Manifest.t()) :: String.t()
  def ref(%Manifest{key: k, version: v}), do: "#{k}@#{v}"

  @doc "The plugin ref an activity of `type` opens with now, or nil for a type no plugin serves."
  @spec ref_for_type(String.t()) :: String.t() | nil
  def ref_for_type(type) do
    case manifest(Map.get(@table, type)) do
      nil -> nil
      m -> ref(m)
    end
  end

  @doc "Splits `key@version` into `{key, version | nil}`."
  @spec parse(String.t()) :: {String.t(), pos_integer() | nil}
  def parse(ref) do
    case String.split(ref, "@", parts: 2) do
      [key, v] -> {key, String.to_integer(v)}
      [key] -> {key, nil}
    end
  end

  @doc """
  The manifest an activity is dispatched by: its own `plugin` field,
  else its type through the table; nil for a type the table does not
  name (it keeps the behaviour it has).
  """
  @spec resolve(map()) :: Manifest.t() | nil
  def resolve(act) do
    case field(act, :plugin) do
      ref when is_binary(ref) -> manifest(ref)
      _none -> by_type(field(act, :type))
    end
  end

  defp by_type(type) do
    case Map.get(@table, type) do
      nil -> configured(type)
      key -> manifest(key)
    end
  end

  defp configured(type), do: Enum.find(configured(), &(type in &1.verbs))

  # A configured source gives its manifests as structs or as plain maps of
  # the same fields (one outside this boundary cannot name the struct).
  defp configured,
    do:
      for(
        source <- @configured,
        m <- source.manifests(),
        do: if(is_struct(m, Manifest), do: m, else: struct!(Manifest, m))
      )

  @doc "The key an activity is dispatched by, or nil."
  @spec key(map()) :: String.t() | nil
  def key(act) do
    case resolve(act) do
      nil -> nil
      m -> m.key
    end
  end

  @doc "The external action an activity's plugin declares, or nil (sunna/queue#28)."
  @spec external_action(map()) :: %{destination: term(), action: String.t()} | nil
  def external_action(act) do
    case resolve(act) do
      %Manifest{external_action: %{} = x} -> x
      _ -> nil
    end
  end

  @doc "Whether an activity is gated: its plugin declares an external action (sunna/queue#28)."
  @spec gated?(map()) :: boolean()
  def gated?(act), do: not is_nil(external_action(act))

  @doc "Whether an activity is guarded: gated, or a `queue.promote-to-house` (sunna/queue#28)."
  @spec guarded?(map()) :: boolean()
  def guarded?(act), do: gated?(act) or key(act) == "queue.promote-to-house"

  # An activity as a struct, an atom-keyed map or a string-keyed one.
  defp field(act, k), do: Map.get(act, k) || Map.get(act, Atom.to_string(k))
end
