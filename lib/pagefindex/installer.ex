defmodule Pagefindex.Installer do
  @moduledoc false

  require Logger

  @latest_version "1.6.0"
  @latest_release_url "https://api.github.com/repos/Pagefind/pagefind/releases/latest"
  @latest_key {__MODULE__, :latest_version}
  @latest_file "pagefind-latest"
  @latest_ttl 86_400

  @doc false
  def fallback_version, do: @latest_version

  @doc """
  Returns the latest released Pagefind version.

  Resolution order:

  1. The value cached for this VM.
  2. `<install_dir>/pagefind-latest`, if younger than `:latest_ttl` seconds.
  3. The GitHub releases API; a successful lookup rewrites `pagefind-latest`.
  4. An expired `pagefind-latest`, if the lookup failed.
  5. The version Pagefindex was released against.
  """
  def latest_version do
    case :persistent_term.get(@latest_key, nil) do
      nil ->
        version = resolve_latest_version()
        :persistent_term.put(@latest_key, version)
        version

      version ->
        version
    end
  end

  @doc false
  # Whether the binary location is version-managed (`:install_dir` or the default) rather
  # than the soft-deprecated, unversioned `:path`.
  def managed?, do: match?({:install_dir, _}, install_location())

  @doc false
  def latest_file, do: Path.join(install_dir(), @latest_file)

  defp resolve_latest_version do
    file = latest_file()
    ttl = latest_ttl()

    case read_latest_file(file) do
      {:ok, version, age} when age < ttl -> version
      {:ok, stale, _age} -> refresh_latest_version(file, stale)
      :error -> refresh_latest_version(file, @latest_version)
    end
  end

  defp refresh_latest_version(file, fallback) do
    case fetch_latest_version() do
      {:ok, version} ->
        write_latest_file(file, version)
        version

      {:error, reason} ->
        Logger.warning(
          "Could not determine latest Pagefind release (#{reason}); using v#{fallback}"
        )

        fallback
    end
  end

  defp latest_ttl do
    case Application.get_env(:pagefindex, :latest_ttl, @latest_ttl) do
      ttl when is_integer(ttl) and ttl >= 0 -> ttl
      _ -> @latest_ttl
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp read_latest_file(file) do
    with {:ok, contents} <- File.read(file),
         {:ok, version} <- parse_tag(String.trim(contents)),
         {:ok, %File.Stat{mtime: mtime}} <- File.stat(file, time: :posix) do
      {:ok, version, System.os_time(:second) - mtime}
    else
      _ -> :error
    end
  end

  # Best effort: write to a temporary file and rename so concurrent runs never read a
  # partial file. Failures leave the existing file (if any) untouched.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_latest_file(file, version) do
    tmp = "#{file}.#{System.unique_integer([:positive])}.tmp"

    with :ok <- File.mkdir_p(Path.dirname(file)),
         :ok <- File.write(tmp, version <> "\n"),
         :ok <- File.rename(tmp, file) do
      :ok
    else
      _ ->
        File.rm(tmp)
        :error
    end
  end

  @doc false
  # Uncached lookup. `opts` are merged into the Req request options.
  def fetch_latest_version(opts \\ []) do
    request_latest_release(opts)
  end

  defp request_latest_release(opts) do
    [
      url: @latest_release_url,
      headers: latest_release_headers(),
      retry: false,
      receive_timeout: 5_000,
      connect_options: [timeout: 5_000]
    ]
    |> request(opts)
    |> handle_latest_release()
  end

  # Defaults, then `config :pagefindex, :req_options` (e.g., `plug: {Req.Test, ...}`), then
  # per-call options.
  defp request(defaults, opts) do
    defaults
    |> Keyword.merge(Application.get_env(:pagefindex, :req_options, []))
    |> Keyword.merge(opts)
    |> Req.get()
  end

  defp handle_latest_release({:ok, %Req.Response{status: 200, body: body}}),
    do: parse_latest_release(body)

  defp handle_latest_release({:ok, %Req.Response{status: 429}}),
    do: {:error, "GitHub API rate limited"}

  defp handle_latest_release({:ok, %Req.Response{status: 403} = response}) do
    if Req.Response.get_header(response, "x-ratelimit-remaining") == ["0"] do
      {:error, "GitHub API rate limited"}
    else
      {:error, "HTTP 403"}
    end
  end

  defp handle_latest_release({:ok, %Req.Response{status: status}}), do: {:error, "HTTP #{status}"}

  defp handle_latest_release({:error, exception}),
    do: {:error, "request failed: #{Exception.message(exception)}"}

  defp latest_release_headers do
    headers = [user_agent: "pagefindex", accept: "application/vnd.github+json"]

    case System.get_env("GITHUB_TOKEN") do
      token when is_binary(token) and token != "" ->
        [{:authorization, "Bearer " <> token} | headers]

      _ ->
        headers
    end
  end

  defp parse_latest_release(%{"tag_name" => tag}) when is_binary(tag), do: parse_tag(tag)

  defp parse_latest_release(body) when is_map(body),
    do: {:error, "no tag_name in latest release response"}

  defp parse_latest_release(_body), do: {:error, "invalid latest release response"}

  defp parse_tag("v" <> version), do: parse_tag(version)

  defp parse_tag(version) do
    if Regex.match?(~r/^\d+\.\d+\.\d+$/, version) do
      {:ok, version}
    else
      {:error, "unexpected release tag #{inspect(version)}"}
    end
  end

  def config(version) when is_binary(version) or version == :latest do
    config(version: version)
  end

  def config(config) when is_list(config) or is_map(config) do
    config
    |> Map.new()
    |> resolve_version()
    |> resolve_os_type()
    |> resolve_target_arch()
    |> resolve_path()
    |> resolve_url()
  end

  def download(%{data: _} = config) do
    downloading(config)
  end

  def download(config) do
    downloading(config)

    case download_file(config[:url]) do
      {:ok, data} -> Map.put(config, :data, data)
      {:error, reason} -> {:error, reason}
    end
  end

  def install({:error, reason}), do: {:error, reason}

  # sobelow_skip ["DOS.Tar", "Traversal.FileModule"]
  def install(%{data: data} = config) do
    File.mkdir_p(config[:dir])

    case :erl_tar.extract({:binary, data}, [:memory, :compressed]) do
      {:ok, files} -> extract_binary(files, config)
      {:error, reason} -> {:error, "Failed to extract archive: #{inspect(reason)}"}
    end
  end

  defp downloading(config) do
    Logger.info("Downloading pagefind v#{config[:version]} for #{config[:target_arch]}...")
    config
  end

  defp resolve_version(%{version: :latest} = config),
    do: Map.put(config, :version, @latest_version)

  defp resolve_version(%{version: version} = config), do: Map.put(config, :version, version)
  defp resolve_version(config), do: Map.put(config, :version, @latest_version)

  defp resolve_os_type(%{os_type: {_, _}} = config), do: config
  defp resolve_os_type(config), do: Map.put(config, :os_type, :os.type())

  defp resolve_target_arch(%{target_arch: _} = config), do: config

  defp resolve_target_arch(config) do
    arch =
      :system_architecture
      |> :erlang.system_info()
      |> to_string()
      |> String.split("-")
      |> hd()

    # coveralls-ignore-start

    arch =
      case {arch, :erlang.system_info(:wordsize) * 8} do
        {"x86_64", 64} -> "x86_64"
        {"aarch64", 64} -> "aarch64"
        {"arm64", 64} -> "aarch64"
        _ -> raise "Unsupported architecture: #{arch}"
      end

    target =
      case config[:os_type] do
        {:unix, :darwin} -> "#{arch}-apple-darwin"
        {:unix, :linux} -> "#{arch}-unknown-linux-musl"
        {:win32, _} -> "#{arch}-pc-windows-msvc"
        os -> raise "Unsupported OS: #{inspect(os)}"
      end

    # coveralls-ignore-stop

    Map.put(config, :target_arch, target)
  end

  defp resolve_path(%{binary: path} = config), do: Map.put(config, :dir, Path.dirname(path))

  defp resolve_path(config) do
    dir =
      case install_location() do
        {:path, path} ->
          path

        {:install_dir, install_dir} ->
          Path.join(install_dir, "pagefind-#{config[:version]}-#{config[:target_arch]}")
      end

    ext = if match?({:win32, _}, config[:os_type]), do: ".exe", else: ""
    path = Path.join(dir, "pagefind#{ext}")

    Map.merge(config, %{binary: path, dir: Path.dirname(path)})
  end

  # `:install_dir` takes precedence over the soft-deprecated `:path` so both can be set
  # while migrating.
  defp install_location do
    case {Application.get_env(:pagefindex, :install_dir), Application.get_env(:pagefindex, :path)} do
      {dir, _} when is_binary(dir) -> {:install_dir, Path.expand(dir)}
      {nil, path} when is_binary(path) -> {:path, path}
      _ -> {:install_dir, default_install_dir()}
    end
  end

  defp install_dir do
    case install_location() do
      {:install_dir, dir} -> dir
      {:path, _} -> default_install_dir()
    end
  end

  # coveralls-ignore-start

  defp default_install_dir do
    if Code.ensure_loaded?(Mix.Project) do
      Path.dirname(Mix.Project.build_path())
    else
      Path.expand("_build")
    end
  end

  # coveralls-ignore-stop

  defp resolve_url(%{url: _} = config), do: config

  defp resolve_url(config) do
    Map.put(
      config,
      :url,
      "https://github.com/Pagefind/pagefind/releases/download/v#{config[:version]}/pagefind-v#{config[:version]}-#{config[:target_arch]}.tar.gz"
    )
  end

  # `raw: true` keeps Req from decompressing and unpacking the `.tar.gz`; `install/1`
  # extracts it.
  defp download_file(url) do
    case request([url: url, raw: true, receive_timeout: 30_000], []) do
      {:ok, %Req.Response{status: 200, body: body}} -> {:ok, body}
      {:ok, %Req.Response{status: status}} -> {:error, "HTTP #{status}"}
      {:error, exception} -> {:error, "Download failed: #{Exception.message(exception)}"}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp extract_binary(files, %{binary: path} = config) do
    case Enum.find(files, &match_pagefind?/1) do
      {_, file} ->
        if Pagefindex.System.file_exists?(path), do: File.rm!(path)
        File.write!(path, file)
        File.chmod!(path, 0o755)
        {:ok, config}

      nil ->
        {:error, "pagefind binary not found in archive"}
    end
  end

  defp match_pagefind?(file) do
    match?({~c"pagefind", _}, file) or match?({~c"pagefind.exe", _}, file)
  end
end
