# Implementation Plan: Rename the Package to omp-ide.el

**Branch**: `main` (feature directory `029-rename-omp-ide`) | **Date**: 2026-12-11 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `/specs/029-rename-omp-ide/spec.md`

## Summary

Give the package one name, `omp-ide`, in the package, its hosted repositories, the personal configuration, and the two outside programs that share names with it. The approach is a literal, ordered replacement plus file renames in four repositories, then one cutover that ends the old Sessions, moves the saved state, renames the hosted repositories, and moves the submodule. The package keeps no old name and no code that reads one. The citation of the origin repository `manzaltu/claude-code-ide.el` stays.

## Technical Context

**Language/Version**: Emacs Lisp, Emacs 28.1+ (package). TypeScript on Bun (Oh My Pi, Intake tool). POSIX shell (`scripts/remote-worktree-runner.sh`).

**Primary Dependencies**: No change. `Package-Requires` stays as it is.

**Storage**: One `persist` file, renamed by hand at cutover ([research.md](research.md) R6).

**Testing**: `./scripts/compile-and-test.sh` (byte-compile plus ERT, 1,112 `ert-deftest` forms). The Bun test suites of Oh My Pi and the Intake tool. The ERT tests of the parent configuration.

**Target Platform**: macOS and Linux, local and four remote hosts (`ramhorn`, `vps`, `v12mac`, `v12dev`).

**Project Type**: Emacs package (flat directory of libraries), plus three consumer repositories.

**Performance Goals**: N/A. No behavior change.

**Constraints**: No alias or compatibility layer. No push, repository rename, or remote change without user approval. No commit unless the user asks. zmx cannot rename a live Session. The Session that does the work runs in the directory that moves.

**Scale/Scope**: About 19,600 occurrences in 34 package files, 26 files in the parent configuration, about 25 files in Oh My Pi, the Intake tool (which also gets a new name), and one dotfiles script.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle | Result | Note |
|---|---|---|
| I. Shared Session Core, Thin Agent Adapters | Pass | Names change. Layers do not. The package still owns no agent list. |
| II. Batch-Verifiable Quality Gate | Pass | The gate runs before and after. The test count must be equal. |
| III. Optional Dependencies Stay Optional | Pass | No `require` changes except the renamed features of this package. |
| IV. Ghostel-Only Terminal Support | Pass | Not touched. |
| V. Simplicity and Compatibility | Pass | No alias, no new dependency, no agent self-reference. |
| VI. Local and Remote Workflow Parity | Pass | Local and remote get the same new names in the same cutover. |
| Elisp Standards | Pass, with edit | The prefix rule names `claude-code-ide-`. It becomes `omp-ide-`. |
| Development Workflow | Pass | No commit and no push without the user. `AGENTS.md` changes in the same change. |

The constitution names the old package in its title and its prefix rule. FR-006 requires the new name there. This is a wording fix: version 2.0.0 → 2.0.1.

Post-design check: no change. No violation, so Complexity Tracking is empty.

## Project Structure

### Documentation (this feature)

```text
specs/029-rename-omp-ide/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── shared-names.md
└── tasks.md             # created by /speckit.tasks
```

### Source Code

```text
~/.spacemacs.d-30/site-lisp/claude-code-ide.el/   → site-lisp/omp-ide.el/   (moved last)
├── claude-code-ide.el, claude-code-ide-*.el (19) → omp-ide.el, omp-ide-*.el
├── claude-code-ide-tests.el                      → omp-ide-tests.el
├── scripts/{compile-and-test,format-and-clean,remote-worktree-runner}.sh   (content)
├── README.org, AGENTS.md, CONTEXT.md, docs/, .github/workflows/test.yml    (content)
├── .specify/memory/constitution.md                                          (content, 2.0.1)
└── specs/001..028                                                           (not changed)

~/.spacemacs.d-30/                                 (parent configuration)
├── .gitmodules                                    (submodule name, path, URL)
├── lisp/pkgs/pkg-claude-code-ide.el               → pkg-omp-ide.el
├── tests/pkg-claude-code-ide-test.el              → pkg-omp-ide-test.el
└── lisp/init-*.el, tests/*.el, CONTEXT.md, docs/  (content)

~/agents/oh-my-pi/packages/coding-agent/           (src, test, docs; build again)
~/agents/cci-intake/                               → ~/agents/omp-ide-intake/ (src, test, README, package.json; command cci → oi)
~/.config/cci-intake/                              → ~/.config/oi-intake/
~/dotfiles_new/misc/bin/ea                         (content)
```

