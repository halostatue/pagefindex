# Pagefindex

[![Hex Version](https://img.shields.io/hexpm/v/pagefindex?style=for-the-badge "Hex Version")](https://hex.pm/packages/mdex_custom_heading_id)
[![Hex Docs](https://img.shields.io/badge/hex-docs-lightgreen.svg?style=for-the-badge "Hex Docs")](https://hexdocs.pm/pagefindex)
[![Apache 2.0](https://img.shields.io/hexpm/l/pagefindex?style=for-the-badge&label=licence "Apache 2.0")](https://github.com/halostatue/mdex_custom_heading_id/blob/main/LICENCE.md)
![Coverage](https://img.shields.io/coverallsCoverage/github/halostatue/pagefindex?style=for-the-badge "Coverage")

- code :: <https://github.com/halostatue/pagefindex>
- issues :: <https://github.com/halostatue/pagefindex/issues>

Runs [Pagefind](https://pagefind.app) search indexing for static sites. Works
as a [Tableau][tableau] extension or standalone via Mix task.

## Installation

Add `pagefindex` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:pagefindex, "~> 1.0"}
  ]
end
```

Documentation is found on [HexDocs][docs].

## Usage

### As Tableau Extension

Enable in your Tableau configuration:

```elixir
config :tableau, Pagefindex.Tableau,
  enabled: true
```

### Manual Indexing

Run the Mix task to index your site:

```console
mix pagefind
mix pagefind --site=dist
mix pagefind --run-with=bun
mix pagefind --use-version=1.6.0
mix pagefind --version
```

The extension automatically detects your package manager (`bun`, `pnpm`,
`npm`) and runs the appropriate Pagefind command. See the
[module documentation][docs] for configuration options.

Arguments not recognized by Pagefindex are passed through to Pagefind:

```console
mix pagefind --max-fragments 1000
```

### Pagefind Versions

Pagefindex works with any Pagefind 1.x release, but some Pagefind features
need a minimum version:

- Pagefind 1.5.0 is required for the [Component UI][component-ui].
- Pagefind 1.6.0 is required for `--max-fragments`.

When running a local installation (`run_with: :local`), the default
`version: :latest` resolves the newest Pagefind release from the GitHub
releases API. The result is saved to `pagefind-latest` in the install
directory and reused for 24 hours. If the lookup fails or is rate limited,
Pagefindex uses the saved version even if it has expired, then the version
Pagefindex was released against. Set `GITHUB_TOKEN` to raise the API rate
limit on shared CI runners. Set `:version` for reproducible builds.

A pinned `:version` is checked against `pagefind --version` for `:global` and
`:path` binaries, and for `{:command, args}` with `version_check: true`. Set
`version_check: false` (or pass `--no-version-check`) to skip the check.

### Local Installation

A local installation downloads Pagefind into versioned directories
(`pagefind-<version>-<target>/`) under the install directory, `_build/` by
default.

```elixir
config :pagefindex,
  install_dir: "priv/pagefind",
  latest_ttl: 3600
```

- `:install_dir`: Base directory for downloaded binaries and the
  `pagefind-latest` file.
- `:latest_ttl`: Seconds before `pagefind-latest` is refreshed (default
  `86400`). `0` checks on every run (once per VM).

`config :pagefindex, :path` is soft-deprecated. It names a directory holding
an unversioned `pagefind` binary: Pagefindex downloads into it only when the
binary is missing and never updates it (a pinned `:version` is checked; see
`:version_check`). A future 1.x release will warn when `:path` is set, and 2.0
will remove it. Use `:install_dir` for managed installs; use
`run_with: :global` or `run_with: {:command, [...]}` for a system-installed
binary. `:install_dir` takes precedence when both are set.

### Search UI

Pagefind writes its search UI assets alongside the index in `pagefind/` in
your site output. Since Pagefind 1.5, the [Component UI][component-ui] is the
recommended UI. The older Default UI (`pagefind-ui.js`) and Modular UI are
still supported.

Add the stylesheet, the script, and a search component to your layout:

```html
<link href="/pagefind/pagefind-component-ui.css" rel="stylesheet">
<script src="/pagefind/pagefind-component-ui.js" type="module"></script>

<pagefind-modal-trigger></pagefind-modal-trigger>
<pagefind-modal></pagefind-modal>
```

Use `<pagefind-searchbox></pagefind-searchbox>` instead for a drop-down search
box, or assemble your own UI from the individual components. These assets
exist only after Pagefind has indexed the site, so search does not work until
the first indexing run completes.

## Semantic Versioning

Pagefindex follows [Semantic Versioning 2.0][semver].

[docs]: https://hexdocs.pm/pagefindex
[component-ui]: https://pagefind.app/docs/search-ui/
[hexpm]: https://hex.pm/packages/pagefindex
[licence]: https://github.com/halostatue/pagefindex/blob/main/LICENCE.md
[mdex]: https://hex.pm/packages/mdex
[posts]: https://hexdocs.pm/tableau/Tableau.PostExtension.html
[semver]: https://semver.org/
[tableau]: https://hex.pm/packages/tableau
