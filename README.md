<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg">
  <img alt="agentscript-nvim: Neovim support for Salesforce Agent Script (.agent)" src=".github/assets/banner-dark.svg" width="100%">
</picture>

<br><br>

<a href="#quick-start"><picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-1-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-1-light.svg">
  <img alt="Install" src=".github/assets/btn-1-dark.svg" height="34">
</picture></a>&nbsp;&nbsp;<a href="#commands"><picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-2-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-2-light.svg">
  <img alt="Commands" src=".github/assets/btn-2-dark.svg" height="34">
</picture></a>&nbsp;&nbsp;<a href="https://github.com/Booyaka101/agentscript-nvim/releases/latest"><picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/btn-3-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/btn-3-light.svg">
  <img alt="Release v0.6.0" src=".github/assets/btn-3-dark.svg" height="34">
</picture></a>

<br><br>

<a href="https://github.com/Booyaka101/agentscript-nvim/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/Booyaka101/agentscript-nvim/ci.yml?style=flat-square&amp;label=CI&amp;labelColor=181816&amp;color=1f6f4a"></a>
<a href="https://github.com/Booyaka101/agentscript-nvim/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/Booyaka101/agentscript-nvim?style=flat-square&amp;label=release&amp;labelColor=181816&amp;color=c24d2c"></a>
<img alt="Neovim 0.11+" src="https://img.shields.io/badge/Neovim-0.11+-1f6f4a?style=flat-square&amp;labelColor=181816">
<a href="https://github.com/neovim/nvim-lspconfig/pull/4483"><img alt="nvim-lspconfig #4483 merged" src="https://img.shields.io/badge/nvim--lspconfig-%234483%20merged-1f6f4a?style=flat-square&amp;labelColor=181816"></a>
<a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-5c5a54?style=flat-square&amp;labelColor=181816"></a>

<br>

<sub>
<a href="#quick-start">Quick Start</a>&nbsp;&middot;&nbsp;<a href="#pipeline">Pipeline</a>&nbsp;&middot;&nbsp;<a href="#commands">Commands</a>&nbsp;&middot;&nbsp;<a href="#telemetry">Telemetry</a>&nbsp;&middot;&nbsp;<a href="#reference">Reference</a>
</sub>

</div>

<br>

Neovim support for **Agent Script**, Salesforce's open agent specification language ([salesforce/agentscript](https://github.com/salesforce/agentscript), Apache 2.0, generally available since July 2026 when it replaced the legacy Agentforce Builder). It layers filetype detection, verified managed LSP installs with atomic rollback, optional tree-sitter grammar builds, Salesforce CLI org validation, preview, publishing, and MCP action generation, and fallback regex highlighting on top of the base `agentscript` config merged in [neovim/nvim-lspconfig#4483](https://github.com/neovim/nvim-lspconfig/pull/4483).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/demo-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/demo-light.svg">
  <img alt="agentscript-nvim Neovim workflow replay" src=".github/assets/demo-dark.svg" width="100%">
</picture>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Quick Start

