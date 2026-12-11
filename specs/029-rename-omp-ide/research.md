# Research: Rename the Package to omp-ide.el

All facts below are from the repositories and the live Emacs on 2026-12-11.

## R1. How to change about 19,600 occurrences

- **Decision**: One ordered, literal, scripted replacement over the tracked files, then `git mv` for the file names, then `./scripts/format-and-clean.sh`. The script is a throwaway and does not go into a repository. The order of the rules is in [data-model.md](data-model.md).
- **Rationale**: The old name is a fixed string with no other meaning in the code. A literal replacement is complete and easy to check with one search. New symbols are 11 characters shorter, so the indentation of continuation lines changes. The formatter corrects that, and CI fails without it.
- **Alternatives considered**: An editor refactor per symbol (thousands of symbols, no gain). `define-obsolete-*` aliases (FR-003 prohibits them).

## R2. What must not change

- **Decision**: Protect these strings before the replacement and restore them after it:
  - `manzaltu/claude-code-ide.el` (README line 20 and the five screenshot links).
  - Nothing else. The Intake tool name `cci-intake` changes by rule 4 to `oi-intake`.
- **Decision**: These do not match a rule and stay as they are: `Copyright` and `Author` lines, `LICENSE`, `CLAUDE.md`, `.claude/`, `~/.claude/ide/`, `~/.omp/ide/`, `record-claude-messages.sh`, the agent name `claude`, `specs/001` to `specs/028`.
- **Decision**: `cc-manager` (7 doc strings, README, tests) becomes `oi-manager`, and the buffer name `*cc-shell:%s*` becomes `*oi-shell:%s*`. The parent configuration matches these names in 5 files and changes with them.
- **Rationale**: FR-004, FR-007, FR-015, FR-016, FR-017, FR-018.
- **Check by hand**: The 48 occurrences of "Claude Code IDE". Text about this package becomes "OMP IDE". Text about the IDE protocol of the Claude Code Agent stays.

## R3. Short forms

- **Decision**: The word `cci` becomes `oi` and `CCI` becomes `OI` wherever it is a whole short form: `cci-`, `cci_`, `CCI_`, `cci.enabled` (a git configuration key in test fixtures), and the command name `=cci=` in the README. The test file prefix `ccide-` becomes `oi-`. `CLAUDE_CODE_IDE_CLIENT` → `OMP_IDE_CLIENT`.
- **Facts**: The short form is in the default of `claude-code-ide-zmx-session-prefix` (`"cci-"`), in zmx label keys, in `scripts/remote-worktree-runner.sh` (334 lines with a match: `cci_*` shell functions, `CCI_PRIVATE_DIR` and other variables), in the wire string `protocol=cci-worktree-1`, and in `/tmp/cci-worktree.XXXXXXXXXX`.
- **Trap**: Lisp strings hold shell text with escapes, for example `"\ncci_plan"` and `"\tcci-role="`. A letter comes directly before `cci` there, so a rule that requires a non-letter before `cci` misses them. The replacement treats `\n` and `\t` before `cci` as a boundary.
- **Rationale**: The runner script and its Emacs caller ship together and Emacs stages the script for each operation. No remote host keeps an installed copy, so both sides change in one commit with no version step.

## R4. Outside consumers

| Consumer | Location | What it uses | Change |
|---|---|---|---|
| Oh My Pi | `~/agents/oh-my-pi` (`fork` = `Axiweave/oh-my-pi`, branch `main`), `packages/coding-agent` | Writes `cci-` session names and the label keys in `src/session/sibling-spawn.ts`, `src/modes/interactive-mode.ts`, `src/commands/launch-session.ts`, `src/modes/types.ts`. Calls `claude-code-ide-session-editor-request` from `src/utils/external-editor.ts`. Mentions the package in comments, `docs/`, `UPSTREAM_DIVERGENCES.md`, `CHANGELOG.md`, and 9 test files. | Same rules. Do not edit old `CHANGELOG.md` entries. Build again, because `dist/cli.js` contains the old names. |
| Intake tool | `~/agents/cci-intake` (`Axiweave/cci-intake`), `package.json` name `cci-intake`, command `cci` | Reads and writes `cci-state`, `cci-turn`, `cci-launch`, `cci-origin`, `cci-role`, `cci-wt-*`. Calls `claude-code-ide-adopt-session`, `claude-code-ide-master`, `claude-code-ide-intake-confirm`, `claude-code-ide-intake-mode`. Own settings `CCI_INTAKE_CONFIG`, `CCI_LINEAR_URL`, and `~/.config/cci-intake/` (`config.toml`, `linear-key`, `master-token`, `token`). | Same rules, so the short name `oi-intake` and the command `oi` are in each place except one. The repository gets the full name `Axiweave/omp-ide-intake`, and the checkout moves to `~/agents/omp-ide-intake`. Move `~/.config/cci-intake` to `~/.config/oi-intake`. It has uncommitted user changes in 5 files. |
| `ea` script | `~/dotfiles_new/misc/bin/ea` (`~/bin/ea` is a link) | Calls `leo/claude-code-ide-start-agent`. | Rule 1. |
| Intake configuration | `~/.config/cci-intake/config.toml` | Line 11 keys the package as `[projects."claude-code-ide.el"]`, line 12 has the old absolute path, and lines 2, 57, 71 name the old configuration directory. | Apply the rules after the directory moves. |
| Dispatch agent guidance | `~/.omp/agent/memories/--Users-fuyu0425-agents-dispatch--/` (`skills/cci-dispatch-launch/`, `MEMORY.md`, `memory_summary.md`) | Tells dispatch to run `cci launch claude-code-ide.el`, and says that `v12dev` runs its own copy of `cci`. | Apply the rules. Rename the skill to `oi-dispatch-launch`. Find and update the Intake copies on remote hosts. |
| Personal configuration | `~/.spacemacs.d-30` | 26 files. The largest are `lisp/pkgs/pkg-claude-code-ide.el` (293 lines with a match) and `tests/pkg-claude-code-ide-test.el` (638). | Same rules. Rename the two files to `pkg-omp-ide.el` and `pkg-omp-ide-test.el`. |
| Remote hosts | `ramhorn`, `vps`, `v12mac`, `v12dev` | The Oh My Pi installed there writes the label keys. | Update Oh My Pi there with the method the user already uses. Confirm on each host before the first Session. |

