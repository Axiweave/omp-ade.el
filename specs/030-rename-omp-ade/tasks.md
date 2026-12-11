# Record: Rename the Package to omp-ade.el

**Date**: 2026-12-12

**Method**: The stages and the rules of `specs/029-rename-omp-ide` (plan.md, research.md, data-model.md), used again with new names. This file is the only document of this work.

## Decisions of the user

- The package is an agentic development environment (ADE), so `omp-ide` becomes `omp-ade`.
- The word "IDE" stays where it names the IDE-integration feature. Examples: `omp-ade-enable-ide-integration`, `omp-ade-use-ide-diff`, "IDE diffs", `ENABLE_IDE_INTEGRATION`, `~/.claude/ide/`, `~/.omp/ide/`, and the `ide-state` files of Oh My Pi.
- The short form `oi` becomes `oa` in each place: zmx session names, zmx label keys, "OA Manager", the Intake command `oa`, `~/.config/oa-intake`, and `~/.local/state/oa-intake`.
- `OMP_IDE_CLIENT` becomes `OMP_ADE_CLIENT`.
- The hosted repositories become `omp-ade.el` (GitHub and Gitea) and `omp-ade-intake`.
- The display name is "OMP ADE". The README title spells the term once.
- The README says that `omp-ade.el` was originally a fork of `manzaltu/claude-code-ide.el`.
- No alias for an old name stays.

## Replacement rules (in this order)

| # | Old | New |
|---|---|---|
| 0 | `omp-ide-state-`, `omp-ide-discovery-` (IDE feature of Oh My Pi) | unchanged |
| 1 | `omp-ide` | `omp-ade` |
| 2 | `OMP_IDE` | `OMP_ADE` |
| 3 | `OMP IDE` | `OMP ADE` |
| 4 | `oi` and `OI` as a whole short form: no letter or digit after it, and before it no letter, digit, or underscore, except the `n` or `t` of a `\n` or `\t` escape | `oa` and `OA` |

Not changed: `manzaltu/claude-code-ide.el`, `Copyright` and `Author` lines, `LICENSE`, `specs/001` to `specs/029`, old changelog entries, and the build name `0.8.1-cci014-backpressure`.

In Oh My Pi the rules ran only on the 23 files that the earlier rename changed. Other files there use `oi` with another meaning (a loop variable, a test fixture, tokenizer data, and the HTTP header `7d_oi`).

## Results before the cutover

| Repository | Change | Check | Before | After |
|---|---|---|---|---|
| package | 34 files, 18 renamed with `git mv` | `./scripts/compile-and-test.sh` | `Ran 1111 tests, 1096 results as expected, 0 unexpected, 15 skipped` | the same line |
| parent configuration | 27 files, 2 renamed | 11 ERT files | see below | the same counts for each file |
| Oh My Pi | 24 files | 9 test files, `check:types` | 1 failure in `test/spawn-command.test.ts` | the same |
| Intake tool | 20 files | `bun test` | 144 pass | 144 pass |
| dotfiles | `misc/bin/ea` | read | | calls `leo/omp-ade-start-agent` |

- A batch Emacs loads `omp-ade` and `(apropos-internal "omp-ide")` is `nil`.
- The old-name search finds nothing in the package, the parent, and the Intake tool. In Oh My Pi it finds only the names of rule 0.
- The origin lines of the README (6) and the `Yoav Orot` lines (2 in each of 11 files) are equal.
- The formatter changed no file, because the new prefix has the same length.
- The parent ERT files fail the same tests before and after: `init-ai-command` 5, `init-ai-file` 4, `init-keybindings` 1, `init-magit-worktree` 16, `init-terminal` 14, `init-ui` 6, `init-vertico` 6, `pkg-omp-ade` 21. `init-magit-display` gives no result line before and after.
- The constitution has version 2.0.2 (the package name only).

## Names outside the repositories that change at the cutover

- Hosted repositories: `Axiweave/omp-ide.el`, `yufu/omp-ide.el` on Gitea, and `Axiweave/omp-ide-intake`.
- Directories: the submodule path `site-lisp/omp-ide.el`, the checkout `~/agents/omp-ide-intake`, `~/.config/oi-intake`, `~/.local/state/oi-intake`, and the link `~/.bun/bin/oi`.
- Saved state: the `persist` file `omp-ide-manager--persisted-state`, the saved layouts, `savehist`, `custom.el`, and the Projectile bookmarks.
- Agent data: the memory and session keys of the package directory, and the live guidance of the dispatch agent (skill `oi-dispatch-launch`).
- Oh My Pi on `ramhorn`, `v12mac`, and `v12dev`. `vps` keeps its binary by the decision of the user.
- A git configuration key `omp-ide.worktree-backend` is now `omp-ade.worktree-backend`. No repository on this machine sets it.

## Cutover

The results go below when the cutover is complete.
