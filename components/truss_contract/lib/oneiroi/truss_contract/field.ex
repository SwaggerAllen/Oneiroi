defmodule Oneiroi.TrussContract.Field do
  @moduledoc """
  The value types a message field can hold, and the one check per type
  (systems/truss.md #4: any field out of its type is malformed). A
  check takes the decoded JSON value and answers `{:ok, value}` or
  `{:error, reason}`; `encode/2` turns the struct's value back into
  JSON terms.

  Types:
  - `:uuid` a lowercase UUID v4; `:hex32` 32 lowercase hex characters
    (a lease or a nonce); `:sha256` 64 lowercase hex characters (a
    SHA-256, as a hook's tool input hash); `:key` the platform's session
    key or turn ref
  - `{:string, max}` a printable string of at most `max` bytes
  - `:slug` a coder's slug; `:runtime` a runtime's name; `:coder` the
    assignee `coder:<uuid>`
  - `{:enum, words}` one of the words
  - `{:int, min, max}` an integer in range; `:bool`
  - `{:list, type, max}` at most `max` elements, each of `type`
  - `{:struct, module}` a nested object read by `module.from_map/1`
    (a message module, or `Oneiroi.TrussContract.Subject` for exactly
    one of the two subject shapes)
  - `{:null, type}` the type or `null` (an absent key reads as `null`)
  """

  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/
  @hex32 ~r/\A[0-9a-f]{32}\z/
  @sha256 ~r/\A[0-9a-f]{64}\z/
  @key ~r/\A[A-Za-z0-9_-]{1,128}\z/
  @slug ~r/\A[a-z][a-z0-9-]{1,39}\z/
  @runtime ~r/\A[a-z][a-z0-9-]{1,31}\z/
  @coder ~r/\Acoder:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  @type t ::
          :uuid
          | :hex32
          | :sha256
          | :key
          | :bool
          | :slug
          | :runtime
          | :coder
          | {:string, pos_integer()}
          | {:enum, [String.t()]}
          | {:int, integer(), integer()}
          | {:list, t(), pos_integer()}
          | {:struct, module()}
          | {:null, t()}

  @doc "Whether `value` is a lowercase UUID v4 (an id on the wire)."
  @spec uuid?(term()) :: boolean()
  def uuid?(value), do: is_binary(value) and Regex.match?(@uuid, value)

  @doc "Whether `value` is 32 lowercase hex characters (a lease or a nonce)."
  @spec hex32?(term()) :: boolean()
  def hex32?(value), do: is_binary(value) and Regex.match?(@hex32, value)

  @doc "Checks a decoded JSON value against a field type."
  @spec check(t(), term()) :: {:ok, term()} | {:error, String.t()}
  def check({:null, _type}, nil), do: {:ok, nil}
  def check({:null, type}, value), do: check(type, value)
  def check(_type, nil), do: {:error, "is null"}

  def check(:uuid, value), do: by_regex(@uuid, value, 36, "is not a lowercase UUID v4")
  def check(:hex32, value), do: by_regex(@hex32, value, 32, "is not 32 lowercase hex characters")

  def check(:sha256, value),
    do: by_regex(@sha256, value, 64, "is not 64 lowercase hex characters")

  def check(:key, value), do: by_regex(@key, value, 128, "is not a session key")
  def check(:slug, value), do: by_regex(@slug, value, 40, "is not a slug")
  def check(:runtime, value), do: by_regex(@runtime, value, 32, "is not a runtime name")
  def check(:coder, value), do: by_regex(@coder, value, 42, "is not coder:<uuid>")

  def check({:string, max}, value) when is_binary(value) do
    cond do
      byte_size(value) > max -> {:error, "is longer than #{max} bytes"}
      not String.printable?(value) -> {:error, "is not printable text"}
      true -> {:ok, value}
    end
  end

  def check({:string, _max}, _value), do: {:error, "is not a string"}

  def check({:enum, words}, value) when is_binary(value) do
    if value in words, do: {:ok, value}, else: {:error, "is not one of #{Enum.join(words, "|")}"}
  end

  def check({:enum, _words}, _value), do: {:error, "is not a string"}

  def check({:int, min, max}, value) when is_integer(value) and value >= min and value <= max,
    do: {:ok, value}

  def check({:int, min, max}, _value), do: {:error, "is not an integer in #{min}..#{max}"}

  def check(:bool, value) when is_boolean(value), do: {:ok, value}
  def check(:bool, _value), do: {:error, "is not a boolean"}

  def check({:list, _type, max}, value) when is_list(value) and length(value) > max,
    do: {:error, "has more than #{max} entries"}

  def check({:list, type, _max}, value) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {element, index}, {:ok, acc} ->
      case check(type, element) do
        {:ok, checked} -> {:cont, {:ok, [checked | acc]}}
        {:error, reason} -> {:halt, {:error, "[#{index}] #{reason}"}}
      end
    end)
    |> reversed()
  end

  def check({:list, _type, _max}, _value), do: {:error, "is not a list"}

  def check({:struct, module}, value) when is_map(value), do: module.from_map(value)
  def check({:struct, _module}, _value), do: {:error, "is not an object"}

  @doc """
  Reads a JSON object into `module`'s struct by its `fields/0`, refusing
  an unknown key, a missing required key and a value out of its type. A
  `{:null, _}` field may be absent and reads as nil. The `"type"` key is
  the frame's kind, read by the caller, and is ignored here.
  """
  @spec object(module(), map()) :: {:ok, struct()} | {:error, String.t()}
  def object(module, map) do
    fields = module.fields()
    names = Enum.map(fields, fn {name, _} -> Atom.to_string(name) end)

    case Map.keys(Map.delete(map, "type")) -- names do
      [] -> fields_of(module, fields, map)
      [unknown | _] -> {:error, "unknown field #{inspect(unknown)}"}
    end
  end

  @doc "Writes `module`'s struct as a JSON object: its type, every field, nils as null."
  @spec to_object(module(), struct()) :: map()
  def to_object(module, struct) do
    base = if type = module.type(), do: %{"type" => type}, else: %{}

    Enum.reduce(module.fields(), base, fn {name, field_type}, acc ->
      Map.put(acc, Atom.to_string(name), encode(field_type, Map.fetch!(struct, name)))
    end)
  end

  defp fields_of(module, fields, map) do
    Enum.reduce_while(fields, {:ok, struct(module)}, fn {name, type}, {:ok, acc} ->
      case field(name, type, map) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, name, value)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp field(name, type, map) do
    key = Atom.to_string(name)

    if Map.has_key?(map, key) or match?({:null, _}, type) do
      case check(type, Map.get(map, key)) do
        {:ok, value} -> {:ok, value}
        {:error, reason} -> {:error, "#{key} #{reason}"}
      end
    else
      {:error, "missing field #{inspect(key)}"}
    end
  end

  @doc "Turns a struct field's value back into JSON terms."
  @spec encode(t(), term()) :: term()
  def encode(_type, nil), do: nil
  def encode({:null, type}, value), do: encode(type, value)
  def encode({:list, type, _max}, values), do: Enum.map(values, &encode(type, &1))
  def encode({:struct, module}, value), do: module.to_map(value)
  def encode(_type, value), do: value

  defp reversed({:ok, acc}), do: {:ok, Enum.reverse(acc)}
  defp reversed(error), do: error

  defp by_regex(regex, value, max, reason) when is_binary(value) do
    if byte_size(value) <= max and Regex.match?(regex, value),
      do: {:ok, value},
      else: {:error, reason}
  end

  defp by_regex(_regex, _value, _max, _reason), do: {:error, "is not a string"}
end