`~/agents/dispatch` has no reference to the old names. An earlier draft of the spec named it by mistake.

## R5. Live Sessions

- **Fact**: zmx has no rename. The name is fixed at `zmx attach NAME`. `zmx set` changes labels only.
- **Fact (local host)**: three `cci-` Sessions are alive: `cci-omp-claude-code-ide-el-BA0Gn3` (this work), `cci-omp-personal-gkm9eF`, `cci-omp-spacemacs-d-30-pAMcTG`. Four `zsh-omp-*` Sessions do not use the prefix and are not affected.
- **Decision**: List the `cci-` Sessions on the local host and on the four remote hosts. After the user approves, end all of them except the Session that does this work. No label move, because the Sessions end.

## R6. Saved state

- **Fact**: The only saved state with the package name is the `persist` file `~/.emacs.d.spacemacs-32/persist/claude-code-ide-manager--persisted-state`. `persist` names the file after the symbol.
- **Decision**: With Emacs stopped, rename the file to `omp-ide-manager--persisted-state` and apply the same replacement rules to its content. This is a one-off step by hand.
- **Rationale**: FR-012. The saved rows keep old `cci-` session names. Those Sessions are ended, so the rows show as not alive, the same as after a reboot today.
- **Other state that moves**: `~/.config/cci-intake/` → `~/.config/oi-intake/`. The default of the package option for the Intake token file changes to the new path.

## R7. Repositories, remotes, and the submodule

- **Decision**: `gh repo rename omp-ide.el --repo Axiweave/claude-code-ide.el`, then rename the Gitea repository `yufu/claude-code-ide.el` in its settings, then `git remote set-url` for `origin` and `gitea`.
- **Decision**: In the parent repository: `git mv site-lisp/claude-code-ide.el site-lisp/omp-ide.el`, then change the submodule name and URL in `.gitmodules` and `.git/config`, and move `.git/modules/site-lisp/claude-code-ide.el` to the new name (with the `gitdir` and `core.worktree` paths). Then `git submodule sync`.
- **Rationale**: SC-001 and User Story 3 scenario 2 require that a search of the parent finds no old name, and the submodule name is in `.gitmodules`. GitHub redirects the old address, but FR-009 does not let the work depend on it.
- **Alternatives considered**: Change only the path and URL and keep the old submodule name (leaves the old name in `.gitmodules`).

## R8. Order of the work

- **Decision**: Edit in place first, move the directory last.
- **Rationale**: The Session that does the work runs in the old directory. The directory move breaks its paths, so it is the last step, and a new Session or the user does the final validation. The running Emacs keeps the old code in memory until the restart, so the edits do not disturb it.
- **Fact**: The package working tree has uncommitted user changes in 7 files, and the parent has more than 15. A mass replacement on top of them mixes two changes. The user commits or sets aside the package changes first.

## R9. Stale build output

- **Decision**: Delete `*.elc` in the package directory and the `claude-code-ide*` entries in `~/.emacs.d.spacemacs-32/eln-cache/` at cutover.
- **Fact**: No `*.elc` is in the package directory now. The untracked backup files `claude-code-ide-manager.el~` and `claude-code-ide-remote-worktree.el~` are the user's and stay.

## R10. Agent data keyed by the directory path

- **Fact**: `~/.omp/agent/memories/--Users-fuyu0425-.spacemacs.d-30-site-lisp-claude-code-ide.el--/` holds the project memory. Session history uses the same key form.
- **Decision**: Move both to the new key at cutover. The user said that each place uses the new name. Agents act on the live guidance (`MEMORY.md`, `memory_summary.md`, `skills/`), so it gets the new names. The records (`raw_memories.md`, `rollout_summaries/`, session history) stay as they are.

## R11. Tests

- **Fact**: `claude-code-ide-tests.el` has 1,112 `ert-deftest` forms.
- **Decision**: No new test. The gate count before and after must be equal (FR-005, SC-003). Record the baseline line of `./scripts/compile-and-test.sh` before the first edit.
- **Rationale**: A rename has no new logic. A test of names would copy the replacement table. The proof is the gate, the old-name search, and the live run in [quickstart.md](quickstart.md).
