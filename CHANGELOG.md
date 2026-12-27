# Changelog

## 0.6.0 - 2026-12-27

Late-2026 Salesforce Agent Script parity (`subagent` keyword, LSP semantic tokens, DX root markers) and in-editor publishing and MCP action generation through the Salesforce CLI.

### Added

- `:AgentScriptPublish[!] [name] [source-type=Bot]` wraps `sf agent publish authoring-bundle --api-name <name>` using the existing bundle discovery, `target_org`, Windows `run.js` resolution, and `--json` decoding. `!` passes `--skip-retrieve`, and `source-type=Bot` passes `--source-type Bot` with strict flag allowlisting so arbitrary CLI tokens are rejected before spawning `sf`.
- Publish compile failures feed `sf`'s JSON error envelope into `sf.diagnostics()` to populate buffer diagnostics (`sf agent publish`) and quickfix entries, and a clean publish clears both. Uses `PUBLISH_TIMEOUT_MS = 180000` (3 minutes) and refuses concurrent publishes of the same bundle.
- `:AgentScriptMcpActions [key=value ...]` and non-interactive `require('agentscript-nvim.sf').mcp_actions(opts, on_done)` wrap `sf agent mcp asset afscript` to inject MCP server tool action blocks into an authoring bundle. Accepts `mcp-server-id`, repeatable `tool` / `asset-id`, optional `subagent` (auto-inferred from the enclosing `subagent <name>:` or `start_agent <name>:` block at the cursor), and optional `bundle`. Prompts via `vim.ui.input` only for omitted required arguments in interactive calls.
- After `:AgentScriptMcpActions` writes to the local `.agent` file, clean buffers reload automatically via `:checktime`; modified buffers skip reload and warn so unsaved edits are never clobbered.
- `:AgentScriptMcpList [mcp-server-id]` browses org MCP servers (`sf agent mcp list --json`) and allowlisted tools (`sf agent mcp asset list --json`) via `vim.ui.select`, then injects the selected tool into the current authoring bundle and subagent without typing IDs.
- `:AgentScriptTestRun [name] [wait=N] [test-runner=agentforce-studio|testing-center]` runs `sf agent test run --json` (or picks from `sf agent test list --json` when `[name]` is omitted), parses both Agentforce Studio (`testScorerResults`) and legacy Testing Center (`testResults`) failures into inline diagnostics (`agentscript-sf-test`) and quickfix entries, and blocks concurrent runs of the same test.
- `:AgentScriptPreviewEnd [name]` explicitly ends an active (or still-starting) preview session and closes its split without double-ending on wipeout.
- Opt-in `validate_on_save = true` option in `setup()` runs `:AgentScriptValidate` on `BufWritePost` for authoring bundle buffers while silently skipping loose `.agent` files.
- `install.verify()` records whether the language server advertises `semanticTokensProvider` in `agentscript-nvim-state.json` (`semanticTokens`).
- `:checkhealth agentscript-nvim` checks both active `agentscript` LSP clients and managed install state for `semanticTokensProvider`, reporting Tree-sitter as optional when LSP semantic tokens are available instead of nudging users to install a C compiler.
- Offline tests across Windows and Linux covering `subagent` cursor-block inference (including indentation and comments), `:AgentScriptPublish` argv/allowlisting/diagnostics/concurrent guard/timeout, `:AgentScriptMcpActions` reload and modified-buffer safety, `root_markers` order, `subagent` syntax and tree-sitter guards, and `:checkhealth` semantic-token output.

### Changed

- `syntax/agentscript.vim`: added `subagent` to `agentscriptBlock` while keeping `topic` for backward compatibility with older scripts; `@subagent.*` references highlight under `agentscriptRef`.
- `lsp/agentscript.lua`: updated `root_markers` to `{ 'sfdx-project.json', 'package.json', '.git' }` so Salesforce DX projects without a root `package.json` anchor the LSP workspace cleanly.
- `lua/agentscript-nvim/treesitter.lua`: added guarded `'"subagent" @keyword'` to `EXTRA_HIGHLIGHTS` (appended only when `node-types.json` defines it) and accepted either `subagent` or `topic` in verification snippets so `:AgentScriptTSBuild` works across newer and legacy grammar packages.

## 0.5.0 - 2026-11-01

- Confirm timed-out process-tree termination before cleanup or unlocking. Retain
  staging and the lock if termination cannot be confirmed. Reject malformed active
  pointers without overwriting them, and validate LSP capabilities and output size.

