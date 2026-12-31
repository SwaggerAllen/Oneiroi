defmodule Oneiroi.SDK.ReaderHarness do
  @moduledoc """
  The reader kit under shims, for the sign-in and the runs that share a
  profile with it (xenia#21, xenia#22, xenia#23). Nothing here reaches
  Chrome, Oneiroi or a model:

    * `google-chrome` (and, on a Mac, `ONEIROI_READER_CHROME`, the same
      script) records how it was started, lists itself in the process
      table shim with the profile as its `--user-data-dir`, and behaves as
      `CHROME_SHIM` says: holds the profile's `SingletonLock` until the
      test writes `close`, lingers without holding it, or passes the
      window to a successor once the test writes `hand` (with
      `SHIM_GAP` set, releasing the lock first, the successor taking it
      only once the test writes `take`);
    * `ONEIROI_READER_PROCESSES` prints the process table the shims
      wrote, nothing once `procs-empty` exists, and fails once
      `procs-fail` exists;
    * `curl` answers Oneiroi's reads from files under `api/` and records
      every write in `posts`, and each write's body in `bodies`; a write
      is answered 200 unless `respond/3` queued answers for its path (a
      status, or a status and curl's exit, the last one standing);
    * the model shim writes a run's answer from `model_writes/3` (a
      digest, research, a route's reading, drafts and reasons); a run given nothing to write writes nothing, but a send,
      which reports every reply it was given sent unless told otherwise;
    * `ONEIROI_CLAUDE` and `node` record the model and the presence
      sender in `models`, naming the profile the run gave the browser;
      `node` prints `node-answer` as the sender's results when there is
      one (`sender_answers/2`);
    * `ONEIROI_READER_HOOK` pauses a run or a sign-in at a named point
      while `pause-<point>` names a prefix of what it concerns, until the
      test writes `go-<point>`, and runs `act-<point>` first when there is
      one. A race is driven through these, never by timing.

  The shims check the script's logic, not Chrome: the by-hand runs on the
  witness's machines are the real check.
  """
  import ExUnit.Assertions

  @kit Path.expand("../../reader", __DIR__)

  def kit, do: @kit

  @doc "A fresh reader on the platform given, in proof mode unless `proof: false`."
  def new(platform, opts \\ []) do
    root = Path.join(System.tmp_dir!(), "reader-signin-#{System.unique_integer([:positive])}")
    bin = Path.join(root, "bin")
    reader = Path.join(root, "reader")
    config = Path.join(root, "config")
    Enum.each([bin, reader, config, Path.join(root, "api")], &File.mkdir_p!/1)

    write_exec(Path.join(bin, "google-chrome"), chrome_shim(root))
    write_exec(Path.join(bin, "open"), "#!/bin/sh\necho \"open $*\" >> \"#{root}/opened\"\n")

    File.cp!(
      Path.expand("../fixtures/substack_archive.json", __DIR__),
      Path.join(root, "archive")
    )

    File.touch!(Path.join(root, "looks"))
    write_exec(Path.join(bin, "curl"), curl_shim(root))

    write_exec(Path.join(bin, "node"), node_shim(root))

    write_exec(Path.join(root, "claude"), claude_shim(root))
    write_exec(Path.join(root, "procs"), procs_shim(root))
    write_exec(Path.join(root, "hook"), hook_shim(root))

    ctx = %{
      platform: platform,
      root: root,
      bin: bin,
      reader: reader,
      config: config,
      state: Path.join(reader, "state"),
      profile: Path.join(reader, "browser-profile")
    }

    configure(ctx, Keyword.get(opts, :proof, true))
    File.mkdir_p!(ctx.profile)
    ctx
  end

  @doc "Proof mode on or off: reader.conf names this platform, or nothing."
  def configure(ctx, proof) do
    File.write!(Path.join(ctx.config, "reader.json"), ~s({"token": "t"}))

    File.write!(
      Path.join(ctx.config, "reader.conf"),
      """
      ONEIROI_URL=http://oneiroi.test
      ONEIROI_RESIDENT=r1
      SUBSTACK_ACCOUNT=theperennial
      EMAIL_ACCOUNT=lily@example.com
      """ <> if(proof, do: ~s(READER_SIGNIN_PROOF="#{ctx.platform}"\n), else: "")
    )

    api(ctx, "reader/routes", %{
      routes: [],
      profiles: [
        %{
          key: "substack",
          browser: "browser-profile",
          origin: "https://substack.com",
          sites: ["https://substack.com"]
        },
        %{key: "gmail", browser: nil, origin: "https://mail.google.com", sites: []},
        %{
          key: "research",
          browser: "research-profile",
          origin: nil,
          sites: ["https://example.org"]
        },
        %{
          key: "bluesky",
          browser: "profile-bluesky",
          origin: "https://bsky.app",
          sites: ["https://bsky.app"]
        }
      ]
    })
  end

  @doc "What Oneiroi answers to a read of `/v1/residents/r1/<path>`."
  def api(ctx, path, body) do
    file = Path.join([ctx.root, "api", "v1", "residents", "r1", path <> ".json"])
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, JSON.encode!(body))
  end

  @doc """
  Queues Oneiroi's answers to writes of `/v1/residents/r1/<path>`, one a
  write, the last answering every write after it: `"500"`, `"204"`, or
  `"000:7"` for no answer and curl's exit 7.
  """
  def respond(ctx, path, answers) do
    file = Path.join([ctx.root, "respond", String.replace(path, "/", "_")])
    File.mkdir_p!(Path.dirname(file))
    File.write!(file, Enum.join(answers, "\n") <> "\n")
  end

  @doc """
  What the model run of `kind` (`digest`, `research`, `route`, `send`,
  `drafted`, `undrafted`) writes as its answer, as JSON; `nil` for a run
  that writes nothing.
  """
  def model_writes(ctx, kind, nil), do: File.rm(Path.join(ctx.root, "writes-#{kind}.json"))

  def model_writes(ctx, kind, value),
    do: File.write!(Path.join(ctx.root, "writes-#{kind}.json"), JSON.encode!(value))

  @doc "The model runs started, each line `model <profile>`, as a count."
  def model_count(ctx), do: ctx |> models() |> String.split("\n", trim: true) |> length()

  @doc "One approved reply waiting, for a send."
  def reply_waiting(ctx) do
    api(ctx, "replies", [
      %{
        number: 1,
        platform: "substack",
        account: "theperennial",
        thread: "t1",
        to: "max",
        text: "Thank you."
      }
    ])
  end

  def env(ctx, extra \\ []) do
    [
      {"ONEIROI_PLATFORM", ctx.platform},
      {"ONEIROI_READER_DIR", ctx.reader},
      {"ONEIROI_READER_CONFIG", ctx.config},
      {"ONEIROI_CLAUDE", Path.join(ctx.root, "claude")},
      {"ONEIROI_READER_HOOK", Path.join(ctx.root, "hook")},
      {"ONEIROI_READER_PROCESSES", Path.join(ctx.root, "procs")},
      {"ONEIROI_READER_MODEL", nil},
      {"ONEIROI_READER_CHROME",
       if(ctx.platform == "mac", do: Path.join(ctx.bin, "google-chrome"), else: nil)},
      {"DISPLAY", ":0"},
      {"WAYLAND_DISPLAY", nil},
      {"CHROME_SHIM", "holdgate"},
      {"PATH", "#{ctx.bin}:#{System.get_env("PATH")}"}
    ]
    |> merge(extra)
  end

  defp merge(env, extra) do
    keys = Enum.map(extra, &elem(&1, 0))
    Enum.reject(env, fn {k, _} -> k in keys end) ++ extra
  end

  @doc """
  Runs `reader.sh` to its end with stdin from `input` (a file, or
  /dev/null: no terminal). Returns its output and exit status.
  """
  def run(ctx, args, opts \\ []) do
    input = input_file(ctx, Keyword.get(opts, :input))

    System.cmd(
      "sh",
      ["-c", ~s(exec bash "$0" "$@" < "$READER_INPUT"), Path.join(@kit, "bin/reader.sh") | args],
      env: env(ctx, [{"READER_INPUT", input} | Keyword.get(opts, :env, [])]),
      stderr_to_stdout: true
    )
  end

  defp input_file(_ctx, nil), do: "/dev/null"

  defp input_file(ctx, text) do
    file = Path.join(ctx.root, "input-#{System.unique_integer([:positive])}")
    File.write!(file, text)
    file
  end

  @doc """
  Starts `reader.sh` in the background: its stdin is the port, so
  `answer/2` types into it; its output goes to a file `text/1` reads.
  """
  def start(ctx, args, opts \\ []) do
    out = Path.join(ctx.root, "out-#{System.unique_integer([:positive])}")

    env =
      ctx
      |> env([{"READER_OUT", out} | Keyword.get(opts, :env, [])])
      |> Enum.map(fn {k, v} ->
        {String.to_charlist(k), if(v, do: String.to_charlist(v), else: false)}
      end)

    port =
      Port.open({:spawn_executable, System.find_executable("sh")}, [
        :binary,
        :exit_status,
        env: env,
        args: [
          "-c",
          ~s(exec bash "$0" "$@" > "$READER_OUT" 2>&1),
          Path.join(@kit, "bin/reader.sh") | args
        ]
      ])

    {:os_pid, pid} = Port.info(port, :os_pid)
    %{port: port, pid: pid, out: out}
  end

  def answer(job, line), do: Port.command(job.port, line <> "\n")

  def text(job) do
    case File.read(job.out) do
      {:ok, text} -> text
      {:error, :enoent} -> ""
    end
  end

  @doc "Waits until the job has said `words`."
  def await_text(job, words),
    do: await(fn -> text(job) =~ words end, "output #{inspect(words)}\n#{text(job)}")

  @doc "Waits for the job's end: its output and exit status."
  def finish(job, timeout \\ 15_000) do
    port = job.port

    receive do
      {^port, {:exit_status, status}} -> {text(job), status}
    after
      timeout -> flunk("reader.sh did not end:\n#{text(job)}")
    end
  end

  def kill(job) do
    System.cmd("kill", ["-9", "#{job.pid}"])
    finish(job)
  end

  @doc "Waits until `fun` holds, checking every 20 ms, for at most 15 s."
  def await(fun, what \\ "condition", tries \\ 750) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("timed out waiting for #{what}")
      true -> Process.sleep(20) && await(fun, what, tries - 1)
    end
  end

  @doc "Pauses whatever reaches `point` concerning a name starting `prefix`."
  def pause(ctx, point, prefix \\ ""),
    do: File.write!(Path.join(ctx.root, "pause-#{point}"), prefix)

  def go(ctx, point), do: File.write!(Path.join(ctx.root, "go-#{point}"), "")

  def unpause(ctx, point) do
    File.rm(Path.join(ctx.root, "pause-#{point}"))
    go(ctx, point)
  end

  @doc "The pids paused at `point`."
  def paused(ctx, point) do
    ctx.root
    |> File.ls!()
    |> Enum.filter(&String.starts_with?(&1, "paused-#{point}."))
  end

  def await_paused(ctx, point, count \\ 1),
    do: await(fn -> length(paused(ctx, point)) >= count end, "a pause at #{point}")

  @doc "Waits until a hook named `point` was reached concerning `name`."
  def await_hook(ctx, point, name),
    do:
      await(
        fn -> read(Path.join(ctx.root, "hooks")) =~ "#{point} #{name} " end,
        "the hook #{point} #{name}"
      )

  @doc "Waits until the login `job` has seen its own Chrome hold the profile."
  def await_held(ctx, job, key \\ "substack"),
    do: await_hook(ctx, "login-held", "signin-#{key}.#{job.pid}")

  @doc "A script run at `point` with what it concerns and the reader's pid."
  def act(ctx, point, script),
    do: write_exec(Path.join(ctx.root, "act-#{point}"), "#!/bin/sh\n" <> script)

  @doc "Tells the shims: `close`, `close2`, `hand`, `take`, `procs-empty`, `procs-fail`."
  def signal(ctx, name), do: File.write!(Path.join(ctx.root, name), "")

  def models(ctx), do: read(Path.join(ctx.root, "models"))

  @doc "The `--model` each headless run was started with, one line a run (`none` when absent)."
  def model_flags(ctx), do: read(Path.join(ctx.root, "model-flags"))
  def posts(ctx), do: read(Path.join(ctx.root, "posts"))

  @doc "Each write's method, path and JSON body, in order."
  def bodies(ctx) do
    ctx.root
    |> Path.join("bodies")
    |> read()
    |> String.split("\n", trim: true)
    |> Enum.map(fn line ->
      [method, path, body] = String.split(line, " ", parts: 3)
      {method, path, JSON.decode!(body)}
    end)
  end

  @doc "What the presence sender prints, for a run with the `node` shim."
  def sender_answers(ctx, results),
    do: File.write!(Path.join(ctx.root, "node-answer"), JSON.encode!(results))

  def started(ctx), do: read(Path.join(ctx.root, "started"))
  def opened(ctx), do: read(Path.join(ctx.root, "opened"))

  def read(path) do
    case File.read(path) do
      {:ok, text} -> text
      {:error, _} -> ""
    end
  end

  @doc "The sign-in marks on a key, by file name."
  def marks(ctx, kind \\ "signin", key \\ "substack") do
    case File.ls(ctx.state) do
      {:ok, files} ->
        files |> Enum.filter(&String.starts_with?(&1, "#{kind}-#{key}.")) |> Enum.sort()

      {:error, _} ->
        []
    end
  end

  def mark_text(ctx, name), do: File.read!(Path.join(ctx.state, name))

  @doc "The pids a mark names."
  def mark_pids(ctx, name) do
    ctx
    |> mark_text(name)
    |> String.split("\n", trim: true)
    |> Enum.flat_map(fn
      "pid=" <> pid -> [pid]
      "holder=" <> pid -> [pid]
      _ -> []
    end)
  end

  def host, do: String.trim(elem(System.cmd("uname", ["-n"]), 0))

  @doc "The pid the profile's lock names, or nil."
  def lock_pid(profile) do
    case File.read_link(Path.join(profile, "SingletonLock")) do
      {:ok, target} -> target |> String.split("-") |> List.last()
      {:error, _} -> nil
    end
  end

  def alive?(pid) do
    {stat, _} = System.cmd("ps", ["-o", "stat=", "-p", "#{pid}"])
    stat = String.trim(stat)
    stat != "" and not String.starts_with?(stat, "Z")
  end

  @doc "A pid that was alive a moment ago and is not now."
  def dead_pid do
    {pid, 0} = System.cmd("sh", ["-c", "sleep 0 & echo $!; wait"])
    String.trim(pid)
  end

  @doc "A live process other than the suite, killed when the test ends."
  def other_process do
    port = Port.open({:spawn_executable, System.find_executable("sleep")}, args: ["60"])
    {:os_pid, pid} = Port.info(port, :os_pid)
    pid
  end

  @doc "Kills every shim the test started and removes its folder."
  def cleanup(ctx) do
    for name <- ~w(close close2 hand take), do: signal(ctx, name)

    for pid <- String.split(read(Path.join(ctx.root, "pids")), "\n", trim: true),
        do: System.cmd("kill", ["-9", pid], stderr_to_stdout: true)

    File.chmod(ctx.state, 0o700)
    # A folder keeps its search bit, or nothing under it is removed and
    # a later reader of the same name finds it.
    for f <- File.ls!(ctx.state) |> Enum.map(&Path.join(ctx.state, &1)),
        do: File.chmod(f, if(File.dir?(f), do: 0o700, else: 0o600))

    File.rm_rf!(ctx.root)
  rescue
    _ -> File.rm_rf(ctx.root)
  end

  defp write_exec(path, text) do
    File.write!(path, text)
    File.chmod!(path, 0o755)
  end

  defp chrome_shim(root) do
    ~S"""
    #!/bin/sh
    root="ROOT"
    echo "$(basename "$0") $*" >> "$root/started"
    echo $$ >> "$root/pids"
    for a in "$@"; do case "$a" in --user-data-dir=*) dir="${a#--user-data-dir=}" ;; esac; done
    lock="$dir/SingletonLock"
    listed() { echo "$$ chrome --user-data-dir=$dir --no-first-run" >> "$root/procs.list"; }
    unlisted() { grep -v "^$$ " "$root/procs.list" > "$root/procs.list.$$" 2>/dev/null; mv "$root/procs.list.$$" "$root/procs.list"; }
    await() { while [ ! -e "$root/$1" ]; do sleep 0.02; done; }
    take() { rm -f "$lock"; ln -s "$(uname -n)-$$" "$lock"; }
    case "$CHROME_SHIM" in
      hold:*)
        status="${CHROME_SHIM#hold:}"
        listed; take; sleep 1
        [ "$status" = 0 ] && rm -f "$lock"
        unlisted; exit "$status" ;;
      handoff) echo "Opening in existing browser session."; exit 0 ;;
      fail) echo "Missing X server or \$DISPLAY" >&2; exit 1 ;;
      linger) listed; sleep 2; unlisted; exit 0 ;;
      holdgate) listed; take; await close; rm -f "$lock"; unlisted; exit 0 ;;
      lingergate) listed; await close; unlisted; exit 0 ;;
      pass)
        listed; take; await hand
        CHROME_SHIM=successor "$0" --user-data-dir="$dir" > /dev/null 2>&1 &
        next=$!
        while ! grep -q "^$next " "$root/procs.list" 2>/dev/null; do sleep 0.02; done
        if [ -n "$SHIM_GAP" ]; then
          rm -f "$lock"
        else
          while [ "$(readlink "$lock")" = "$(uname -n)-$$" ]; do sleep 0.02; done
        fi
        unlisted; exit 0 ;;
      successor)
        listed
        [ -n "$SHIM_GAP" ] && await take
        case "${SUCCESSOR_LOCK:-}" in
          unreadable) rm -f "$lock"; echo locked > "$lock" ;;
          none) ;;
          *) take ;;
        esac
        await close2
        [ "$(readlink "$lock" 2>/dev/null)" = "$(uname -n)-$$" ] && rm -f "$lock"
        unlisted; exit 0 ;;
    esac
    """
    |> String.replace("ROOT", root)
  end

  defp node_shim(root) do
    ~S"""
    #!/bin/sh
    echo "node $3" >> "ROOT/models"
    if [ -f "ROOT/node-answer" ]; then cat "ROOT/node-answer"; else echo '[]'; fi
    """
    |> String.replace("ROOT", root)
  end

  defp procs_shim(root) do
    """
    #!/bin/sh
    [ -e "#{root}/procs-fail" ] && exit 1
    [ -e "#{root}/procs-empty" ] && exit 0
    cat "#{root}/procs.list" 2>/dev/null
    exit 0
    """
  end

  defp curl_shim(root) do
    ~S"""
    #!/bin/sh
    root="ROOT"
    input="$(cat)"
    args="$*"
    method=GET
    while [ $# -gt 0 ]; do
      case "$1" in
        -X) method="$2"; shift ;;
        -o) out="$2"; shift ;;
        --data-binary) body="${2#@}"; shift ;;
        -K | -H | --max-time | -w) shift ;;
        *) url="$1" ;;
      esac
      shift
    done
    if [ "$url" = "https://strutco.substack.com/api/v1/archive?sort=new&limit=20" ]; then
      printf x >> "$root/looks"
      [ -z "$input" ] || exit 1
      echo "$args" >> "$root/archive-args"
      cp "$root/archive" "$out"
      if [ -f "$root/archive-status" ]; then
        status="$(cat "$root/archive-status")"
        [ "$status" = 000 ] && exit 7
        printf '%s' "$status"
      else printf 200; fi
      exit 0
    fi
    path="${url#http://oneiroi.test}"
    if [ "$method" != GET ]; then
      echo "$method $path" >> "$root/posts"
      [ -n "$body" ] && { printf '%s %s ' "$method" "$path"; jq -c . "$body" 2> /dev/null || tr '\n' ' ' < "$body"; echo; } >> "$root/bodies"
      [ -n "$body" ] && { printf '%s ' "$path"; base64 < "$body" | tr -d '\n'; echo; } >> "$root/raw-bodies"
      queue="$root/respond/$(echo "${path#/v1/residents/r1/}" | tr / _)"
      answer=200
      if [ -s "$queue" ]; then
        answer="$(head -n 1 "$queue")"
        [ "$(wc -l < "$queue")" -gt 1 ] && { sed 1d "$queue" > "$queue.next"; mv "$queue.next" "$queue"; }
      fi
      status="${answer%%:*}"; code=0
      case "$answer" in *:*) code="${answer#*:}" ;; esac
      echo '{}' > "$out"; printf '%s' "$status"; exit "$code"
    fi
    if [ -f "$root/api$path.json" ]; then cp "$root/api$path.json" "$out"; printf 200
    else echo '{}' > "$out"; printf 404; fi
    """
    |> String.replace("ROOT", root)
  end

  defp claude_shim(root) do
    ~S"""
    #!/bin/sh
    dir="$(jq -r '.mcpServers.playwright.args as $a | ($a | index("--user-data-dir")) as $i | $a[$i + 1]' work/mcp.json)"
    echo "model $(basename "$dir")" >> "ROOT/models"
    flag=""; prev=""; for a in "$@"; do [ "$prev" = "--model" ] && flag="$a"; prev="$a"; done
    echo "${flag:-none}" >> "ROOT/model-flags"
    writes() { [ -f "ROOT/writes-$1.json" ] && cp "ROOT/writes-$1.json" "$2"; }
    case "$2" in
      *"send replies"*)
        writes send work/sent.json ||
          jq '[.[] | {number, url: "https://substack.com/chat/sent"}]' work/outbox.json > work/sent.json ;;
      *"compiling a digest"*) cp work/digest.json "ROOT/model-input-digest.json"; writes digest work/digested.json ;;
      *"doing a research pass"*) cp work/research.json "ROOT/model-input-research.json"; writes research work/found.json ;;
      *"along a route"*) cp work/route.json "ROOT/model-input-route.json"; writes route work/landed.json ;;
      *"carry the resident's writing"*)
        jq -c . work/pieces.json >> "ROOT/piece-runs"
        cp work/pieces.json "ROOT/model-input-pieces.json"
        writes drafted work/drafted.json
        writes undrafted work/undrafted.json
        [ ! -f "ROOT/kill-model" ] || kill -9 $$ ;;
    esac
    exit 0
    """
    |> String.replace("ROOT", root)
  end

  defp hook_shim(root) do
    ~S"""
    #!/bin/sh
    root="ROOT"
    point="$1"; name="${2:-}"
    echo "$point $name $PPID" >> "$root/hooks"
    [ -x "$root/act-$point" ] && "$root/act-$point" "$name" "$PPID"
    if [ -f "$root/pause-$point" ]; then
      prefix="$(cat "$root/pause-$point")"
      case "$name" in
        "$prefix"*)
          echo "$name" > "$root/paused-$point.$PPID"
          while [ ! -e "$root/go-$point" ]; do sleep 0.02; done ;;
      esac
    fi
    exit 0
    """
    |> String.replace("ROOT", root)
  end

  @doc "Asserts that a Chrome and a model never both started on the profile."
  def refute_both_started(ctx) do
    refute started(ctx) =~ "google-chrome" and models(ctx) =~ "model browser-profile"
  end
end