Requires **Neovim 0.11+** and **Node.js** (for the language server). Because `@sf-agentscript/lsp-server` provides LSP semantic tokens, building the tree-sitter grammar is optional (it requires a C compiler on `PATH`: `cc`, `gcc`, `clang`, `zig`, or `$CC`). Org validation, preview, publishing, and MCP action generation require the [Salesforce CLI](https://developer.salesforce.com/docs/atlas.en-us.sfdx_setup.meta/sfdx_setup/sfdx_setup_install_cli.htm) (`sf`).

What you get:

- **Filetype detection** for `*.agent` (and `*.ascript`), plus first-line detection of the upstream `# @dialect:` header.
- **LSP integration** with the official `agentscript-lsp` server: diagnostics, completions, hover, go-to-definition, references, rename, symbols, code actions, and semantic tokens. `lsp/agentscript.lua` anchors DX workspaces on `sfdx-project.json` before `package.json` and `.git`.
- **`:AgentScriptInstall`** installs the currently published server into `stdpath('data')` and **verifies it actually starts** before trusting it, recording semantic token support for `:checkhealth`. Failed upgrades keep the working server, and **`:AgentScriptRollback`** restores the previous installation after verifying it again.
- **`:AgentScriptTSBuild`** optionally builds the published tree-sitter grammar into `stdpath('data')` and verifies it parses current `subagent` or legacy `topic` syntax before activating it.
- **`:AgentScriptValidate`**, **`:AgentScriptPreview`**, **`:AgentScriptPreviewEnd`**, **`:AgentScriptPublish`**, **`:AgentScriptMcpActions`**, **`:AgentScriptMcpList`**, and **`:AgentScriptTestRun`** compile, chat with, publish, browse/inject MCP server tools into, and run org tests on authoring bundles through the Salesforce CLI.
- **Fallback syntax highlighting** (`syntax/agentscript.vim`) covering `subagent`, `topic`, `@subagent.*` references, and current procedural keywords so `.agent` files stay readable even without the LSP or a compiled parser.

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'Booyaka101/agentscript-nvim',
  ---@type table
  opts = {},
}
```

Or any plugin manager. The plugin auto-configures with defaults; call `require('agentscript-nvim').setup({ ... })` to override:

```lua
require('agentscript-nvim').setup({
  cmd = nil,               -- explicit server command override
  extra_extensions = true, -- also register *.ascript
  install_hint = true,     -- notify when no working server is found
  target_org = nil,        -- org for :AgentScriptValidate/Preview/Publish/McpActions/McpList/TestRun; nil = sf's default
  validate_on_save = false, -- opt-in: auto-run :AgentScriptValidate when saving an authoring bundle .agent file
})
```

Open any `.agent` file. If no server is found you get a one-time hint; run `:AgentScriptInstall` and reopen the buffer. `:LspInfo` (or `:checkhealth vim.lsp`) shows the `agentscript` client attached.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Pipeline

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/pipeline-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/pipeline-light.svg">
  <img alt="agentscript-nvim architecture pipeline" src=".github/assets/pipeline-dark.svg" width="100%">
</picture>

Each stage protects your working editor setup from broken upstream publishes. Server installs and grammar builds stage into isolated directories, verify against real runtime checks, and only then flip the active pointer. Server resolution runs in order:

1. `opts.cmd` if you set it
2. the managed `:AgentScriptInstall` install (version-verified)
3. `agentscript-lsp` on `$PATH`
4. `npx --yes @sf-agentscript/lsp-server --stdio` (runs whatever is currently published, unverified)

`:checkhealth agentscript-nvim` reports Node/npm availability, resolved server, active generation and verification result, any rejected upgrade, rollback availability, tree-sitter status, and `sf` CLI readiness.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Commands

| Command | Arguments | Behavior |
| :--- | :--- | :--- |
| `:AgentScriptInstall` | none | Resolves the published `@sf-agentscript/lsp-server`, installs into an isolated versioned dir, runs an LSP `initialize` round-trip, records `semanticTokens` capability, and atomically flips `active.json` |
| `:AgentScriptRollback` | none | Verifies the previous managed server generation and switches `active.json` back (run again to switch forward) |
| `:AgentScriptTSBuild[!]` | `[version]` | Fetches and compiles `@sf-agentscript/parser-tree-sitter` in the background, verifies queries and `escalate` parsing (`subagent` or `topic`), and activates it (`!` forces rebuild) |
| `:AgentScriptValidate` | `[name]` | Runs `sf agent validate authoring-bundle` against your org and populates diagnostics (`sf agent validate`) and quickfix |
| `:AgentScriptPreview[!]` | `[name]` | Starts an interactive `sf agent preview` split with simulated actions (`!` uses live actions) |
| `:AgentScriptPreviewEnd` | `[name]` | Ends the active (or still-starting) preview session for the current bundle or `[name]` and closes its split |
| `:AgentScriptPublish[!]` | `[name] [source-type=Bot]` | Runs `sf agent publish authoring-bundle --api-name <name>` (`!` passes `--skip-retrieve`), populates diagnostics on compile failure, and blocks concurrent publishes of the same bundle |
| `:AgentScriptMcpActions` | `[key=value ...]` | Runs `sf agent mcp asset afscript` (`mcp-server-id=...`, `tool=...`, `asset-id=...`, `subagent=...`, `bundle=...`), infers `--subagent` from the cursor block, prompts via `vim.ui.input` for omitted required args, and reloads clean buffers via `:checktime` |
| `:AgentScriptMcpList` | `[mcp-server-id]` | Lists org MCP servers (`sf agent mcp list`) and allowlisted tools (`sf agent mcp asset list`) via `vim.ui.select`, then injects the selected tool into the current bundle |
| `:AgentScriptTestRun` | `[name] [wait=N] [test-runner=...]` | Runs `sf agent test run --api-name <name> --wait <N>` (or picks from `sf agent test list` when `[name]` is omitted) and populates inline diagnostics (`sf agent test`) and quickfix on failures |

### Interactive keys

| Context | Key | Action |
| :--- | :--- | :--- |
| `:AgentScriptValidate` / `Preview` / `Publish` cmdline | <kbd>Tab</kbd> | Complete authoring bundle names (and `source-type=Bot` for Publish) |
| `:AgentScriptPreviewEnd` cmdline | <kbd>Tab</kbd> | Complete active preview session bundle names |
| `:AgentScriptMcpActions` / `McpList` cmdline | <kbd>Tab</kbd> | Complete `mcp-server-id=`, `tool=`, `asset-id=`, `subagent=`, and `bundle=<name>` |
| `:AgentScriptTestRun` cmdline | <kbd>Tab</kbd> | Complete local `aiEvaluationDefinition` / `aiTestingDefinition` names, `wait=10`, and `test-runner=...` |
| `:AgentScriptPreview` chat split (normal / insert) | <kbd>CR</kbd> | Send the prompt after `> ` |
| `:AgentScriptPreview` chat split (normal) | <kbd>o</kbd> | Add another line to a multi-line prompt |

Example workflow inside `force-app/main/default/aiAuthoringBundles/Support_Bot/Support_Bot.agent` with the cursor inside `subagent order_status:`:

```vim
:AgentScriptMcpActions mcp-server-id=0XS000000000001 tool=lookup_order
:AgentScriptPublish! source-type=Bot
```

`:AgentScriptMcpActions` infers `--authoring-bundle Support_Bot --subagent order_status`, writes the generated MCP action blocks into the bundle, reloads the clean buffer, and `:AgentScriptPublish!` deploys the bundle with `--skip-retrieve --source-type Bot` and inline diagnostics on any compile error.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Telemetry

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/metrics-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/metrics-light.svg">
  <img alt="agentscript-nvim source-verified timeout budgets" src=".github/assets/metrics-dark.svg" width="100%">
</picture>

Bar widths are scaled directly to the timeout constants in `lua/agentscript-nvim/install.lua`, `sf.lua`, and `treesitter.lua` (max budget: `300s`). In addition, `RESOLVE_TIMEOUT_MS` is `15s`, `CLEANUP_TIMEOUT_MS` is `5s`, `EXIT_WAIT_MS` is `10s`, `FETCH_TIMEOUT_MS` is `60s`, `VALIDATE_TIMEOUT_MS` and `MCP_ACTIONS_TIMEOUT_MS` are `120s`, and `PUBLISH_TIMEOUT_MS` is `180s`.

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset=".github/assets/divider-light.svg">
  <img alt="" src=".github/assets/divider-dark.svg" width="100%">
</picture>

## Reference

<details><summary><strong>Why :AgentScriptInstall verifies instead of trusting (upgrades, rollback, locking)</strong></summary>

Because it **verifies instead of trusting**. A plain `npm install -g` gives you whatever is published right now, sight unseen, and Agent Script's launch week proved that can be a server that does not start: `lsp-server@2.2.30` crashed at import (`variantMatch is not a function`) because `agentforce-dialect@2.13.4` shipped with a stale exact pin on `@sf-agentscript/language@2.5.4` ([salesforce/agentscript#73](https://github.com/salesforce/agentscript/issues/73), filed by this project). Upstream's `2.2.96` (2026-07-24) restructured the dependency tree and bumps that pair in lockstep, which fixes the crash, but #73 is still open with no comments, so nothing tells us (or you) when the next publish breaks.

`:AgentScriptInstall` therefore measures:

1. resolves the currently published version from the npm registry (`npm view`), installs it with **no** overrides, and
2. **verifies** it by spawning it and completing a real LSP `initialize` round-trip;
3. only if that fails **and no server is already installed** does it fall back to the historically verified recipe (`2.2.30` + npm override `@sf-agentscript/language` -> `2.8.4`). Applying that override to a current release pre-emptively would *downgrade* `language` by many minor versions, so it is strictly a fallback;
4. if the registry is unreachable it keeps an existing server. On a first install it tries the pinned recipe directly and says so.

Each attempt uses a separate directory under `stdpath('data')/agentscript-nvim/server/versions/`. Only after npm succeeds and the server answers an LSP initialize request does an atomic `active.json` pointer select it. Failed downloads, startup crashes, and verification timeouts leave the existing command and files untouched. The npm step has a two-minute timeout. Existing clients are not stopped or restarted. On timeout, the installer stops the process tree and waits for termination before deleting staging files or releasing its lock. If cleanup cannot be confirmed within five seconds, it retains both staging and the lock for explicit recovery.

`:AgentScriptRollback` verifies the previous server and switches the pointer back. It also keeps the replaced version, so running it again switches forward. Reopen your `.agent` buffer to use the selected server; an already attached client keeps its current version. An explicit `opts.cmd` still takes priority. Installs made before versioned directories are supported without moving their files, including rollback after the first upgrade.

`:checkhealth agentscript-nvim` shows the active version and verification result, any rejected upgrade, and whether a previous server is available. Per-generation state is in `agentscript-nvim-state.json`; the most recent attempt is recorded separately in `last-attempt.json`.

An exclusive `server/install.lock` prevents concurrent installs and rollbacks, including from another Neovim process. If Neovim crashes, confirm that its npm and verification children have stopped before removing that exact lock file and retrying. The plugin does not kill unrelated processes or guess that an old lock is safe to remove. Old successful generations are retained because another Neovim may still be running them; no automatic pruning occurs. Malformed `active.json` pointers are reported by health checks and block install and rollback without overwriting the pointer. Restore its valid `current` and optional `previous` generation names from the retained installation directories before retrying; generation names are `versions/<pid>-<timestamp>` or `.` for a legacy installation.

</details>

<details><summary><strong>Tree-sitter highlighting (:AgentScriptTSBuild)</strong></summary>

Upstream ships the official grammar and highlight queries in `@sf-agentscript/parser-tree-sitter` but no Neovim-loadable library. `:AgentScriptTSBuild` builds one in the background, the same way `:AgentScriptInstall` handles the server:

1. `npm view` resolves the published grammar version (3.2.1 as of September 2026).
2. `npm pack` downloads it and any C compiler on PATH (`cc`/`gcc`/`clang`/`zig`, or `$CC`) compiles it.
3. The new parser is loaded under a scratch name, its highlights query must compile against it, and an `escalate` statement (3.x syntax) must parse without an ERROR node.
4. Only then is it moved to `stdpath('data')/agentscript-nvim/ts/parser/agentscript-<version>.so` (`.dll` on Windows), with its queries next to it.

If the published version fails any step (download, compile, or verify), the parser you already have stays in place and `:checkhealth` shows what was rejected and why. The pinned 2.7.2 is built only when there is nothing to keep, and `:checkhealth` then warns that you are on the `fallback` path. 2.7.2 predates `escalate`, `render`, and `show_and_return`, so those show up as parse errors under it. The same goes for an unreachable registry: an existing parser is kept, and with none, 2.7.2 is built from npm's cache (`pinned-offline`).

Running it again when the published version is already built does nothing; `:AgentScriptTSBuild!` rebuilds anyway. `:AgentScriptTSBuild 2.7.2` builds that exact version. It skips resolution and never falls back: the version verifies, or the current parser stays.

Upstream's `highlights.scm` has no captures for `escalate`, `render`, `show_and_return`, `when`, `is`, `is not`, and `not`, so the installed query appends keyword captures for whichever of those the built grammar defines.

Neovim loads a parser once per session. When a build replaces the version this session loaded, the message tells you to restart; until then the session keeps the old parser and its queries. The outcome is recorded in `ts-state.json` and shown by `:checkhealth agentscript-nvim`:

```text
- OK tree-sitter grammar: 3.2.1 via current path, verification passed (highlights compile, escalate snippet parses clean)
```

Once built, `.agent` buffers use tree-sitter highlighting automatically. Without a parser, the fallback regex syntax keeps files readable.

</details>

<details><summary><strong>Org commands (:AgentScriptValidate / Preview / PreviewEnd / Publish / McpActions / McpList / TestRun)</strong></summary>

These commands run the [Salesforce CLI](https://developer.salesforce.com/docs/atlas.en-us.sfdx_setup.meta/sfdx_setup/sfdx_setup_install_cli.htm) (`sf`, with the agent plugin that ships in core) in the background, and all need an authenticated org. `sf agent validate authoring-bundle` does not compile locally: it sends the bundle to the org's Agentforce authoring API. Log in once with `sf org login web --set-default`, or set `target_org` in `setup()` to an alias or username.

The `.agent` file has to be in an authoring bundle, `aiAuthoringBundles/<Name>/<Name>.agent` next to `<Name>.bundle-meta.xml`, inside a Salesforce DX project (`sfdx-project.json` somewhere above it). The directory name is the bundle's api name. `sf` runs from the project root.

`:AgentScriptValidate` compiles the current buffer's bundle. `:AgentScriptValidate <Name>` compiles another one in the project (`<Tab>` completes the names). `sf` reads the file from disk, so save first. The command warns if the buffer has unsaved changes. Set `validate_on_save = true` in `setup()` to run validation automatically on `BufWritePost` for authoring bundle buffers (loose `.agent` files outside a bundle are silently skipped). Errors land as diagnostics (source `sf agent validate`) on the right line and column, and in the quickfix list. A clean compile clears both. `sf` reports 0-based lines and counts columns in characters, so a line with non-ASCII text before the error still gets the right column.

`:AgentScriptPreview` starts a preview session with simulated actions and opens a split. Type after the `> ` prompt and press `<CR>` to send; the agent's reply lands above the prompt. `<CR>` sends in insert mode too, so add the lines of a longer prompt with `o` from normal mode. `:AgentScriptPreview!` uses live actions instead. Running the command again while the session is open jumps to its split, and either command run in the chat acts on its bundle. Closing the split, running `:AgentScriptPreviewEnd [name]`, or quitting Neovim ends the session, and the message says where `sf` saved the traces (`.sfdx/agents/<Name>/sessions/<id>` in the project). Preview needs Agentforce turned on in the org (Setup, Agentforce Agents). Without it `sf agent preview start` never answers, and the command gives up after two minutes and asks whether Agentforce is on.

`:AgentScriptPublish[!] [name] [source-type=Bot]` runs `sf agent publish authoring-bundle --api-name <name>` with a 180-second timeout and blocks concurrent publishes of the same bundle. `!` passes `--skip-retrieve`, and `source-type=Bot` passes `--source-type Bot`; unknown flags or raw `-` arguments are rejected before `sf` runs. Compile errors populate diagnostics (source `sf agent publish`) and the quickfix list through the same parser as `:AgentScriptValidate`, and a clean publish clears both.

`:AgentScriptMcpActions [key=value ...]` runs `sf agent mcp asset afscript` (available in Salesforce CLI versions shipping the Dec 2026 agent MCP command) to inject allowlisted MCP server tool actions into the bundle. Pass `mcp-server-id=<id>`, one or more `tool=<name>` or `asset-id=<id>` entries, optional `subagent=<name>` (inferred from the enclosing `subagent <name>:` or `start_agent <name>:` block at the cursor when omitted), and optional `bundle=<name>`. Omitted required values prompt interactively via `vim.ui.input`; `require('agentscript-nvim.sf').mcp_actions(opts, on_done)` stays non-interactive. After `sf` updates the `.agent` file on disk, a clean buffer reloads via `:checktime`, while a modified buffer skips reload and warns so unsaved edits are never clobbered.

`:AgentScriptMcpList [mcp-server-id]` browses org MCP servers (`sf agent mcp list --json`) and allowlisted tools (`sf agent mcp asset list --json`) via `vim.ui.select` so you do not have to type server IDs or tool names manually, then injects the selected tool into the current bundle and subagent.

`:AgentScriptTestRun [name] [wait=N] [test-runner=agentforce-studio|testing-center]` runs `sf agent test run --api-name <name> --wait <N> --json` (default `wait=10`; pass `wait=0` to start asynchronously and print the `sf agent test resume` job ID; omit `[name]` to pick interactively from `sf agent test list --json`). Both Agentforce Studio (`testScorerResults`) and legacy Testing Center (`testResults`) failure payloads populate inline diagnostics (namespace `agentscript-sf-test`, pinned to matching `subagent <name>:` lines when present) and the quickfix list, and a passing run clears both.

`:checkhealth agentscript-nvim` shows the `sf` version and whether `sf agent validate authoring-bundle` exists in it.

</details>

<details><summary><strong>Tests and verification history</strong></summary>

Headless end-to-end tests (they run the real server against real fixtures):

```sh
nvim -l tests/test_upgrades.lua         # versioned staging, atomic active.json,
                                        # rollback, malformed pointers, locking,
                                        # process-tree timeout cleanup
