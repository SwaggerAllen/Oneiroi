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
  @sources [Builtin, Checkin, Influencer]
  # Manifest sources a build adds by configuration (`config/test.exs`:
  # the suite's fixture plugins), each a module with `manifests/0` named
  # as an atom, so a rule read off a manifest is tested without a real
  # plugin's code and the rules name nothing above them. Production
  # names none. An activity naming no plugin, of a type the table does
  # not name, resolves by a configured manifest's own verbs.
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
  def all, do: Enum.flat_map(@sources, & &1.manifests()) ++ configured()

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
  @spec parse(String.t()) :: {String.t(), integer() | nil}
  def parse(ref) do
    case String.split(ref, "@", parts: 2) do
      [key, v] -> {key, version(v)}
      [key] -> {key, nil}
    end
  end

  defp version(v) do
    case Integer.parse(v) do
      {n, ""} when n > 0 -> n
      _ -> -1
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

  @doc """
  The key of the review plugin that alone guards an activity, as its
  plugin declares (sunna/queue#28, xenia#29), or nil.
  """
  @spec guarded_by(map()) :: String.t() | nil
  def guarded_by(act) do
    case resolve(act) do
      %Manifest{guarded_by: key} when is_binary(key) -> key
      _ -> nil
    end
  end

  @doc "Whether an activity is guarded: gated, or a `queue.promote-to-house` (sunna/queue#28)."
  @spec guarded?(map()) :: boolean()
  def guarded?(act), do: gated?(act) or key(act) == "queue.promote-to-house"

  @doc """
  The ref a new activity records (sunna/queue#26, #27): the latest
  version of the key `ref` names (a key or `key@version`: a template
  step's recorded ref opens at the version current when the task opens),
  else the plugin its type opens with; nil for a type no plugin serves.
  """
  @spec current_ref(String.t() | nil, String.t() | nil) :: String.t() | nil
  def current_ref(ref, _type) when is_binary(ref) do
    {key, _version} = parse(ref)

    case latest(key) do
      nil -> ref
      m -> ref(m)
    end
  end

  def current_ref(_none, type) when is_binary(type), do: ref_for_type(type)
  def current_ref(_none, _type), do: nil

  @doc "The latest manifest of a key, or nil."
  @spec latest(String.t()) :: Manifest.t() | nil
  def latest(key) do
    all() |> Enum.filter(&(&1.key == key)) |> Enum.max_by(& &1.version, fn -> nil end)
  end

  @doc """
  Why a ref may not name an activity of `type`, in words, or nil: a
  plugin no manifest has, or one that does not serve the type's verb
  (sunna/queue#27).
  """
  @spec ref_fault(String.t() | nil, String.t() | nil) :: String.t() | nil
  def ref_fault(nil, _type), do: nil

  def ref_fault(ref, type) do
    case manifest(ref) do
      nil ->
        "no activity plugin is #{ref}"

      m ->
        if type in m.verbs,
          do: nil,
          else: "#{ref} serves #{Enum.join(m.verbs, ", ")}, not #{type}"
    end
  end

  @doc "The enable unit of a key or ref (`queue`, `checkin`, `influencer`), or nil."
  @spec unit(String.t()) :: String.t() | nil
  def unit(ref) do
    case manifest(ref) do
      nil -> nil
      m -> m.plugin
    end
  end

  @doc """
  The name of a unit's enable ask that binds its tasks to one resident
  (xenia#26), a string, or nil when its enable binds none.
  """
  @spec binding_ask(String.t()) :: String.t() | nil
  def binding_ask(unit) do
    Enum.find_value(of_unit(unit), fn m ->
      Enum.find_value(m.enable, &(&1.kind == :resident && to_string(&1.name)))
    end)
  end

  @doc """
  Whether a unit's enable must name the resident its tasks are bound to
  (xenia#26): its binding ask is `required`. One that is not binds
  only when the enable names her.
  """
  @spec binding_required?(String.t()) :: boolean()
  def binding_required?(unit) do
    Enum.any?(of_unit(unit), fn m ->
      Enum.any?(m.enable, &(&1.kind == :resident and Map.get(&1, :required) == true))
    end)
  end

  @doc """
  The resident (an assignee, `resident:<id>`) an enable's `asks` bind
  a unit's tasks to (xenia#26), or nil when it binds none.
  """
  @spec bound_resident(String.t(), map() | nil) :: String.t() | nil
  def bound_resident(unit, asks) when is_map(asks) do
    case binding_ask(unit) do
      nil -> nil
      name -> Enum.find_value(asks, fn {k, v} -> to_string(k) == name && is_binary(v) && v end)
    end
  end

  def bound_resident(_unit, _asks), do: nil

  @doc "The enable units no household turns off (sunna/queue#34): the queue's own and the check-ins'."
  @spec builtin_units() :: [String.t()]
  def builtin_units, do: ~w(queue checkin)

  @doc "Whether an enable unit is built in (sunna/queue#34)."
  @spec builtin?(String.t()) :: boolean()
  def builtin?(unit), do: unit in builtin_units()

  @doc "The manifests of an enable unit, latest version of each key."
  @spec of_unit(String.t()) :: [Manifest.t()]
  def of_unit(unit), do: Enum.filter(all(), &(&1.plugin == unit))

  @doc "Every enable unit the registry knows, in order."
  @spec units() :: [String.t()]
  def units, do: all() |> Enum.map(& &1.plugin) |> Enum.uniq()

  @doc """
  An activity's eligible holders (sunna/queue#26), or nil when its type
  names no plugin (it keeps the behaviour it has).
  """
  @spec holders(map()) :: [atom()] | nil
  def holders(act) do
    case resolve(act) do
      nil -> nil
      m -> m.holders
    end
  end

  @doc "Whether only a resident's coder may hold an activity (sunna#117, #198)."
  @spec coder_only?(map()) :: boolean()
  def coder_only?(act), do: holders(act) == [:coder]

  @doc """
  Whether a holder of `kind` (an `Assignee` kind) may hold an activity
  by its manifest's holders: always for a type no plugin serves, and for
  nobody yet.
  """
  @spec holder_kind_ok?(map(), atom()) :: boolean()
  def holder_kind_ok?(_act, :unknown), do: true

  def holder_kind_ok?(act, kind) do
    case holders(act) do
      nil -> true
      holders -> kind in holders
    end
  end

  @doc "Who may hold an activity, in words, for a refusal (sunna/queue#26): `influencer.pass is held by a resident`."
  @spec holder_words(map()) :: String.t()
  def holder_words(act) do
    case resolve(act) do
      nil ->
        "any member"

      m ->
        "#{m.key} is held by " <>
          case {m.holders, m.run} do
            {[], _run} ->
              "the platform alone, which fills its holder itself"

            # Named for a member in a template, then held by the platform
            # from its task's opening, its run being the platform's.
            {hs, %{turns_to: :platform}} ->
              "the platform from its task's opening, a template naming " <>
                (hs |> Enum.map(&holder_word/1) |> words_or()) <> " for it"

            {hs, _run} ->
              hs |> Enum.map(&holder_word/1) |> words_or()
          end
    end
  end

  defp holder_word(:resident), do: "a resident"
  defp holder_word(:witness), do: "a witness"
  defp holder_word(:coder), do: "a resident's coder"
  defp holder_word(:reader), do: "her reader"
  defp holder_word(:platform), do: "the platform"

  defp words_or([one]), do: one
  defp words_or(many), do: Enum.join(Enum.drop(many, -1), ", ") <> " or " <> List.last(many)

  @doc """
  What an activity's finish requires (sunna/queue#26): `:finish`,
  `:decision` (a review, decided), `:platform` (a release, settled by
  the platform), `:promotion` or `:approved_pin`; `:finish` for a type
  no plugin serves.
  """
  @spec close(map()) :: atom()
  def close(act) do
    case resolve(act) do
      nil -> :finish
      m -> m.close
    end
  end

  @doc "The action a review in front of an activity must name: its plugin's external action, else its type (sunna/queue#28)."
  @spec action(map()) :: String.t() | nil
  def action(act) do
    case external_action(act) do
      %{action: a} -> a
      _ -> field(act, :type)
    end
  end

  @doc "An activity's plugin's declared settings (sunna/queue#36), `[]` for none or no plugin."
  @spec settings(map()) :: [map()]
  def settings(act) do
    case resolve(act) do
      nil -> []
      m -> m.settings
    end
  end

  @doc "The coder slot class an activity counts against (sunna#215): its manifest's, else code."
  @spec slot_class(map()) :: :code | :docs
  def slot_class(act) do
    case resolve(act) do
      %Manifest{slot_class: c} when c in [:code, :docs] -> c
      _ -> :code
    end
  end

  # An activity as a struct, an atom-keyed map or a string-keyed one.
  defp field(act, k), do: Map.get(act, k) || Map.get(act, Atom.to_string(k))
end
