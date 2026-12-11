# Feature Specification: Rename the Package to omp-ide.el

**Feature Branch**: `029-rename-omp-ide`

**Created**: 2026-12-11

**Status**: Draft

**Input**: User description: "migrate the package name including github repo name to omp-ide.el"

## Background

The package has the name `claude-code-ide.el`. The name comes from its first purpose. Today most of the work in the package is for Oh My Pi (omp) Sessions, so the name misleads.

Facts (2026-12-11):

- The repository tracks 61 files outside `specs/`. 34 of them contain the old name. 19 library files and the test file carry the old name in the file name.
- The old name occurs about 19,600 times as `claude-code-ide`, 48 times as "Claude Code IDE", and 11 times as `CLAUDE_CODE_IDE`.
- The GitHub repository is `Axiweave/claude-code-ide.el`. A second remote, `gitea`, has the same repository name.
- The personal Emacs configuration uses the package as a submodule at `site-lisp/claude-code-ide.el`. 26 configuration files refer to the old name.
- A short form of the old name, `cci-`, is part of zmx session names and zmx labels (for example `cci-omp-...` and `cci-role=master`). Live Sessions, the Oh My Pi source, and the Intake tool (`~/agents/cci-intake`) use these names.

The package is a fork of `manzaltu/claude-code-ide.el` by Yoav Orot. The README cites that repository as the origin and links to its screenshots. Several library files carry the copyright notice and the author line of Yoav Orot. The rename must keep this citation.

This feature gives the package one name, `omp-ide`, in every place where a user or a tool sees the name.

## Clarifications

### Session 2026-12-11

- Q: Do the shared runtime identifiers (`cci-` session names and labels, `CLAUDE_CODE_IDE_CLIENT`) stay or change? → A: They all change. The Intake tool (`~/agents/cci-intake`) and the Oh My Pi source (`~/agents/oh-my-pi`) change in the same work. A live Session cannot get a new name, so the user ends live Sessions before the rename.
- Q: Does the rename remove the reference to the origin project? → A: No. The package continues to cite `manzaltu/claude-code-ide.el` as its origin.
- Q: Is it acceptable to end the live Sessions for the rename? → A: Yes. All live Sessions end, except the Session that does the rename work.
- Q: Which short prefix replaces `cci-` in zmx session names and zmx label keys? → A: `oi-`.
- Q: Do the tools that work with the package keep their own old names (the Intake tool `cci-intake`, the `cc-manager` and `cc-shell` short forms, the agent data keyed by the old directory)? → A: No. Each place uses the new name. The tools that work with the package are in scope.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - The package loads and works under the new name (Priority: P1)

The user loads the package as `omp-ide`. Each command, option, face, mode, and group has the `omp-ide` prefix. Each feature works as it did before the rename. The old name does not exist in the loaded package.

**Why this priority**: This is the rename. All other stories depend on it.

**Independent Test**: Start a clean Emacs. Load the package by the new name. Run the quality gate. Search the loaded symbols for the old prefix and confirm that there are none.

**Acceptance Scenarios**:

1. **Given** the renamed package, **When** the user loads `omp-ide`, **Then** the package loads without an error or a warning.
2. **Given** the renamed package, **When** the user runs the quality gate, **Then** it passes with the same number of tests as before the rename.
3. **Given** a loaded package, **When** the user searches commands and options for `claude-code-ide`, **Then** the search finds nothing.
4. **Given** a loaded package, **When** the user starts, attaches, disconnects, spawns, and forks a Session, **Then** each operation works as it did before the rename.
5. **Given** the tracked files outside `specs/`, **When** the user searches them for the old name in each of its spellings, **Then** the search finds only the citation of the origin repository and text that refers to the Claude Code Agent itself.
6. **Given** the renamed README, **When** the user reads its introduction, **Then** it says that `omp-ide.el` is a fork of `manzaltu/claude-code-ide.el` and links to that repository.
7. **Given** a library file that carried a copyright notice or an author line before the rename, **When** the user opens the renamed file, **Then** the same notice and author line are there.

---

### User Story 2 - The repository has the new name (Priority: P2)

The GitHub repository has the name `omp-ide.el`. The local checkout pushes to and pulls from the new address. The documentation and the package header point to the new address.

**Why this priority**: The user asked for the repository rename by name. It has no value before the package itself has the new name.

**Independent Test**: Open the new repository address. Fetch from each remote of the local checkout. Open each repository link in the README and the package header.

**Acceptance Scenarios**:

1. **Given** the rename is complete, **When** the user opens `Axiweave/omp-ide.el` on GitHub, **Then** the repository is there with its full history.
2. **Given** the local checkout, **When** the user fetches from each remote, **Then** each fetch uses an address with the new name and succeeds.
3. **Given** the README and the package header, **When** the user follows a repository link, **Then** the link opens the new address directly.

---