**Structure Decision**: The flat package layout stays. Only names change.

## Work Sequence

The running Emacs keeps the old code in memory and continues to work during stages 2 to 4. From the first file rename in stage 2 until the end of stage 5, an Emacs restart fails, because the configuration and the package directory do not agree until the submodule moves. Do not restart Emacs in that window. If Emacs stops by accident in that window, do not start it again: no step before the end of stage 5 needs it, and the working Session stays reachable with `zmx attach <name>` from a plain terminal. Before stage 2, load the one package feature that the running Emacs has not loaded (`claude-code-ide-mcp-http-server`), so that no later `require` reads a renamed file. To go back before stage 5, run `git stash` or `git checkout` in each working tree.

Stages 2 to 4 are four independent units in different repositories. Run them in parallel with one subagent for each unit. The main agent owns the rules script, runs the gates, and reviews each diff.

1. **Prepare.** The user commits or sets aside the uncommitted changes in each working tree. Record the gate baseline. Load the missing feature in the running Emacs. List the `cci-` Sessions on the local host and the four remote hosts. Find the Oh My Pi and Intake installs on the remote hosts.
2. **Unit A: package, in place.** Apply the rules of [data-model.md](data-model.md) to the tracked files outside `specs/001` to `specs/028`. Check the "Claude Code IDE" hits by hand. `git mv` the 20 files. Run the formatter. Update the README introduction to say that `omp-ide.el` is a fork of `manzaltu/claude-code-ide.el`. Run the gate and the old-name search.
3. **Unit B: Oh My Pi.** Apply the rules to source, tests, and current documents. Run its checks and tests. **Unit C: Intake tool and `ea` script.** Apply the rules, set the tool names, run its tests, and prove that the link step makes the `oi` command.
4. **Unit D: parent configuration.** Apply the rules. Rename the two files. Run the parent tests after unit A passes its gate. The submodule path does not move yet.
5. **Cutover.** The user approves each item at that point. Items 4 to 7 are the one exception: the user approves them as one batch directly before item 4. If a remote host gets its source from Git, item 2 needs a commit and a push that the user asks for first.
   1. End all `cci-` Sessions except the Session that does this work.
   2. Update Oh My Pi and the Intake tool on each remote host that has them, and confirm that they write `oi-` keys.
   3. Rename the GitHub and Gitea repositories and set the two remote addresses.
   4. Stop Emacs. Rename the `persist` file and its content. Delete stale `eln-cache` entries.
   5. Rename the Intake repository to `Axiweave/omp-ide-intake`, move its checkout to `~/agents/omp-ide-intake`, move `~/.config/cci-intake` to `~/.config/oi-intake`, apply the rules to `config.toml`, link the `oi` command again, and set its remote address.
   6. Move the agent memory and session history to the new directory key, and apply the rules to the live guidance in the package memory and the dispatch memory ([research.md](research.md) R10).
   7. Move the submodule path and name in the parent. This is the last step of the Session that does the work.
6. **Validate.** A new Session or the user runs [quickstart.md](quickstart.md) in a restarted Emacs.

The user cannot see the working Session after Emacs stops, and a restarted Emacs does not show it under its old name. So the user approves items 4 to 7 of stage 5 as one batch before Emacs stops, and can reach the Session with `zmx attach <name>` from a plain terminal.

Commits follow the existing rule: the package first, then the parent with the submodule pointer, each only when the user asks.

## Complexity Tracking

No violation.
