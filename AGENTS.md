# AGENTS.md

This file provides guidance to coding agents working in this repository.

If an instruction here becomes incorrect or outdated, update this file in the same change. `CLAUDE.md` is a compatibility symlink to this canonical guide.

## Project overview

This Emacs package provides project-aware terminal sessions for Claude Code, Codex, OpenCode, Pi, and Oh My Pi (`omp`). Session management, terminal integration, and window workflows are shared across agents. MCP integration supports Claude Code and Oh My Pi.

## Architecture

**Core files:**

- `omp-ide.el` — entry points, CLI dispatch, process tracking, and window workflows
- `omp-ide-session.el` — shared terminal-session setup and interaction
- `omp-ide-session-idle.el` — idle and working-state tracking
- `omp-ide-zmx.el` — optional zmx backend for persistent, reattachable agent sessions
- `omp-ide-intake.el` — optional Session Intake client over `curl`: `omp-ide-intake-mode` pulls Launches and attaches them through `omp-ide-adopt-session`, `omp-ide-master` opens the Master Session, `omp-ide-intake-confirm` answers held Launches, and `omp-ide-intake-start`/`-stop`/`-restart`/`-log` run the Intake process from `omp-ide-intake-command`
- `omp-ide-manager.el` — global and repository-local session sidebars and persisted layouts
- `omp-ide-transient.el` — transient menus

**Claude Code MCP files:**

- `omp-ide-mcp.el` — WebSocket server, JSON-RPC handling, and MCP session state
- `omp-ide-mcp-handlers.el` — file, diff, diagnostics, and editor-state tools
- `omp-ide-mcp-server.el` — MCP tools server framework
- `omp-ide-mcp-http-server.el` — HTTP transport
- `omp-ide-emacs-tools.el` — xref, project, tree-sitter, and Imenu tools
- `omp-ide-diagnostics.el` — Flycheck and Flymake integration

**Development files:**

- `omp-ide-debug.el` — debug logging
- `omp-ide-tests.el` — ERT test suite and dependency mocks
- `scripts/compile-and-test.sh` — byte compilation and full test suite
- `scripts/format-and-clean.sh` — formatting and whitespace cleanup

## Development workflow

Run the full verification suite with:

```bash
./scripts/compile-and-test.sh
```

Run ERT directly when needed:

```bash
emacs -batch -L . -l ert -l omp-ide-tests.el -f ert-run-tests-batch-and-exit
```

Add tests for new logic. Mock optional dependencies such as Ghostel and WebSocket so tests can run in batch mode without those packages.

The constitution requires Ghostel-only terminal support with optional loading and shared behavior across Agents.

Claude Code hooks in `.claude/settings.json` format edited Elisp and run the verification script on stop. Other agents must run the equivalent checks explicitly.

When an Emacs server is available, reload changed Elisp in the live Emacs after verification.

```bash
emacsclient --eval '(load "/absolute/path/to/changed-file.el")'
```

Reload each changed Elisp file. Restart Emacs instead when a changed native module requires it.

For WebSocket debugging, record traffic between VS Code and Claude Code with:

```bash
./record-claude-messages.sh [working_directory]
```

Debug logging can also be enabled in Emacs; ask the user for the resulting log when local reproduction is insufficient.

## Editing guidelines

- Treat formatter indentation as a syntax diagnostic: unexpected indentation usually indicates unbalanced parentheses or quotes.
- Keep agent-specific command construction isolated while routing shared behavior through the session layer.
- Do not add model or agent self-references to source code or commit messages.
- Work on the current branch; do not create a worktree unless the user requests one.
- Prefer subagent-driven development when executing a written implementation plan.
- Keep `docs/superpowers/` local and uncommitted.
- Respect `.gitignore`; never use `git add -f` unless the user explicitly requests it.
- Never commit changes unless the user explicitly asks.

## Agent skills

### Issue tracker

There is no external issue tracker. Specs and tasks live in spec-kit under `.specify/` (specs created with `.specify/scripts/bash/create-new-feature.sh`, templates in `.specify/templates/`). When a skill says "publish to the issue tracker", create or update the relevant spec-kit spec/tasks files instead.

### Domain docs

Single-context: one `CONTEXT.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