- Install language servers into separate versioned directories and atomically
  select them only after verification. Failed upgrades and offline checks keep
  the current server instead of mutating it or downgrading to the historical pin.
- Add `:AgentScriptRollback`, which verifies the previous installation before
  switching back. Existing clients and explicit command overrides are preserved.
- Serialize installs and rollbacks across Neovim processes. Bound npm installs
  to two minutes and show rejected upgrades and lock recovery guidance in health checks.
- Add offline failure-path tests on Windows and Linux, including legacy installs,
  failed activation, cross-process locking and rollback verification.

## 0.4.0 — 2026-09-27

Validate and preview an authoring bundle against your org without leaving
Neovim. Both commands go through the Salesforce CLI and need an authenticated
org: `sf agent validate authoring-bundle` compiles on the org, not locally,
so there is no offline mode.

### Added

- `:AgentScriptValidate [name]` runs `sf agent validate authoring-bundle` in
  the background for the current buffer's bundle (or the named one) and puts
  the compile errors on the right line and column as diagnostics (source
  `sf agent validate`) and in the quickfix list. A clean compile clears both,
  and running it again replaces its quickfix list instead of stacking a new
  one. If you validate again before sf answers, only the latest run's result
  is shown. Positions come from `data.errors` in sf's JSON, with the
  `[Ln X, Col Y]` suffixes in its message as a fallback.
- Both commands complete `[name]` from the bundles in the project's
  package directories.
- `:AgentScriptPreview[!] [name]` starts `sf agent preview` with simulated
  actions (live with `!`) and opens a split to chat in. `<CR>` sends the
  prompt. Closing the split or quitting Neovim ends the session and prints
  where sf saved the traces; quitting waits up to 10 seconds for that. One
  session per bundle in each project; running it again jumps to the open
  split. Both commands, run in the chat, act on its bundle. Preview needs
  Agentforce turned on in the org, and a start that times out says so.
- `target_org` option in `setup()`, passed as `--target-org`. Unset, sf uses
  its default org.
- `:checkhealth agentscript-nvim` has an sf section: the sf version and
  whether `sf agent validate authoring-bundle` exists, checked with the same
  command line the commands use.

### Notes

- sf reports 0-based lines and counts columns in characters. Both are
  converted, so errors after non-ASCII text and in CRLF files land on the
  right column.
- sf validates the file on disk. Validating a modified buffer warns first.
- On Windows the commands run sf's own `bin/run.js` with node rather than
  the `sf.cmd` shim, because cmd.exe cuts an argument at its first newline.
  A multi-line prompt reaches the agent intact.
- The bundle is found from the buffer's path,
  `aiAuthoringBundles/<Name>/<Name>.agent` next to `<Name>.bundle-meta.xml`, and
  sf runs from the directory holding `sfdx-project.json`.

## 0.3.0 — 2026-09-25

The grammar gets the same treatment the server got in 0.2.0.
`:AgentScriptTSBuild` always built `@sf-agentscript/parser-tree-sitter@2.7.2`
(2026-07-21), while upstream moved on to 3.2.1 (2026-08-20), which parses
`escalate`, `render`, `show_and_return` and slice expressions. Under 2.7.2 a
plain `escalate` parses as an ERROR node and highlights as a variable.

### Added

- `:AgentScriptTSBuild` resolves the currently published grammar
  (`npm view`), builds it and verifies it before moving it into place: the
  parser loads under a scratch language name, its `highlights.scm` compiles
  against it, and an `escalate` snippet from upstream's corpus parses without
  an ERROR node. The build runs in the background.
- If the published grammar fails to download, compile or verify, a parser
  that is already built is kept and the rejection is recorded for
  `:checkhealth`. The pinned 2.7.2 is built only when there is nothing to
  keep (`fallback`). With the registry unreachable the same rule applies, and
  2.7.2 comes from npm's cache (`npm pack --offline`, `pinned-offline`).
- `:AgentScriptTSBuild <version>` builds one exact version, skipping
  resolution. It never falls back: if the version does not build or verify,
  the working parser stays in place.
- `:AgentScriptTSBuild` is a no-op when the published version is already
  built; `:AgentScriptTSBuild!` rebuilds it.
- Build outcome recorded in `ts-state.json` (`version`,
  `path = current|fallback|pinned-offline|requested`, `verified`, `reason`,
  `builtAt`, and `rejected` after a failed update); `:checkhealth
  agentscript-nvim` reports it, e.g.
  `tree-sitter grammar: 3.2.1 via current path, verification passed`, and
  warns on `fallback`, `pinned-offline` and a rejected update. Parsers built
  by 0.2.0 still load and are reported as version unknown.
