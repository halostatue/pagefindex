# Pagefindex Changelog

## 1.1.0 / 2026-12-11

- Updated the default local Pagefind version to 1.6.0. Documented the
  [Component UI][component-ui] (Pagefind 1.5.0+), `--max-fragments` (Pagefind
  1.6.0+), and minimum Pagefind versions for each.

- With `run_with: :local`, `version: :latest` now resolves the newest Pagefind
  release from the GitHub releases API. The result is cached in
  `pagefind-latest` in the install directory for
  `config :pagefindex, :latest_ttl` seconds (default 86400). If the lookup
  fails or is rate limited, the expired cached version is used, then the
  version Pagefindex was released against. `GITHUB_TOKEN` is sent when set.

- Added `config :pagefindex, :install_dir` as the base directory for
  downloaded Pagefind binaries and `pagefind-latest`.

- Soft-deprecated `config :pagefindex, :path`. It is an unversioned directory
  whose binary is never updated, and it disables the latest-version lookup. A
  future 1.x release will warn when it is set, and 2.0 will remove it. Use
  `:install_dir`, `run_with: :global`, or `run_with: {:command, [...]}`.

- Added the `version_check` option, plus `--version-check` and
  `--no-version-check` for `mix pagefind`. It compares a pinned `:version`
  against `--version` output for `:global` and `:path` binaries by default,
  and for `{:command, args}` when `true`.

- Replaced `:httpc` with [Req][req] for downloads and release lookups. This
  fixes a crash in local installation when `:telemetry` was not available.

- Fixed `mix pagefind --version` reporting the package manager's version
  instead of Pagefind's for `:bun`, `:pnpm`, `:npm`, and `{:command, args}`.

- Fixed `mix pagefind` and the Tableau extension crashing on errors that
  aren't Pagefind exit failures, such as `"pagefind not found in PATH"`,
  version mismatches, and download failures. These now follow `on_error` in
  Tableau and exit with status 1 in `mix pagefind`.

## 1.0.4 / 2026-05-13

- Fixed a typo found by [@christhekeele][christhekeele] and originally fixed
  in [#9][pr-9].

## 1.0.3 / 2026-03-02

- Fixed `run_with: :auto` to ensure that `bunx`, `pnpx`, or `npx` exist before
  trying to use a detected package manager. This improves execution in a
  Docker or CI context.

- Fall back to local installation if no usable package manager is found or a
  global installation is not found.

- Fixed a bug with local installation on the use of `:latest`.

## 1.0.2 / 2026-02-24

- Fixed an issue with local installation.
- Fixed a documentation issue with the Tableau extension and the mix task.
- Fixed latest version resolution with the mix task.

## 1.0.1 / 2026-01-26

- Added [usage rules](usage-rules.md) for use with [`usage_rules`][urules].

  The usage rules were built with the assistance of [Kiro][kiro].

## 1.0.0 / 2025-12-30

- Initial release.

[pr-9]: https://github.com/halostatue/pagefindex/pull/9
[christhekeele]: https://github.com/christhekeele
[component-ui]: https://pagefind.app/docs/search-ui/
[kiro]: https://kiro.dev
[req]: https://hex.pm/packages/req
[urules]: https://github.com/ash-project/usage_rules