### User Story 3 - The personal configuration uses the new name (Priority: P2)

The personal Emacs configuration loads the package from `site-lisp/omp-ide.el`. Each setting, key binding, and hook in the configuration uses the new names. Emacs starts without an error.

**Why this priority**: The rename breaks the configuration of the only current user. The work is not complete until that Emacs starts cleanly.

**Independent Test**: Restart Emacs with the updated configuration. Confirm that it starts without an error and that the Session manager opens.

**Acceptance Scenarios**:

1. **Given** the updated configuration, **When** the user starts Emacs, **Then** Emacs starts without an error or a warning about the package.
2. **Given** the updated configuration, **When** the user searches it for `claude-code-ide`, **Then** the search finds nothing outside historical records.
3. **Given** the parent repository, **When** the user initializes submodules on a new clone, **Then** the package arrives at `site-lisp/omp-ide.el` from the new address.
4. **Given** state that the package saved under an old name (for example saved rows or history), **When** the user starts Emacs after the rename, **Then** the package shows that state under the new name.

---

### Edge Cases

- The package supports the Claude Code Agent. Names that refer to that Agent or its files (for example `claude`, `CLAUDE.md`, `.claude/`, and the Claude Code lock-file location) must stay.
- A running Emacs still holds the old symbols after the files change. The check of the result must use a fresh Emacs.
- Compiled files with old names can stay on disk and shadow the new files. The rename must remove them.
- A zmx Session that started before the rename is still alive after it, with an old session name and old label keys. zmx can change the labels of a live Session but cannot change its name. The Session keeps its old name until its process ends, so the user must end each live Session before the manager can show it under the new prefix. The rename must tell the user which Sessions are alive before it starts.
- A remote host or an outside tool that still writes an old identifier after the rename produces Sessions that the manager does not recognize. All consumers must change together.
- Old specifications in `specs/` name the old package. They are historical records and do not change.
- GitHub redirects the old repository address. The rename must not depend on that redirect.
- The origin repository keeps its own name, `manzaltu/claude-code-ide.el`. A search-and-replace of the old name must not change that citation, its link, or the screenshot links that point to it.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The package MUST have the name `omp-ide`. Each library file, feature name, and public or internal symbol MUST use the `omp-ide` prefix in place of `claude-code-ide`.
- **FR-002**: User-visible text MUST use the new name. This includes prompts, messages, buffer names, mode names, customization groups, and menu titles.
- **FR-003**: The package MUST NOT keep the old name as an alias, an obsolete name, a wrapper, or a compatibility file.
- **FR-004**: Names that refer to the Claude Code Agent, and not to this package, MUST stay as they are.
- **FR-005**: The behavior of the package MUST NOT change. The quality gate MUST pass with the same test count as before the rename.
- **FR-006**: The README, `AGENTS.md`, `CONTEXT.md`, the constitution, the scripts, and the other current documents MUST use the new name. A rule that names the old prefix MUST name the new prefix.
- **FR-007**: The specifications that exist before this feature (`specs/001` to `specs/028`) MUST NOT change.
- **FR-008**: The GitHub repository MUST have the name `omp-ide.el` under the same owner. It MUST keep its history, branches, and settings.
- **FR-009**: Each remote of the local checkout MUST use an address with the new repository name. The `gitea` repository MUST get the same new name.
- **FR-010**: The parent configuration repository MUST refer to the submodule by the new path `site-lisp/omp-ide.el` and the new address.
- **FR-011**: The personal configuration MUST use the new names in each place where it refers to the package.
- **FR-012**: State that the package saved under an old name MUST be available under the new name after the rename. A one-off step outside the package moves this state at rename time. The step is not part of the package and does not stay in a repository. The package itself MUST NOT contain code that reads old names.
- **FR-013**: The identifiers that the package shares with running Sessions and outside tools MUST change to the new name. The short prefix `cci-` in zmx session names and zmx label keys becomes `oi-`. The marker `CLAUDE_CODE_IDE_CLIENT` becomes `OMP_IDE_CLIENT`. Each other identifier with the short form (for example `CCI_` in the environment) changes the same way.
- **FR-018**: Each outside consumer of the shared identifiers MUST change in the same work. After the rename, no consumer writes or reads an old identifier. The consumers are:
  - The Oh My Pi source in `~/agents/oh-my-pi`, branch `main`, package `coding-agent`. It writes the session-name prefix and the label keys for state, turn, work, parent, origin, launch, and worktree data. An Oh My Pi that does not change continues to write old keys.
  - The Intake tool in `~/agents/cci-intake`. It reads and writes the label keys, and it calls package commands by name. The tool itself also gets the new name. Its repository gets the full name `omp-ide-intake`, and its checkout directory follows the repository (`~/agents/omp-ide-intake`). Each other place uses the short name: product `oi-intake`, command `oi` (now `cci`), configuration directory `~/.config/oi-intake`, and settings `OI_INTAKE_CONFIG` and `OI_LINEAR_URL`. The content of the configuration directory (tokens and keys) moves with it and is not created again.
  - The script `~/bin/ea` in the user's dotfiles repository, which calls a configuration function by its old name.
  - The configuration file of the Intake tool (`config.toml`), which names the package project by the old repository name and the old absolute path, and names its token files by the old configuration directory. These entries MUST get the new names, so that the Intake tool keeps its package project and its tokens.
  - The live instructions of the dispatch agent: the skill `cci-dispatch-launch` and the `MEMORY.md` and `memory_summary.md` in the agent memory folder of `~/agents/dispatch`. They tell dispatch to run the Intake command with the old command name and the old project name. They MUST use the new names, and the skill gets the name `oi-dispatch-launch`.
  - Each outside program that calls a package function by name (Oh My Pi calls the editor-request function, the Intake tool calls the adopt, master, and intake commands) MUST call the new name.
  - The copy of Oh My Pi on each Configured remote host, and each copy of the Intake tool on a remote host. Each copy MUST get the changed version before the user starts a Session there.
