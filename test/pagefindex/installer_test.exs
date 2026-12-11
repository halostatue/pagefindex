defmodule Pagefindex.InstallerTest do
  use ExUnit.Case, async: false

  alias Pagefindex.Installer

  @unix_tarball "test/fixtures/pagefind-unix.tar.gz"
  @windows_tarball "test/fixtures/pagefind-windows.tar.gz"

  setup do
    on_exit(fn ->
      Application.delete_env(:pagefindex, :path)
      Application.delete_env(:pagefindex, :req_options)
    end)

    :ok
  end

  describe "config/1" do
    test "resolves version from binary string" do
      config = Installer.config("1.3.0")
      assert config[:version] == "1.3.0"
    end

    test "resolves version from :latest atom" do
      config = Installer.config(version: :latest)
      assert config[:version] == Installer.fallback_version()
    end

    test "defaults to latest version when not specified" do
      config = Installer.config(%{})
      assert config[:version] == Installer.fallback_version()
    end

    test "preserves existing version" do
      config = Installer.config(%{version: "1.2.0"})
      assert config[:version] == "1.2.0"
    end

    test "resolves OS type from system" do
      config = Installer.config(%{})
      assert config[:os_type] == :os.type()
    end

    test "preserves existing OS type" do
      config = Installer.config(%{os_type: {:unix, :linux}})
      assert config[:os_type] == {:unix, :linux}
    end

    test "resolves target architecture for current system" do
      config = Installer.config(%{})

      assert config[:target_arch] =~
               ~r/^(x86_64|aarch64)-(apple-darwin|unknown-linux-musl|pc-windows-msvc)$/
    end

    test "preserves existing target architecture" do
      config = Installer.config(%{target_arch: "x86_64-apple-darwin"})
      assert config[:target_arch] == "x86_64-apple-darwin"
    end

    test "raises on unsupported OS" do
      assert_raise RuntimeError, ~r/Unsupported OS/, fn ->
        Installer.config(%{os_type: {:unix, :freebsd}})
      end
    end

    test "resolves binary path from custom binary" do
      config = Installer.config(%{binary: "/custom/path/pagefind"})
      assert config[:dir] == "/custom/path"
      assert config[:binary] == "/custom/path/pagefind"
    end

    @tag :tmp_dir
    test "resolves binary path with custom base path", %{tmp_dir: tmp_dir} do
      Application.put_env(:pagefindex, :path, tmp_dir)

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})
      expected_path = Path.join(tmp_dir, "pagefind")

      assert config[:binary] == expected_path
      assert config[:dir] == tmp_dir
    end

    test "adds .exe extension on Windows" do
      config =
        Installer.config(%{
          version: "1.3.0",
          os_type: {:win32, :nt},
          target_arch: "x86_64-pc-windows-msvc"
        })

      assert String.ends_with?(config[:binary], "pagefind.exe")
    end

    test "resolves download URL" do
      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      expected_url =
        "https://github.com/Pagefind/pagefind/releases/download/v1.3.0/pagefind-v1.3.0-x86_64-apple-darwin.tar.gz"

      assert config[:url] == expected_url
    end

    test "preserves existing URL" do
      config = Installer.config(%{url: "https://custom.url/pagefind.tar.gz"})
      assert config[:url] == "https://custom.url/pagefind.tar.gz"
    end
  end

  describe "fetch_latest_version/1" do
    setup do
      Application.put_env(:pagefindex, :req_options, plug: {Req.Test, Installer})
      on_exit(fn -> Application.delete_env(:pagefindex, :req_options) end)
    end

    test "strips the v prefix from tag_name" do
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "v1.7.0"}))
      assert {:ok, "1.7.0"} = Installer.fetch_latest_version()
    end

    test "accepts an unprefixed tag_name" do
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "1.7.0"}))
      assert {:ok, "1.7.0"} = Installer.fetch_latest_version()
    end

    test "sends GitHub API headers" do
      Req.Test.stub(Installer, fn conn ->
        assert ["pagefindex"] = Plug.Conn.get_req_header(conn, "user-agent")
        assert ["application/vnd.github+json"] = Plug.Conn.get_req_header(conn, "accept")
        assert conn.request_path == "/repos/Pagefind/pagefind/releases/latest"
        Req.Test.json(conn, %{"tag_name" => "v1.7.0"})
      end)

      assert {:ok, "1.7.0"} = Installer.fetch_latest_version()
    end

    test "rejects a non-release tag" do
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "v1.7.0-beta.1"}))
      assert {:error, "unexpected release tag" <> _} = Installer.fetch_latest_version()
    end

    test "rejects a response without tag_name" do
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"message" => "Not Found"}))
      assert {:error, "no tag_name" <> _} = Installer.fetch_latest_version()
    end

    test "reports rate limiting (403)" do
      Req.Test.stub(Installer, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("x-ratelimit-remaining", "0")
        |> Plug.Conn.put_status(403)
        |> Req.Test.json(%{"message" => "API rate limit exceeded"})
      end)

      assert {:error, "GitHub API rate limited"} = Installer.fetch_latest_version()
    end

    test "reports other 403s as HTTP errors" do
      Req.Test.stub(Installer, &Plug.Conn.send_resp(&1, 403, ""))
      assert {:error, "HTTP 403"} = Installer.fetch_latest_version()
    end

    test "reports rate limiting (429)" do
      Req.Test.stub(Installer, &Plug.Conn.send_resp(&1, 429, ""))
      assert {:error, "GitHub API rate limited"} = Installer.fetch_latest_version()
    end

    test "reports other HTTP errors" do
      Req.Test.stub(Installer, &Plug.Conn.send_resp(&1, 500, ""))
      assert {:error, "HTTP 500"} = Installer.fetch_latest_version()
    end

    test "reports transport errors" do
      Req.Test.stub(Installer, &Req.Test.transport_error(&1, :econnrefused))
      assert {:error, "request failed" <> _} = Installer.fetch_latest_version()
    end
  end

  describe "latest_version/0" do
    @describetag :tmp_dir

    setup %{tmp_dir: tmp_dir} do
      key = {Installer, :latest_version}
      previous = :persistent_term.get(key, nil)
      :persistent_term.erase(key)
      Application.put_env(:pagefindex, :install_dir, tmp_dir)
      Application.put_env(:pagefindex, :req_options, plug: {Req.Test, Installer})

      on_exit(fn ->
        Application.delete_env(:pagefindex, :install_dir)
        Application.delete_env(:pagefindex, :latest_ttl)
        Application.delete_env(:pagefindex, :req_options)
        if previous, do: :persistent_term.put(key, previous), else: :persistent_term.erase(key)
      end)

      %{latest_file: Path.join(tmp_dir, "pagefind-latest")}
    end

    test "fetches once per VM and writes the latest file", %{latest_file: file} do
      test_pid = self()

      Req.Test.stub(Installer, fn conn ->
        send(test_pid, :fetched)
        Req.Test.json(conn, %{"tag_name" => "v1.7.0"})
      end)

      assert Installer.latest_file() == file
      assert Installer.latest_version() == "1.7.0"
      assert Installer.latest_version() == "1.7.0"
      assert_received :fetched
      refute_received :fetched
      assert File.read!(file) == "1.7.0\n"
    end

    test "uses a fresh latest file without fetching", %{latest_file: file} do
      File.write!(file, "1.6.5\n")
      Req.Test.stub(Installer, fn _conn -> flunk("unexpected request") end)

      assert Installer.latest_version() == "1.6.5"
    end

    test "refreshes an expired latest file", %{latest_file: file} do
      File.write!(file, "1.6.5\n")
      File.touch!(file, System.os_time(:second) - 90_000)
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "v1.7.0"}))

      assert Installer.latest_version() == "1.7.0"
      assert File.read!(file) == "1.7.0\n"
    end

    test "honours :latest_ttl", %{latest_file: file} do
      Application.put_env(:pagefindex, :latest_ttl, 0)
      File.write!(file, "1.6.5\n")
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "v1.7.0"}))

      assert Installer.latest_version() == "1.7.0"
    end

    test "falls back to an expired latest file when the lookup fails", %{latest_file: file} do
      File.write!(file, "1.6.5\n")
      File.touch!(file, System.os_time(:second) - 90_000)
      Req.Test.stub(Installer, &Plug.Conn.send_resp(&1, 429, ""))

      {version, log} = ExUnit.CaptureLog.with_log(&Installer.latest_version/0)

      assert version == "1.6.5"
      assert log =~ "GitHub API rate limited"
      assert log =~ "using v1.6.5"
      assert File.read!(file) == "1.6.5\n"
    end

    test "falls back to the release version without a latest file" do
      Req.Test.stub(Installer, &Req.Test.transport_error(&1, :nxdomain))

      {version, log} = ExUnit.CaptureLog.with_log(&Installer.latest_version/0)

      assert version == Installer.fallback_version()
      assert log =~ "using v#{Installer.fallback_version()}"
    end

    test "ignores an unparseable latest file", %{latest_file: file} do
      File.write!(file, "not a version\n")
      Req.Test.stub(Installer, &Req.Test.json(&1, %{"tag_name" => "v1.7.0"}))

      assert Installer.latest_version() == "1.7.0"
      assert File.read!(file) == "1.7.0\n"
    end
  end

  describe "install location" do
    @describetag :tmp_dir

    setup do
      on_exit(fn -> Application.delete_env(:pagefindex, :install_dir) end)
    end

    test ":install_dir holds versioned directories", %{tmp_dir: tmp_dir} do
      Application.put_env(:pagefindex, :install_dir, tmp_dir)

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert config[:binary] ==
               Path.join([tmp_dir, "pagefind-1.3.0-x86_64-apple-darwin", "pagefind"])

      assert Installer.managed?()
    end

    test ":path is unversioned and unmanaged", %{tmp_dir: tmp_dir} do
      Application.put_env(:pagefindex, :path, tmp_dir)

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert config[:binary] == Path.join(tmp_dir, "pagefind")
      refute Installer.managed?()
    end

    test ":install_dir takes precedence over :path", %{tmp_dir: tmp_dir} do
      Application.put_env(:pagefindex, :path, Path.join(tmp_dir, "legacy"))
      Application.put_env(:pagefindex, :install_dir, tmp_dir)

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert config[:dir] == Path.join(tmp_dir, "pagefind-1.3.0-x86_64-apple-darwin")
      assert Installer.managed?()
    end

    test "defaults to managed" do
      assert Installer.managed?()
      assert Installer.latest_file() =~ ~r{_build/pagefind-latest$}
    end
  end

  describe "download/1" do
    test "skips download when data is already present" do
      config = %{data: "existing_data", version: "1.3.0", target_arch: "x86_64-apple-darwin"}
      result = Installer.download(config)

      assert result == config
    end

    test "downloads the archive without decoding it" do
      Application.put_env(:pagefindex, :req_options, plug: {Req.Test, Installer}, retry: false)
      tarball_data = File.read!(@unix_tarball)

      Req.Test.stub(Installer, fn conn ->
        assert conn.request_path ==
                 "/Pagefind/pagefind/releases/download/v1.3.0/pagefind-v1.3.0-x86_64-apple-darwin.tar.gz"

        conn
        |> Plug.Conn.put_resp_content_type("application/gzip")
        |> Plug.Conn.send_resp(200, tarball_data)
      end)

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert %{data: ^tarball_data} = Installer.download(config)
    end

    test "returns an error for a non-200 response" do
      Application.put_env(:pagefindex, :req_options, plug: {Req.Test, Installer}, retry: false)
      Req.Test.stub(Installer, &Plug.Conn.send_resp(&1, 404, ""))

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert {:error, "HTTP 404"} = Installer.download(config)
    end

    test "returns an error on transport failure" do
      Application.put_env(:pagefindex, :req_options, plug: {Req.Test, Installer}, retry: false)
      Req.Test.stub(Installer, &Req.Test.transport_error(&1, :timeout))

      config = Installer.config(%{version: "1.3.0", target_arch: "x86_64-apple-darwin"})

      assert {:error, "Download failed: " <> _} = Installer.download(config)
    end
  end

  describe "install/1" do
    @describetag :tmp_dir
    test "propagates error tuples" do
      result = Installer.install({:error, "some error"})
      assert result == {:error, "some error"}
    end

    test "extracts and installs pagefind binary", %{tmp_dir: tmp_dir} do
      tarball_data = File.read!(@unix_tarball)

      config = %{
        data: tarball_data,
        binary: Path.join(tmp_dir, "pagefind"),
        dir: tmp_dir
      }

      assert {:ok, ^config} = Installer.install(config)
      assert File.exists?(config[:binary])
      assert File.read!(config[:binary]) =~ "fake pagefind binary"

      stat = File.stat!(config[:binary])
      assert Bitwise.band(stat.mode, 0o111) != 0
    end

    test "extracts and installs pagefind.exe binary on Windows", %{tmp_dir: tmp_dir} do
      tarball_data = File.read!(@windows_tarball)

      config = %{
        data: tarball_data,
        binary: Path.join(tmp_dir, "pagefind.exe"),
        dir: tmp_dir
      }

      assert {:ok, ^config} = Installer.install(config)
      assert File.exists?(config[:binary])
      assert File.read!(config[:binary]) =~ "fake pagefind.exe binary"
    end

    test "overwrites existing binary", %{tmp_dir: tmp_dir} do
      binary_path = Path.join(tmp_dir, "pagefind")
      File.write!(binary_path, "old content")

      tarball_data = File.read!(@unix_tarball)

      config = %{
        data: tarball_data,
        binary: binary_path,
        dir: tmp_dir
      }

      assert {:ok, ^config} = Installer.install(config)
      assert File.read!(binary_path) =~ "fake pagefind binary"
    end

    test "returns error when pagefind binary not found in archive", %{tmp_dir: tmp_dir} do
      empty_tar = Path.join(tmp_dir, "empty.tar.gz")
      :ok = :erl_tar.create(empty_tar, [], [:compressed])
      tarball_data = File.read!(empty_tar)

      config = %{
        data: tarball_data,
        binary: Path.join(tmp_dir, "pagefind"),
        dir: tmp_dir
      }

      assert {:error, "pagefind binary not found in archive"} = Installer.install(config)
    end

    test "returns error when tar extraction fails", %{tmp_dir: tmp_dir} do
      config = %{
        data: "invalid tar data",
        binary: Path.join(tmp_dir, "pagefind"),
        dir: tmp_dir
      }

      assert {:error, error_msg} = Installer.install(config)
      assert error_msg =~ "Failed to extract archive:"
    end
  end

  describe "integration tests" do
    test "full config resolution pipeline" do
      config = Installer.config(%{version: "1.2.0", os_type: {:unix, :darwin}})

      assert config[:version] == "1.2.0"
      assert config[:os_type] == {:unix, :darwin}
      assert config[:target_arch] =~ ~r/(aarch64|x86_64)-apple-darwin/
      assert config[:binary]
      assert config[:dir]
      assert config[:url] =~ "v1.2.0"
    end

    @tag :tmp_dir
    test "end-to-end install with custom path", %{tmp_dir: tmp_dir} do
      Application.put_env(:pagefindex, :path, tmp_dir)

      tarball_data = File.read!(@unix_tarball)

      config =
        %{version: "1.3.0"}
        |> Installer.config()
        |> Map.put(:data, tarball_data)

      assert {:ok, result} = Installer.install(config)
      assert File.exists?(result[:binary])
      assert File.read!(result[:binary]) =~ "fake pagefind binary"
    end
  end
end