- Keyword captures for `escalate`, `render`, `show_and_return`, `when`, `is`,
  `is not` and `not`, which upstream's `highlights.scm` leaves uncaptured.
  Each is appended only if the built grammar defines the node, so older
  grammars still get a query that compiles.
- `escalate`, `render` and `show_and_return` in the fallback regex syntax.
- `tests/fixtures/v3.agent` and `v3-keywords.agent`, and a rewritten
  `test_treesitter.lua` that builds the real 3.2.1 and 2.7.2 grammars with
  resolution stubbed out. CI now runs it and `test_lsp`.

### Changed

- Parsers are written to `parser/agentscript-<version>.<so|dll>` and their
  queries to `runtime/<version>/`. Windows won't overwrite or delete a loaded
  library, and a session keeps the queries of the parser it loaded, so a
  rebuild never changes what a running Neovim is using. The build message
  asks for a restart when the session already loaded a different parser.
  Old files are removed by a later `:AgentScriptTSBuild`, including one
  with nothing to rebuild, once nothing holds them.
- Build failures show one line: npm's relevant error, or the compiler's
  first `error:` line, instead of the full output.
- `:AgentScriptTSBuild` no longer blocks the editor. Downloads and the
  compiler have timeouts, and only one build runs per session.

### Fixed

- The 15s `npm view` timeout did not hold on Windows: it killed `cmd.exe`,
  and the result then waited for npm's own node process to give up (about
  70s with no network). It now settles on time and kills the whole process
  tree. This also affected `:AgentScriptInstall`.
- Unpacking the grammar with Git Bash's GNU `tar` on PATH failed, because it
  reads `D:/...` as a remote host.
- The state files are written atomically.

## 0.2.0 — 2026-08-07

The pin becomes a measurement. `@sf-agentscript/lsp-server@2.2.96`
(2026-07-24) restructured the dependency tree that caused the launch-week
startup crash ([salesforce/agentscript#73](https://github.com/salesforce/agentscript/issues/73),
still open, so upstream will never tell us), and 0.1.0's hard pin on
`2.2.30 + language@2.8.4` was silently freezing users weeks behind a fix.

### Added

- **Verified managed install.** `:AgentScriptInstall` now resolves the
  currently published server version from the npm registry (`npm view`),
  installs it with no overrides, and **verifies** it by spawning it and
  completing a real LSP `initialize` round-trip before trusting it. Only on
  verification failure does it fall back to the historically verified
  `2.2.30 + @sf-agentscript/language@2.8.4` override recipe (applying that
  override to a current release would downgrade `language` by many minor
  versions, so it is strictly a fallback). If the registry is unreachable the
  pinned recipe is installed directly and reported as `pinned-offline`.
- `install.resolve_latest()`, `install.verify()` (15s timeout, kills the
  child, surfaces the server's stderr error line) and `install.state()`.
- Install outcome recorded in `agentscript-nvim-state.json`
  (`version`, `path = current|fallback|pinned-offline`, `verified`, `reason`,
  `installedAt`); `:checkhealth agentscript-nvim` reports it.
- Network-free install tests: stub servers under `tests/` exercise the
  current / fallback / pinned-offline / both-fail paths plus the verify
  crash and timeout cases.

### Changed

- **README: nvim-lspconfig PR
  [#4483](https://github.com/neovim/nvim-lspconfig/pull/4483) is merged**
  (2026-07-23), not a draft — the base config now ships in nvim-lspconfig,
  and this plugin documents what it layers on top.
- If both install attempts fail verification, the failure is reported with
  both servers' stderr details — never a silent success.

### Removed

- The false "the published @sf-agentscript/lsp-server currently crashes"
  warning from the npx-fallback hint and `:checkhealth` (it also cited the
  wrong issue — #71 is a different package's bug; ours is #73). The npx path
  is now described accurately as *unverified*, not broken.

## 0.1.0 — 2026-07-22

Initial release: filetype detection (`*.agent`, `*.ascript`, `# @dialect:`
header), LSP integration (config also merged upstream as
nvim-lspconfig#4483), `:AgentScriptInstall` with the pinned
`2.2.30 + language@2.8.4` workaround for the then-current startup crash,
`:AgentScriptTSBuild` tree-sitter grammar build, fallback regex syntax,
`:checkhealth`, and four headless end-to-end test suites (verified on
Windows 11 and Linux).
