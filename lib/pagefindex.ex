defmodule Pagefindex do
  @moduledoc """
  Pagefindex runs [Pagefind][0] search indexing.

  Pagefind is a static search library that creates a search index from generated HTML,
  making it perfect for static site generators. It has explicit support for [tableau][1],
  but should work with [Fermo][2], [Griffin SSG][3], [Dragon][4], [Postex][5],
  [NimblePublisher][6], [Tale][7], or other BEAM-based static site generators.

  [0]: https://pagefind.app
  [1]: https://github.com/elixir-tools/tableau
  [2]: https://github.com/joeyates/fermo
  [3]: https://github.com/elixir-griffin/griffin
  [4]: https://github.com/srevenant/dragon
  [5]: https://github.com/alanvardy/postex
  [6]: https://github.com/dashbitco/nimble_publisher
  [7]: https://github.com/Willyboar/tale

  Pagefindex provides functionality to run Pagefind programmatically. It will take
  advantage of installed JavaScript runtimes and package managers (`bunx`, `pnpx`, and
  `npx`), a global installation of Pagefind, or will automatically install Pagefind as
  part of the project.

  ## Configuration

  ```elixir
  config :pagefindex, :config,
    run_with: :auto,
    args: [],
    on_error: :warn,
    site: "_site"
  ```

  - `:site` (required): Path of the site directory to index.

  - `:run_with` (default `:auto`): Command detection mode or specific command.

    - `:auto`: Auto-detect based on JavaScript package lockfiles, `:global` or `:local`.

      Auto detection decides between `:bun`, `:pnpm`, `:npm`, `:global`, and `:local` by
      looking for lockfiles in the current directory: `bun.lockb` (`:bun`),
      `pnpm-lock.yaml` (`:pnpm`), `package-lock.json` (`:npm`). For each lockfile found,
      the corresponding executable (`bunx`, `pnpx`, `npx`) must also be available. If no
      lockfiles are found or executables are missing, falls back to `:global` (if
      `pagefind` is found in `$PATH`) or `:local` (download and install).

    - `:bun`:  Forces Bun with `bunx pagefind`
    - `:pnpm`: Forces PNPM usage with `pnpx pagefind`
    - `:npm`: Forces NPM usage with `npx pagefind`
    - `:global`: Forces the use of `pagefind` from `$PATH`
    - `:local`: Downloads and uses a local `pagefind` binary

    - `{:command, args}`: Uses a custom command list to run Pagefind. For example, if you
      have a [mise](https://mise.jdx.dev) task defined to run Pagefind, you might use
      `{:command, ["mise", "run", "pagefind"]}`. See notes on `:args` for specific
      processing details.


  - `:version` (default `:latest`): Version requirement for Pagefind. Accepts `:latest` or
    exact versions like `"1.6.0"`. Used with `:bun`, `:pnpm`, `:npm`, `:global`, and
    `:local` modes.

    What `:latest` means depends on the `run_with` mode:

    - `:bun`, `:pnpm`, `:npm`: the package manager resolves `pagefind` without a version,
      subject to its own cache.
    - `:global`: any installed version is accepted.
    - `:local`: resolved from `pagefind-latest` in the install directory while it is
      younger than `config :pagefindex, :latest_ttl` seconds (default `86400`), otherwise
      from the GitHub releases API, which rewrites the file. If the lookup fails
      (offline or rate limited), the expired file is used, then the version Pagefindex
      was released against. Set `GITHUB_TOKEN` to raise the API rate limit (useful on
      shared CI runners). Release downloads are not subject to API rate limits.

  - `:version_check` (default `nil`): Whether to run `--version` on the resolved Pagefind
    and compare it to a pinned `:version`. A different major version or an older version
    is an error; a newer version is a warning. Never checked when `:version` is
    `:latest`.

    - `nil`: checks `:global` and the soft-deprecated `:path` binary; does not check
      `{:command, args}`.
    - `true`: also checks `{:command, args}` by running `args ++ ["--version"]`. Use
      this only when the wrapper forwards `--version` to Pagefind.
    - `false`: never checks.

    `:bun`, `:pnpm`, `:npm`, and managed `:local` installations are not checked because
    they run exactly the requested version.

  - `:args` (default `[]`): Additional arguments passed to Pagefind.

    Any `--site` (`-s`) flags are removed to prevent conflicts with the ones provided by
    `:site` configuration.

    ```elixir
    config :pagefindex, :config,
      args: ["--verbose", "--force-language", "en"]
    ```

  ## Local Installation

  `run_with: :local` downloads Pagefind into `pagefind-<version>-<target>/` under
  `config :pagefindex, :install_dir` (default: the parent of `Mix.Project.build_path/0`,
  usually `_build/`).

  `config :pagefindex, :path` is deprecated. It refers to a directory holding an
  unversioned `pagefind` binary that is downloaded only when missing and never updated.
  Pagefindex 2.0 will remove it. Prefer using `:install_dir`, or `run_with: :global`
  / `{:command, [...]}` for a system-installed binary. `:install_dir` takes precedence
  when both are set.
  """

  import Pagefindex.System

  alias Pagefindex.Installer

  require Logger

  @doc """
  Merges and validates configuration options. Returns `{:ok, config}` or
  `{:error, reason}`.

  The configuration will be set from the merged result of default values,
  `Application.get_env(:pagefindex, :config)`, and the provided configuration value.
  """
  defdelegate config(input \\ []), to: Pagefindex.Config, as: :new

  @doc """
  Gets the version of the resolved Pagefind binary. Returns `{:ok, version}` or
  `{:error, reason}`.
  """
  def pagefind_version(config) do
    case resolve_run_with(config, validate: false) do
      {:ok, {command, args}} -> do_pagefind_version(command, args)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Runs Pagefind with the given configuration. Returns `{:ok, output}` or
  `{:error, reason}`.
  """
  def pagefind(config) do
    with {:ok, {command, base_args}} <- resolve_run_with(config) do
      args =
        filter_site_args(base_args) ++ ["--site", config.site] ++ filter_site_args(config.args)

      run_command(command, args)
    end
  end

  @doc false
  def format_success_message(output) when is_binary(output) do
    output
    |> String.split("\n")
    |> Enum.filter(&String.match?(&1, ~r/^\s*Indexed\s+[1-9]\d*\s+\w/))
    |> Enum.map(&String.replace(&1, ~r/\s*Indexed /, ""))
    |> do_format_success_message()
  end

  @doc false
  def format_error_message(reason) when is_binary(reason) do
    "[Pagefindex] #{reason}"
  end

  def format_error_message({command, args, output, exit_code}) do
    """
    [Pagefindex] Failed with exit code #{exit_code}
    Command: #{Enum.join([command | args], " ")}
    Output:

    #{output}
    """
  end

  defp do_format_success_message([]), do: "No output"
  defp do_format_success_message([line]), do: line
  defp do_format_success_message([first, second]), do: "#{first} and #{second}"

  defp do_format_success_message(lines) do
    [last | first] = Enum.reverse(lines)

    first =
      first
      |> Enum.reverse()
      |> Enum.join(", ")

    "#{first}, and #{last}"
  end

  defp maybe_check_version(resolved, config, mode, opts) do
    if Keyword.get(opts, :validate, true) and version_check?(config, mode) do
      check_version(resolved, config.version)
    else
      {:ok, resolved}
    end
  end

  # `:bun`, `:pnpm`, `:npm`, and managed `:local` run exactly the requested version.
  defp version_check?(config, mode) when mode in [:global, :path, :command] do
    case {Map.get(config, :version, :latest), Map.get(config, :version_check)} do
      {:latest, _} -> false
      {_, nil} -> mode != :command
      {_, check} -> check
    end
  end

  defp version_check?(_config, _mode), do: false

  defp check_version({command, args} = resolved, version) do
    with {:ok, found} <- do_pagefind_version(command, args) do
      case version_compatibility(found, version) do
        :ok ->
          {:ok, resolved}

        {:warn, message} ->
          Logger.warning(message)
          {:ok, resolved}

        {:error, message} ->
          {:error, message}
      end
    end
  end

  defp version_compatibility(_found, :latest), do: :ok

  defp version_compatibility(found, requirement) when is_binary(requirement) do
    found_version = Version.parse!(found)
    req_version = Version.parse!(requirement)

    cond do
      found_version.major != req_version.major ->
        {:error,
         "pagefind major version #{found_version.major} does not match required major version #{req_version.major}"}

      Version.compare(found_version, req_version) == :lt ->
        {:error, "pagefind version #{found} is older than required version #{requirement}"}

      Version.compare(found_version, req_version) == :gt ->
        {:warn, "pagefind version #{found} is newer than configured version #{requirement}"}

      true ->
        :ok
    end
  end

  defp pagefind_with_version(base, :latest), do: [base]
  defp pagefind_with_version(base, version) when is_binary(version), do: ["#{base}@#{version}"]

  defp filter_site_args(args), do: filter_site_args(args, [])

  defp filter_site_args([], new), do: Enum.reverse(new)
  defp filter_site_args(["--site", _next | old], new), do: filter_site_args(old, new)
  defp filter_site_args(["-s", _next | old], new), do: filter_site_args(old, new)
  defp filter_site_args([arg | old], new), do: filter_site_args(old, [arg | new])

  defp resolve_auto_run_with(config, opts) do
    case try_package_manager_run_with(config) do
      {:ok, result} -> {:ok, result}
      :not_found -> try_fallback_run_with(config, opts)
    end
  end

  defp try_package_manager_run_with(config) do
    cond do
      file_exists?("bun.lockb") and find_executable("bunx") ->
        {:ok, {"bunx", pagefind_with_version("pagefind", config.version)}}

      file_exists?("pnpm-lock.yaml") and find_executable("pnpx") ->
        {:ok, {"pnpx", pagefind_with_version("pagefind", config.version)}}

      file_exists?("package-lock.json") and find_executable("npx") ->
        {:ok, {"npx", pagefind_with_version("pagefind", config.version)}}

      true ->
        :not_found
    end
  end

  defp try_fallback_run_with(config, opts) do
    case resolve_global_run_with(config, opts) do
      {:ok, result} -> {:ok, result}
      {:error, _} -> resolve_local_run_with(config, opts)
    end
  end

  defp resolve_global_run_with(config, opts) do
    case find_global_pagefind() do
      {:ok, binary} -> maybe_check_version({binary, []}, config, :global, opts)
      {:error, reason} -> {:error, reason}
    end
  end

  defp find_global_pagefind do
    case find_executable("pagefind") do
      nil -> {:error, "pagefind not found in PATH"}
      binary -> {:ok, binary}
    end
  end

  defp run_command(command, args) do
    case cmd(command, args, stderr_to_stdout: true) do
      {output, 0} -> {:ok, output}
      {output, exit_code} -> {:error, {command, args, output, exit_code}}
    end
  end

  defp resolve_run_with(config, opts \\ []) do
    case config.run_with do
      value when value in [nil, :auto] ->
        resolve_auto_run_with(config, opts)

      :bun ->
        {:ok, {"bunx", pagefind_with_version("pagefind", config.version)}}

      :pnpm ->
        {:ok, {"pnpx", pagefind_with_version("pagefind", config.version)}}

      :npm ->
        {:ok, {"npx", pagefind_with_version("pagefind", config.version)}}

      :global ->
        resolve_global_run_with(config, opts)

      # coveralls-ignore-next-line
      :local ->
        resolve_local_run_with(config, opts)

      {:command, [command | args]} ->
        maybe_check_version({command, args}, config, :command, opts)
    end
  end

  defp parse_version({output, 0}) do
    trimmed = String.trim(output)

    case Regex.run(~r/(?:pagefind )?(\d+\.\d+\.\d+)/, trimmed, capture: :all_but_first) do
      [version] -> {:ok, version}
      _ -> {:error, "could not parse version from: #{inspect(trimmed)}"}
    end
  end

  defp parse_version({output, _}) do
    {:error, "failed to get version: #{output}"}
  end

  defp do_pagefind_version(command, args) do
    command
    |> cmd(Enum.concat(args, ["--version"]), stderr_to_stdout: true)
    |> parse_version()
  end

  # coveralls-ignore-start

  defp resolve_local_run_with(config, opts) do
    case ensure_local_pagefind(config.version) do
      {:ok, %{binary: path}} ->
        mode = if Installer.managed?(), do: :local, else: :path
        maybe_check_version({path, []}, config, mode, opts)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ensure_local_pagefind(version) do
    config = version |> local_version() |> Installer.config()

    if file_exists?(config.binary) do
      {:ok, config}
    else
      config
      |> Installer.download()
      |> Installer.install()
    end
  end

  # The soft-deprecated `:path` location is unversioned, so looking up the latest release
  # would have no effect.
  defp local_version(:latest) do
    if Installer.managed?(), do: Installer.latest_version(), else: :latest
  end

  defp local_version(version), do: version

  # coveralls-ignore-stop
end
