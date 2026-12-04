defmodule Oneiroi.SDK.Investigator do
  @moduledoc """
  An investigator's side of Kvasir (kvasir#37): the key, the signing and
  the calls to `/v1/kvasir/`, for the command line
  (`mix oneiroi.investigator`, `sdk/investigator/bin/investigator.sh`)
  and the local MCP server (`Oneiroi.SDK.Investigator.MCP`).

  Kept the way the reader keeps its token: under
  `~/.config/oneiroi/investigator/<profile>/` (`ONEIROI_INVESTIGATOR_HOME`
  moves the root), `key.json` holding the Ed25519 key pair at mode 0600,
  `investigator.json` the platform's URL and the credential id the
  Settings card shows, and `submissions/<id>.json` what each submission
  was answered (its resident, buffer and mailbox), so the later calls
  take the submission id alone. The private key is read here and
  nowhere else: it is never an argument, a result or a line of output.

  Every call answers `%{"http_status" => n, "body" => body}` with the
  platform's body as it came, its named state or refusal included.
  """

  alias Oneiroi.SDK.Investigator.Canonical

  @call_prefix "kvasir-call:"

  @typedoc "One profile's settings: where it lives, the URL and the credential."
  @type config :: %{dir: String.t(), url: String.t() | nil, credential: String.t() | nil}

  @typedoc "The platform's answer, as it came."
  @type answer :: %{String.t() => term()}

  # ---- the profile ----

  @doc "The profile's directory."
  @spec dir(String.t()) :: String.t()
  def dir(profile \\ "default") do
    root =
      System.get_env("ONEIROI_INVESTIGATOR_HOME") ||
        Path.join([System.user_home!(), ".config", "oneiroi", "investigator"])

    Path.join(root, profile)
  end

  @doc "The profile's settings; `ONEIROI_URL` overrides the saved URL."
  @spec config(String.t()) :: config()
  def config(dir) do
    saved =
      case File.read(Path.join(dir, "investigator.json")) do
        {:ok, json} -> JSON.decode!(json)
        {:error, _none} -> %{}
      end

    %{
      dir: dir,
      url: System.get_env("ONEIROI_URL") || saved["url"],
      credential: saved["credential"]
    }
  end

  @doc "Saves the URL or the credential id into the profile's settings."
  @spec save(String.t(), map()) :: :ok
  def save(dir, changes) do
    current = config(dir)

    settings =
      %{"url" => current.url, "credential" => current.credential}
      |> Map.merge(changes)
      |> Map.reject(fn {_k, v} -> is_nil(v) end)

    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "investigator.json"), JSON.encode!(settings) <> "\n")
  end

  @doc """
  Makes the key pair, written at mode 0600 before a byte of it is, and
  answers the public key in base64, as the Settings card takes it. An
  existing key is kept unless `force` is true.
  """
  @spec keygen(String.t(), boolean()) :: {:ok, String.t()} | {:error, String.t()}
  def keygen(dir, force \\ false) do
    path = Path.join(dir, "key.json")

    if File.exists?(path) and not force do
      {:error, "a key exists at #{path}; keep it, or pass --force to replace it"}
    else
      {public, private} = :crypto.generate_key(:eddsa, :ed25519)
      File.mkdir_p!(dir)
      File.chmod!(dir, 0o700)
      File.write!(path, "")
      File.chmod!(path, 0o600)

      File.write!(
        path,
        JSON.encode!(%{
          "public_key" => Base.encode64(public),
          "private_key" => Base.encode64(private)
        })
      )

      {:ok, Base.encode64(public)}
    end
  end

  @doc "The public key in base64, from the profile's key file."
  @spec public_key(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def public_key(dir) do
    with {:ok, k} <- key(dir), do: {:ok, Base.encode64(k.public)}
  end

  defp key(dir) do
    path = Path.join(dir, "key.json")

    with {:ok, json} <- File.read(path),
         {:ok, %{"public_key" => pub, "private_key" => priv}} <- JSON.decode(json),
         {:ok, public} <- Base.decode64(pub),
         {:ok, private} <- Base.decode64(priv) do
      {:ok, %{public: public, private: private}}
    else
      _ -> {:error, "no key at #{path}: run keygen first"}
    end
  end

  # ---- signing ----

  @doc "Signs `bytes` with an Ed25519 private key: base64url, no padding."
  @spec sign(binary(), binary()) :: String.t()
  def sign(bytes, private),
    do:
      :eddsa
      |> :crypto.sign(:none, bytes, [private, :ed25519])
      |> Base.url_encode64(padding: false)

  @doc "A signed submission: the request's canonical bytes, signed (kvasir#4)."
  @spec signed_submission(map(), String.t(), binary()) :: {:ok, map()} | {:error, String.t()}
  def signed_submission(request, credential, private) do
    case Canonical.encode(request) do
      {:ok, bytes} ->
        {:ok,
         %{
           "request" => request,
           "credential" => credential,
           "signature" => sign(bytes, private)
         }}

      {:error, path} ->
        {:error, "the request has no canonical form at #{path}: integers only, strings in NFC"}
    end
  end

  @doc """
  A signed call (kvasir#37): `action`, the resident, `at` now in Unix
  seconds, a fresh nonce and the action's fields, signed over
  `kvasir-call:` and the call's canonical bytes.
  """
  @spec signed_call(String.t(), String.t(), map(), String.t(), binary()) :: map()
  def signed_call(action, resident, fields, credential, private) do
    call =
      Map.merge(fields, %{
        "action" => action,
        "resident" => resident,
        "at" => System.os_time(:second),
        "nonce" => Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
      })

    {:ok, bytes} = Canonical.encode(call)

    %{
      "credential" => credential,
      "signature" => sign(@call_prefix <> bytes, private),
      "call" => call
    }
  end

  # ---- the calls ----

  @doc """
  Submits one request, or several as a batch. A request without a
  `submission` id is given a fresh one. What each held submission was
  answered is saved under its id.
  """
  @spec submit(config(), [map()]) :: {:ok, answer()} | {:error, String.t()}
  def submit(cfg, requests) when is_list(requests) and requests != [] do
    requests = Enum.map(requests, &with_id/1)

    with {:ok, k} <- ready(cfg),
         {:ok, signed} <- sign_all(requests, cfg.credential, k.private) do
      result =
        case signed do
          [one] -> post(cfg.url, "/v1/kvasir/submissions", one)
          many -> post(cfg.url, "/v1/kvasir/submissions/batch", %{"submissions" => many})
        end

      with {:ok, answer} <- result do
        remember(cfg.dir, requests, answer)
        {:ok, answer}
      end
    end
  end

  def submit(_cfg, _none), do: {:error, "no request given"}

  @doc "A submission's status, by its id (`opts[:resident]` when it was not submitted from here)."
  @spec status(config(), String.t(), keyword()) :: {:ok, answer()} | {:error, String.t()}
  def status(cfg, submission, opts \\ []) do
    with {:ok, k} <- ready(cfg),
         {:ok, resident} <- known(cfg.dir, submission, "resident", opts[:resident]) do
      call =
        signed_call("status", resident, %{"submission" => submission}, cfg.credential, k.private)

      post(cfg.url, "/v1/kvasir/submissions/status", call)
    end
  end

  @doc "Releases a submission's buffer (`opts[:buffer]`, `opts[:resident]` to name them outright)."
  @spec release(config(), String.t() | nil, keyword()) :: {:ok, answer()} | {:error, String.t()}
  def release(cfg, submission, opts \\ []) do
    with {:ok, k} <- ready(cfg),
         {:ok, resident} <- known(cfg.dir, submission, "resident", opts[:resident]),
         {:ok, buffer} <- known(cfg.dir, submission, "buffer_id", opts[:buffer]),
         :ok <- path_safe(buffer) do
      call = signed_call("release", resident, %{"buffer" => buffer}, cfg.credential, k.private)

      cfg.url
      |> post("/v1/kvasir/buffers/#{buffer}/release", call)
      |> released(cfg.dir, submission)
    end
  end

  # The mailbox kept with the submission, for `read` by its id alone.
  defp released({:ok, %{"http_status" => 200, "body" => body}} = ok, dir, submission)
       when is_binary(submission) do
    note(dir, submission, %{"mailbox" => body["mailbox"]})
    ok
  end

  defp released(other, _dir, _submission), do: other

  @doc "Reads a released submission's mailbox (`opts[:mailbox]`, `opts[:resident]` outright)."
  @spec read(config(), String.t() | nil, keyword()) :: {:ok, answer()} | {:error, String.t()}
  def read(cfg, submission, opts \\ []) do
    with {:ok, k} <- ready(cfg),
         {:ok, resident} <- known(cfg.dir, submission, "resident", opts[:resident]),
         {:ok, mailbox} <- known(cfg.dir, submission, "mailbox", opts[:mailbox]) do
      call =
        "mailbox.read"
        |> signed_call(resident, %{"mailbox" => mailbox}, cfg.credential, k.private)
        |> Map.put("mailbox_signature", sign("kvasir-mailbox:" <> mailbox, k.private))

      post(cfg.url, "/v1/kvasir/mailbox/read", call)
    end
  end

  defp ready(%{url: nil}), do: {:error, "no URL: run keygen --url, or set ONEIROI_URL"}

  defp ready(%{credential: nil}),
    do: {:error, "no credential: register the public key in Settings, then run credential <id>"}

  defp ready(cfg), do: key(cfg.dir)

  defp with_id(%{"submission" => s} = r) when is_binary(s), do: r

  defp with_id(r),
    do:
      Map.put(
        r,
        "submission",
        "s-" <> Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false)
      )

  defp sign_all(requests, credential, private) do
    Enum.reduce_while(requests, {:ok, []}, fn r, {:ok, acc} ->
      case signed_submission(r, credential, private) do
        {:ok, s} -> {:cont, {:ok, acc ++ [s]}}
        refused -> {:halt, refused}
      end
    end)
  end

  # ---- what was answered, kept by submission id ----

  defp remember(dir, requests, %{"http_status" => 200, "body" => body}) do
    answers =
      case body do
        %{"results" => rs} -> Enum.map(rs, & &1["ok"])
        one -> [one]
      end

    for {r, %{"buffer_id" => b}} <- Enum.zip(requests, answers),
        do: note(dir, r["submission"], %{"resident" => r["scope"]["resident"], "buffer_id" => b})

    :ok
  end

  defp remember(_dir, _requests, _refused), do: :ok

  defp note(dir, submission, fields) do
    if safe?(submission) do
      path = Path.join([dir, "submissions", submission <> ".json"])
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, JSON.encode!(Map.merge(recalled(dir, submission), fields)) <> "\n")
    end

    :ok
  end

  defp recalled(dir, submission) do
    with true <- safe?(submission),
         {:ok, json} <- File.read(Path.join([dir, "submissions", submission <> ".json"])),
         {:ok, %{} = saved} <- JSON.decode(json) do
      saved
    else
      _ -> %{}
    end
  end

  defp known(_dir, _submission, _field, given) when is_binary(given), do: {:ok, given}

  defp known(dir, submission, field, nil) do
    case recalled(dir, submission)[field] do
      v when is_binary(v) -> {:ok, v}
      _ -> {:error, "no #{field} known for submission #{inspect(submission)}: name it outright"}
    end
  end

  defp safe?(s), do: is_binary(s) and Regex.match?(~r/\A[A-Za-z0-9_.-]{1,128}\z/, s)

  defp path_safe(v),
    do: if(safe?(v), do: :ok, else: {:error, "#{inspect(v)} is no buffer id"})

  # ---- HTTP ----

  @doc ~S(POSTs `body` as JSON: `%{"http_status", "body"}`, the body decoded when it is JSON.)
  @spec post(String.t(), String.t(), map()) :: {:ok, answer()} | {:error, String.t()}
  def post(base, path, body) do
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])
    url = String.trim_trailing(base, "/") <> path

    request = {String.to_charlist(url), [], ~c"application/json", JSON.encode!(body)}

    case :httpc.request(:post, request, [timeout: 60_000, ssl: ssl()], body_format: :binary) do
      {:ok, {{_v, status, _r}, _h, resp}} ->
        decoded =
          case JSON.decode(resp) do
            {:ok, json} -> json
            {:error, _} -> resp
          end

        {:ok, %{"http_status" => status, "body" => decoded}}

      {:error, reason} ->
        {:error, "could not reach #{url}: #{inspect(reason)}"}
    end
  end

  defp ssl do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 4,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]
  end
end