nvim -l tests/test_lsp.lua              # filetype rules (.agent, .ascript,
                                        # "# @dialect:" header), highlighting,
                                        # attach, diagnostics, checkhealth,
                                        # + the tree-sitter section
nvim -l tests/test_install.lua          # stubbed install paths (current /
                                        # fallback / pinned-offline / both-fail,
                                        # verify crash + timeout, npm view
                                        # against a fake npm; no network), then
                                        # the real verified install into
                                        # stdpath('data')
nvim -l tests/test_upstream_config.lua  # post-merge nvim-lspconfig simulation:
                                        # real clone on rtp, npm-style shim on
                                        # PATH, default PR cmd, :checkhealth
nvim -l tests/test_treesitter.lua       # real 3.2.1 and 2.7.2 builds with
                                        # resolution stubbed: current / fallback
                                        # / pinned-offline / requested paths,
                                        # failed updates keeping the parser,
                                        # verify rejecting a broken query, the
                                        # 3.x keywords parsing and highlighted,
                                        # :AgentScriptTSBuild!, 0.2.0 installs
nvim -l tests/test_sf.lua               # :AgentScriptValidate/Preview/Publish/
                                        # McpActions against stub sf
                                        # (tests/fake_sf.js): validate, preview,
                                        # publish argv/allowlist/diagnostics/
                                        # concurrent guard, cursor subagent
                                        # inference, checktime reload, and
                                        # modified-buffer safety