- **FR-019**: The rename MUST NOT require a move of live Sessions. zmx cannot change the name of a live Session. All live Sessions end before the rename, except the one Session that does the rename work. That Session keeps its old name, does not show in the manager after the rename, and ends when the work is complete. A Session that starts after the rename gets the new name and the new label keys. Before the Sessions end, the user MUST get a list of the Sessions that are alive on the local host and on each Configured remote host.
- **FR-014**: The rename MUST NOT push, rename a repository, or change a remote before the user approves that step.
- **FR-015**: The README MUST continue to cite `manzaltu/claude-code-ide.el` as the origin of this fork, by its original name and with a link. The citation MUST say that the fork now has the name `omp-ide.el`.
- **FR-016**: Each existing copyright notice and author line MUST stay unchanged. The license MUST stay unchanged.
- **FR-017**: Links to files in the origin repository (for example the screenshots) MUST continue to point to the origin repository.

### Key Entities

- **Package name**: The name that Emacs uses to load the package, and the prefix of each symbol. Old: `claude-code-ide`. New: `omp-ide`.
- **Repository name**: The name of the hosted repository on GitHub and on `gitea`. Old: `claude-code-ide.el`. New: `omp-ide.el`.
- **Submodule path**: The location of the package in the personal configuration. Old: `site-lisp/claude-code-ide.el`. New: `site-lisp/omp-ide.el`.
- **Shared runtime identifier**: A name that the package writes outside Emacs and that other programs read. Examples: the zmx session-name prefix, the zmx label keys, the client marker in the environment.
- **Saved state**: Data that the package keeps between Emacs runs under a name that contains the package name.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: A search of the tracked files outside `specs/001` to `specs/028` finds the old package name only in the citation of the origin repository and in links to it. The same search finds no old short form (`cci`, `CCI`, `cc-manager`, `cc-shell`).
- **SC-002**: A fresh Emacs with the updated configuration starts with zero errors and zero warnings that name the package.
- **SC-003**: The quality gate passes, and its test count is equal to the count before the rename.
- **SC-004**: 100% of the remotes and the submodule entry use the new repository name, and a fetch from each one succeeds.
- **SC-005**: The user does the same daily tasks (open the manager, start a Session, attach a remote Session, spawn, fork) with the same keys as before, and each task succeeds on the first try.
- **SC-006**: After the rename, the user loses no saved rows, history, or settings.
- **SC-007**: A reader of the README finds the origin repository, with a link that works, in the first screen of the introduction.

## Assumptions

- The new package name is `omp-ide` and the new repository name is `omp-ide.el`. The GitHub owner stays `Axiweave`.
- The rename changes the name only. The package continues to support Claude Code, Codex, OpenCode, Pi, and Oh My Pi, and the Claude Code MCP integration stays.
- The user is the only consumer of the package. No published package archive carries the old name. A clean break with no compatibility layer is correct.
- The personal configuration repository is in scope, because the package is not usable there until the configuration changes.
- The `gitea` remote is a mirror of the same repository and gets the same new name.
- The directory of the local checkout changes with the submodule path. The agent project memory and session history that use the old directory path as their key move to the new key as a one-off step. Agent memory has two parts. The live guidance (`MEMORY.md`, `memory_summary.md`, and `skills/`) gets the new names, because agents act on it. The records (`raw_memories.md`, `rollout_summaries/`, and session history) do not change.
- The short forms `cc-manager` and `cc-shell` (from "Claude Code") become `oi-manager` and `oi-shell`.
- The Intake repository has the full name `omp-ide-intake`. Each other place uses the short name `oi-intake`. The checkout directory follows the repository name.
- The user approves each push and each repository rename before it occurs. The package repository changes first, then the parent repository.