```

`test_treesitter` fetches the two grammar packages with `npm pack` on its first run (into `scratch/ts/`) and needs a C compiler. CI (`.github/workflows/ci.yml`) runs `test_upgrades` and offline `test_install` on Ubuntu and Windows, and runs `test_install`, `test_treesitter`, `test_lsp`, and `test_sf` on Ubuntu.

Verified passing (2026-09-27) with all five suites on Linux and Windows, same setup as below. `:AgentScriptValidate` and a three-turn `:AgentScriptPreview` were also run against a real Developer Edition org with `sf` 2.151.7.

Verified passing (2026-09-25) on **Linux**, all four suites, tree-sitter built with gcc 12 (`node:22-bookworm` container, Neovim 0.12.4, Node 22.23; run `docker run --rm -v "<repo>:/work" node:22-bookworm bash /work/scratch/linux/run-tests.sh`), and on **Windows 11** (Neovim 0.12.2, Node 22.18) for all four suites, with the tree-sitter grammar built via portable zig 0.16.0 (`zig cc`). `broken.agent` yields `L2 [ERROR] Missing :` and `L4 [ERROR] Unknown block: bogus_block_keyword`; `sample.agent` yields only an INFO-level unused-variable lint. `lsp/agentscript.lua` passes nvim-lspconfig's own stylua config (as does all Lua in this repo), and the upstream test proves a bare `agentscript-lsp` npm shim (`.cmd` on Windows, shell script on Linux) spawns fine through the native `vim.lsp` client.

</details>

<details><summary><strong>Repository layout and upstream status</strong></summary>

```text
lsp/agentscript.lua         vim.lsp.Config (also the nvim-lspconfig PR file)
lua/agentscript-nvim/       plugin core: setup/resolution (init), managed server
                            install and rollback (install), grammar build (treesitter),
                            org validate and preview (sf), :checkhealth (health)
plugin/agentscript-nvim.lua auto-setup, :AgentScriptInstall, :AgentScriptRollback,
                            :AgentScriptTSBuild, :AgentScriptValidate, :AgentScriptPreview,
                            :AgentScriptPreviewEnd, :AgentScriptPublish, :AgentScriptMcpActions,
                            :AgentScriptMcpList, :AgentScriptTestRun
syntax/agentscript.vim      fallback highlighting (used when no parser built)
ftplugin/agentscript.vim    indent/comment settings
tests/                      headless e2e tests + real fixtures (fixtures/sf:
                            sf output captured from a real org, replayed by
                            fake_sf.js)
upstream/                   nvim-lspconfig PR text + agentscript bug report
scratch/                    test tooling: server install, nvim-lspconfig clone,
                            grammar sources, Linux runner (mostly gitignored)
```

Upstream status:

- **nvim-lspconfig: MERGED.** [neovim/nvim-lspconfig#4483](https://github.com/neovim/nvim-lspconfig/pull/4483) (`feat: agentscript`) was merged on 2026-07-23, so the base `agentscript` config now ships in nvim-lspconfig itself. Follow-up PR [neovim/nvim-lspconfig#4622](https://github.com/neovim/nvim-lspconfig/pull/4622) adds `sfdx-project.json` to `root_markers`. This plugin layers on top of it: filetype detection for `*.agent` / `*.ascript` / `# @dialect:` headers, the verified managed install and rollback, optional tree-sitter highlighting, org validation, preview, publishing, MCP tool discovery/injection, agent test runs, and `:checkhealth agentscript-nvim`.
- **Launch-week packaging bug:** [salesforce/agentscript#73](https://github.com/salesforce/agentscript/issues/73) (filed by this project) reports the historical `@sf-agentscript/lsp-server@2.2.30` startup crash. Upstream's `2.2.96` release (2026-07-24) restructured the dependency tree and fixes it in practice, but the issue remains open, which is exactly why `:AgentScriptInstall` verifies every install instead of trusting a version number.

The full text for both submissions lives in `upstream/`.

</details>

<br>

## License

[MIT](LICENSE) &copy; Christo Bosch
