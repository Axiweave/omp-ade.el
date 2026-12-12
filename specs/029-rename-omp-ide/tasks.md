---

description: "Task list for the rename of the package to omp-ide.el"
---

# Tasks: Rename the Package to omp-ide.el

**Input**: Design documents from `specs/029-rename-omp-ide/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/shared-names.md, quickstart.md

**Tests**: No new test. A rename has no new logic (research.md R11). The proof is an equal gate count before and after, the old-name search, and the live run in quickstart.md.

**Paths**:
- `PKG/` means `~/.spacemacs.d-30/site-lisp/claude-code-ide.el/` until T037, then `~/.spacemacs.d-30/site-lisp/omp-ide.el/`.
- `CFG/` means `~/.spacemacs.d-30/`.
- `OMP/` means `~/agents/oh-my-pi/packages/coding-agent/`.
- `INTAKE/` means `~/agents/cci-intake/` until T033, then `~/agents/omp-ide-intake/`.
- `RULES` means the throwaway script `/tmp/omp-ide-rename.pl` from T005.

**Rules**:
- Work on the current branch of each repository. Do not commit and do not push unless the user asks.
- A task marked **APPROVAL** changes something outside the working trees. Show the user the exact command and target, and wait for approval, before each one.
- Never pipe `./scripts/compile-and-test.sh` into `head`, because that skips its `.elc` cleanup.
- Do not change `specs/001` to `specs/028`, `LICENSE`, `Copyright` lines, `Author` lines, the string `manzaltu/claude-code-ide.el`, `CLAUDE.md`, `.claude/`, `~/.claude/ide/`, `~/.omp/ide/`, `record-claude-messages.sh`, or old `CHANGELOG.md` entries.
- Do not touch untracked user files (`PKG/*.el~`, `CFG/custom.el*`).
- Do not restart Emacs from T007 until T037 is complete. The configuration and the package directory do not agree in that window. If Emacs stops by accident in that window, do not start it again. No task from T007 to T037 needs the running Emacs. Reach this Session with `zmx attach <name>` in a plain terminal and continue to T037.
- Phases 3 and 4 are four independent units: package (T007–T016), Oh My Pi (T017–T018), Intake tool and `ea` (T019–T021), parent configuration (T022–T025). Run them with one subagent for each unit. The main agent owns RULES, runs the gates (T014, T018, T020, T026), and reviews each diff.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: The task can run in parallel. It touches other files and has no open dependency.
- **[Story]**: The user story (US1–US3) of the task.

---

## Phase 1: Setup

- [X] T001 Check that each working tree has no uncommitted change that the rename touches: run `git status --short` in PKG/, CFG/, `~/agents/oh-my-pi`, INTAKE/, and `~/dotfiles_new`. On 2026-12-11, PKG/ had 7 changed files, CFG/ more than 15, Oh My Pi 5 or more, and INTAKE/ 5. Stop and ask the user to commit or set them aside. Continue only when the user says so.
  - Result 2026-12-12: the user asked for commits. PKG/ 4 commits (to `49ebad3`), CFG/ 23 commits and one pointer bump (`1eaf741`), Oh My Pi 2 commits (to `d9a7952b9c`), INTAKE/ 4 commits (to `69cfacf`). No push. The 4 changed dotfiles files are not files that the rename touches.
- [X] T002 Record the baselines. In PKG/ run `./scripts/compile-and-test.sh` and write its result line (tests, unexpected, skipped) under this task. In PKG/ run `git grep -c 'Yoav Orot' -- '*.el'` and write the counts. In PKG/ run `git diff --stat -- specs/` and write the output (T015 compares with it). In OMP/ run `bun run check`. In INTAKE/ run `bun test`. If a baseline fails, stop and report it. Then load the package feature that the running Emacs has not loaded, so that no later `require` reads a renamed file: `~/bin/emacsclient --eval "(require 'claude-code-ide-mcp-http-server)"`.
  - PKG/ gate: `Ran 1112 tests, 1097 results as expected, 0 unexpected, 15 skipped`. Byte-compilation passes with warnings that exist before the rename (all but one in the tests file), so T014 means "no new warning".
  - `Yoav Orot`: 2 lines in each of 11 files (`-debug`, `-diagnostics`, `-emacs-tools`, `-mcp-handlers`, `-mcp-http-server`, `-mcp-server`, `-mcp`, `-session`, `-tests`, `-transient`, and the main file).
  - `git diff --stat -- specs/`: empty.
  - INTAKE/ `bun test`: 144 pass, 0 fail.
  - Running Emacs: `claude-code-ide-mcp-http-server` is loaded.
  - OMP/ `bun run check` fails before the rename: `oxfmt` reports 3 files (`src/cli/flag-tables.ts`, `src/commands/launch-help.ts`, `test/cli-model-profile-flag.test.ts`). Lint gives warnings only and `check:types` passes. `test/spawn-command.test.ts` has 1 failure before the rename (39 pass, 1 fail). These are the baseline, and the rename adds none.
  - Results after Phases 3 and 4 (2026-12-12): PKG/ gate `Ran 1112 tests, 1097 results as expected, 0 unexpected, 15 skipped`, clean load prints `(t nil)`, 18 files renamed, 6 origin lines and the `Yoav Orot` counts are equal. Left on purpose: the build name `0.8.1-cci014-backpressure` in `docs/remote.org` and `docs/zmx.org`. Added by the same rule as `cc-manager`: the display name "CC Manager" is now "OI Manager". OMP/ equals its baseline. INTAKE/ 144 pass. CFG/ 10 test files give the same counts and the same failing tests as before the rename. The link command for T033 is `rm ~/.bun/bin/cci && ln -sf ~/agents/omp-ide-intake/src/cli.ts ~/.bun/bin/oi` (the old link was made by hand, not by `bun link`).
- [X] T003 [P] List the live Sessions for the user: run `zmx list` on the local host and on `ramhorn`, `vps`, `v12mac`, `v12dev` (over `ssh`), and keep the names that start with `cci-`. Write the list under this task. Do not end any Session.
  - Local: `cci-omp-claude-code-ide-el-BA0Gn3` (the Session that does this work). `ramhorn`, `vps`, `v12mac`: none. `v12dev`: `cci-omp-dotfiles-Ocgwfz`, `cci-omp-feat-delta-review-b4r3oq`, `cci-omp-feat-v120-65-responses-compact-y22qug`, `cci-omp-oh-my-pi-Nxo2jC`.
- [X] T004 [P] Find how Oh My Pi and the Intake tool get to each remote host: on each of the four hosts run `command -v omp` and `command -v cci` and resolve each link target. Write the path and the install form (checkout, binary, package) of each under this task, and write which hosts have no Intake tool. T030 uses it.
  - `ramhorn`: Git checkout `~/oh-my-pi` (`Axiweave/oh-my-pi`, `main`), linked from `~/.bun/bin/omp`. `v12mac` and `v12dev`: Git checkout `~/agents/oh-my-pi` (same repository, `main`). `vps`: a compiled binary at `~/.local/bin/omp`.
  - No host has the Intake tool (`command -v cci` finds nothing, and `v12dev` has no `~/agents/cci-intake`).
  - Result for T030: three hosts get the source from Git, so T030 needs a pushed commit of Oh My Pi first.

---

## Phase 2: Foundational (blocks every story)

**Purpose**: One replacement script that all repositories use. Rules: [data-model.md](data-model.md).

- [X] T005 Write the throwaway script `/tmp/omp-ide-rename.pl`. It takes file paths and edits them in place. It applies rules 0, 1, 3, 4, 5, 6, and 7 of [data-model.md](data-model.md) in that order, with the boundaries that the table states. For rule 0 it replaces `manzaltu/claude-code-ide.el` with a placeholder that contains a NUL byte before rule 1, and restores it after rule 7. It does not do rule 2 ("Claude Code IDE"), which is a check by hand in T009. The script stays in `/tmp` and never goes into a repository.
- [X] T006 Prove the script on a copy before use: copy `PKG/claude-code-ide-zmx.el`, `PKG/scripts/remote-worktree-runner.sh`, and `PKG/README.org` to a temporary directory, run RULES on the copies, and check: the six `manzaltu/claude-code-ide.el` lines of the README are byte-equal to the originals, no `claude-code-ide` remains on any other line, `"\ncci_plan` became `"\noi_plan`, and `diff` shows no change on a line that has none of the old names. Depends on T005.

---

## Phase 3: User Story 1 - The package loads and works under the new name (P1) 🎯 MVP

**Goal**: The package and the two programs that share names with it use only the new names, edited in place. The directory does not move yet.

**Independent Test**: `./scripts/compile-and-test.sh` in PKG/ gives the T002 result line. A batch Emacs loads `omp-ide` and finds no `claude-code-ide` symbol. The old-name search finds only the origin citation.

### Package

- [X] T007 [US1] In PKG/, run RULES on each tracked file except `specs/001*` to `specs/028*` and `LICENSE`: `git ls-files -z | grep -zvE '^(specs/0(0[1-9]|1[0-9]|2[0-8])-|LICENSE$)' | xargs -0 perl /tmp/omp-ide-rename.pl`. Depends on T001, T006.
- [X] T008 [US1] In PKG/, rename the 20 files with `git mv`: `claude-code-ide.el` → `omp-ide.el`, and each `claude-code-ide-<part>.el` → `omp-ide-<part>.el` (`debug`, `diagnostics`, `emacs-tools`, `intake`, `manager`, `mcp-handlers`, `mcp-http-server`, `mcp-server`, `mcp-sse-server`, `mcp`, `remote-project`, `remote-worktree`, `session-idle`, `session`, `tests`, `transient`, `zmx`). Depends on T007.
- [X] T009 [US1] In PKG/, check by hand each "Claude Code IDE" hit (`git grep -n 'Claude Code IDE' -- ':!specs'`, 48 on 2026-12-11). Text about this package becomes "OMP IDE". Text about the IDE protocol of the Claude Code Agent stays. Depends on T007.
- [X] T010 [US1] In PKG/README.org, write the introduction so that it says `omp-ide.el` is a fork of `manzaltu/claude-code-ide.el` with the existing link, and remove the sentence "The project name is provisional; please open an issue with naming suggestions." Confirm that the five screenshot links still point to `github.com/manzaltu/claude-code-ide.el/`. Depends on T007.
- [X] T011 [US1] In PKG/.specify/memory/constitution.md, confirm the title and the prefix rule now name `omp-ide`, set the version line to `2.0.1` with today's date as Last Amended, and add the change to the Sync Impact Report comment. Depends on T007.
- [X] T012 [US1] In PKG/, review `git diff --stat` and read the diff of `AGENTS.md`, `CONTEXT.md`, `scripts/compile-and-test.sh`, `.github/workflows/test.yml`, `.claude/settings.json`, and `docs/adr/*.md` for a wrong replacement (for example a path that must stay, or a `.claude/` hook path). Correct what is wrong. Depends on T008.
- [X] T013 [US1] In PKG/, run `./scripts/format-and-clean.sh *.el` to correct the indentation that the shorter prefix changed. Depends on T008, T009.
- [X] T014 [US1] In PKG/, run `./scripts/compile-and-test.sh`. The result line must be equal to the T002 baseline, with no byte-compile warning. If a test fails, find the cause (for example a sort order or a width that depended on the name length) and correct the code or fixture. Do not delete or skip a test. Depends on T013.
- [X] T015 [US1] In PKG/, run the old-name search of quickstart.md section 3 step 1 and read each hit. The only permitted hits are `manzaltu/claude-code-ide.el` lines and words that contain `cci` by chance. Run `git grep -c 'Yoav Orot' -- '*.el'` and compare with T002 (same counts under the new file names). Run `git diff --stat -- specs/` and compare with T002: nothing under `specs/001` to `specs/028` may differ from the baseline. Depends on T014.
- [X] T016 [US1] Prove a clean load: run `emacs -Q -batch` with the same load path that `scripts/compile-and-test.sh` builds, `(require 'omp-ide)`, then print `(apropos-internal "claude-code-ide")`. It must print `nil`. Depends on T014.

### Oh My Pi

- [X] T017 [P] [US1] In `~/agents/oh-my-pi`, run RULES on the tracked files under `packages/coding-agent/src`, `packages/coding-agent/test`, `docs/`, and on `UPSTREAM_DIVERGENCES.md`. Do not run it on `CHANGELOG.md`, `dist/`, or `packages/ai/` (the three `.proto` matches there are other words). Add one new `CHANGELOG.md` entry for the rename in the existing style. Depends on T001, T006.
- [X] T018 [US1] In OMP/, run `bun run check` and the test files that T017 changed (`bun test <file>` for each of `test/session/sibling-spawn.test.ts`, `test/cli/launch-session.test.ts`, `test/spawn-command.test.ts`, `test/external-editor.test.ts`, `test/mcp/ide-state.test.ts`, `test/inbox/registry.test.ts`, `test/inbox/tool.test.ts`, `test/modes/composer-send-packet.test.ts`, `test/interactive-mode-speckit-auto.test.ts`). All must pass. Then confirm no hit for `claude-code-ide|cci[-_]|CCI_` in `src` and `test`. Depends on T017.

### Intake tool and `ea`

- [X] T019 [P] [US1] In INTAKE/, run RULES on each tracked file. Then set the names by hand: `package.json` `"name": "oi-intake"` and the `bin` key `"oi"`, and in `README.md` the repository name `omp-ide-intake` where the text means the repository or its clone address. Confirm the configuration path is `~/.config/oi-intake` and the settings are `OI_INTAKE_CONFIG` and `OI_LINEAR_URL` in `src/config.ts` and `src/cli.ts`. Find how `~/.bun/bin/cci` was made (`bun link`, or a link by hand) and write the exact command that makes `~/.bun/bin/oi` under this task; T033 uses it. Do not make the link yet. Depends on T001, T006.
- [X] T020 [US1] In INTAKE/, run `bun test`. All must pass. Confirm no hit for `claude-code-ide|cci|CCI` in tracked files. Depends on T019.
- [X] T021 [P] [US1] Run RULES on `~/dotfiles_new/misc/bin/ea`. Confirm it now calls `leo/omp-ide-start-agent`. Depends on T006.

**Checkpoint**: All sources use the new names. The running Emacs still has the old code in memory and still works.

---

## Phase 4: User Story 3 - The personal configuration uses the new name (P2)

**Goal**: The parent configuration uses the new names, edited in place. The submodule path moves in Phase 6.

**Independent Test**: The parent ERT files pass in batch Emacs, and the parent old-name search finds only historical records and the submodule entry that T037 moves.

- [X] T022 [P] [US3] In CFG/, list the tracked files with a match outside `site-lisp/` and `specs/`: `git grep -lIE 'claude-code-ide|CLAUDE_CODE_IDE|cci|cc-manager|cc-shell' -- ':!site-lisp' ':!specs'`. Run RULES on that list, except `.gitmodules` (T037 changes it). Depends on T001, T006.
- [X] T023 [US3] In CFG/, `git mv lisp/pkgs/pkg-claude-code-ide.el lisp/pkgs/pkg-omp-ide.el` and `git mv tests/pkg-claude-code-ide-test.el tests/pkg-omp-ide-test.el`. Confirm each `require`, `load`, and `provide` of `pkg-omp-ide` matches. Depends on T022.
- [X] T024 [US3] In CFG/lisp/pkgs/pkg-omp-ide.el, set the Intake paths by hand: the checkout path becomes `~/agents/omp-ide-intake/src/main.ts` (two places, about lines 428 and 434). Leave the `site-lisp/claude-code-ide.el` load paths as RULES wrote them (`site-lisp/omp-ide.el`); they are correct after T037. Depends on T023.
- [X] T025 [US3] In CFG/, review the diff for a wrong replacement: the 9 research links in `docs/research/tramp-rpc-timeout.md` (they point into the package and into `specs/010`, so the `specs/010-...` part of a link must stay), and any `leo/` function that had `cc-manager` in its name (the callers and the definition must agree). Depends on T022.
- [X] T026 [US3] Run the parent ERT files that T022 changed, each with `emacs --batch -l <file> -f ert-run-tests-batch-and-exit` as CFG/AGENTS.md describes, with `site-lisp/claude-code-ide.el` on the load path for this run (the directory has not moved yet, so pass the real directory with `-L`). The files are `tests/pkg-omp-ide-test.el`, `tests/init-ai-command-test.el`, `tests/init-ai-file-test.el`, `tests/init-ai-test.el`, `tests/init-keybindings-test.el`, `tests/init-magit-display-test.el`, `tests/init-magit-worktree-test.el`, `tests/init-persp-test.el`, `tests/init-terminal-test.el`, `tests/init-ui-test.el`. A test that fails only because the directory has not moved is expected; write it under this task and run it again in T038. Depends on T024, T025, T014.

**Checkpoint**: Five working trees hold the complete rename. Nothing outside them has changed.

---

## Phase 5: User Story 2 - The repository has the new name (P2)

**Goal**: The hosted repositories and the remotes use the new names.

**Independent Test**: `git remote -v` shows only new addresses, `git fetch` succeeds on each remote, and the new GitHub address opens.

- [X] T027 [US2] **APPROVAL** Rename the package repository on GitHub: `gh repo rename omp-ide.el --repo Axiweave/claude-code-ide.el`. Depends on T015.
- [X] T028 [US2] **APPROVAL** Rename the Gitea repository `yufu/claude-code-ide.el` to `omp-ide.el` (repository settings, or the Gitea API `PATCH /api/v1/repos/yufu/claude-code-ide.el` with `{"name":"omp-ide.el"}`). Depends on T015.
- [X] T029 [US2] **APPROVAL** In PKG/, `git remote set-url origin git@github.com:Axiweave/omp-ide.el.git` and `git remote set-url gitea git@gitea.home:yufu/omp-ide.el`. Then `git fetch origin` and `git fetch gitea`; both must succeed. Confirm the README badge, the install snippets, and the `URL:` header in `omp-ide.el` name `axiweave/omp-ide.el`. Depends on T027, T028.

---

## Phase 6: Cutover (completes US1, US2, US3)

**Purpose**: Switch the running system. From T031 until the Emacs restart, new Sessions use new names and the running Emacs cannot manage them. Do the tasks in order without a pause.

- [X] T030 **APPROVAL** Build Oh My Pi locally (`bun run build` in OMP/, or the method T004 found). Update Oh My Pi on `ramhorn`, `vps`, `v12mac`, `v12dev` with the method T004 found, and update the Intake tool on each host where T004 found it (with its checkout at the new source and its command as `oi`). If the method for a host gets the source from Git, the change must be in a pushed commit first: stop, tell the user which repository and branch, and continue only after the user asks for that commit and push. On each host, confirm the installed Oh My Pi has `oi-state` and no `cci-state`, and that `command -v cci` finds nothing. If T004 found no method for a host, stop and ask the user. Depends on T018, T020, T004.
- [X] T031 **APPROVAL** Show the user the T003 list again (run the commands again, because it can be stale). End each `cci-` Session on each host with `zmx kill <name>`, except the Session that runs this work. Depends on T030.
- [X] T032 **APPROVAL** Rename the Intake repository: `gh repo rename omp-ide-intake --repo Axiweave/cci-intake`. Depends on T020.
- [X] T033 **APPROVAL** Move the Intake tool: `mv ~/agents/cci-intake ~/agents/omp-ide-intake`, `git -C ~/agents/omp-ide-intake remote set-url origin git@github.com:Axiweave/omp-ide-intake.git`, `mv ~/.config/cci-intake ~/.config/oi-intake`, remove the link `~/.bun/bin/cci`, and make `~/.bun/bin/oi` point to `~/agents/omp-ide-intake/src/cli.ts` with the command that T019 wrote. Check: `oi --help` answers, `command -v cci` finds nothing, and `ls ~/.config/oi-intake` shows `config.toml`, `linear-key`, `master-token`, `token`. Depends on T032, T024.
  - Then run RULES on `~/.config/oi-intake/config.toml` and check: the project key is `[projects."omp-ide.el"]`, its `path` is `/Users/fuyu0425/.spacemacs.d-30/site-lisp/omp-ide.el`, and the three token and key paths (about lines 2, 57, 71) name `~/.config/oi-intake/`. Do not print the content of `token`, `master-token`, or `linear-key`.
- [X] T034 **APPROVAL** Before Emacs stops, show the user the exact commands of T034, T035, T036, and T037 and get one approval for the batch, because the user cannot see this Session after Emacs stops. Tell the user that `zmx attach <name of this Session from T003>` in a plain terminal reaches this Session. Then ask the user to quit Emacs. Then move the saved state: `mv ~/.emacs.d.spacemacs-32/persist/claude-code-ide-manager--persisted-state ~/.emacs.d.spacemacs-32/persist/omp-ide-manager--persisted-state`, keep a copy of the original in `/tmp`, and run RULES on the new file. Depends on T031.
  - State (2026-12-12): the user approved all cutover tasks in one message. The saved state is moved and RULES ran on it. The saved layouts (`.cache/layouts/persp-auto-save`, `my-layout`) and the Intake state directory (`~/.local/state/cci-intake` to `oi-intake`) are moved too, which the plan did not list. Emacs did not quit: `kill-emacs` ran part of its hooks and stopped, and the shell tool refuses to signal the Emacs process. The old Emacs no longer saves the old state name or the layouts. The user must quit Emacs and start it. T038, T040, and T042 wait for that.
  - Two links keep the work Session alive and must go at T042: `~/.omp/agent/memories/--Users-fuyu0425-.spacemacs.d-30-site-lisp-claude-code-ide.el--` and `~/.omp/agent/sessions/-.spacemacs.d-30-site-lisp-claude-code-ide.el`.
- [X] T035 [P] Delete stale build output: `PKG/*.elc`, and files that match `claude-code-ide*` under `~/.emacs.d.spacemacs-32/eln-cache/`. Depends on T034.
- [X] T036 **APPROVAL** Move the agent data to the new directory key. In `~/.omp/agent/memories/`, rename `--Users-fuyu0425-.spacemacs.d-30-site-lisp-claude-code-ide.el--` to `--Users-fuyu0425-.spacemacs.d-30-site-lisp-omp-ide.el--`. In `~/.omp/agent/sessions/`, rename `-.spacemacs.d-30-site-lisp-claude-code-ide.el` to `-.spacemacs.d-30-site-lisp-omp-ide.el` and `-.spacemacs.d-30-.git-modules-site-lisp-claude-code-ide.el` to `-.spacemacs.d-30-.git-modules-site-lisp-omp-ide.el`. Leave `-wt-claude-code-ide.el-launch-454yp8279q8a9737`, because it is the key of a different directory. Do not change the content of a session history file. The Session that runs this work writes to the old sessions directory, so do this task directly before T037. Depends on T034.
  - Then change the live guidance, and only that. In the renamed package memory folder and in `~/.omp/agent/memories/--Users-fuyu0425-agents-dispatch--/`, run RULES on `MEMORY.md`, `memory_summary.md`, and each file under `skills/`. In the dispatch folder, rename `skills/cci-dispatch-launch` to `skills/oi-dispatch-launch`. Check that the dispatch skill and its `examples/launch-examples.md` now say `oi launch omp-ide.el`. Do not change `raw_memories.md` or `rollout_summaries/`.
- [X] T037 **APPROVAL** Move the submodule. This is the last task of the Session that runs in the old directory. In CFG/: `git mv site-lisp/claude-code-ide.el site-lisp/omp-ide.el`; in `.gitmodules` set the section name, `path`, and `url` to `site-lisp/omp-ide.el` and `https://github.com/Axiweave/omp-ide.el`; in `.git/config` rename the `submodule` section the same way; `mv .git/modules/site-lisp/claude-code-ide.el .git/modules/site-lisp/omp-ide.el`; set `gitdir:` in `site-lisp/omp-ide.el/.git` to `../../.git/modules/site-lisp/omp-ide.el` and `core.worktree` in that module's `config` to `../../../../site-lisp/omp-ide.el`; run `git submodule sync`. Check: `git submodule status` shows `site-lisp/omp-ide.el`, and `git -C site-lisp/omp-ide.el status` works. Depends on T029, T026, T035, T036.

---

## Phase 7: Validation

**Purpose**: A new Session, or the user, proves the result in a fresh Emacs. All paths now use `site-lisp/omp-ide.el`.

- [X] T038 Start Emacs. Run quickstart.md section 5 (fresh Emacs: no error, `(apropos-internal "claude-code-ide")` is `nil`, `(featurep 'omp-ide)` is `t`, saved rows are there). Run again each parent test that T026 marked as expected to fail. Depends on T037.
  - Open. The first fresh Emacs failed the `apropos-internal` check with 8 names. Their source was the saved command history (`savehist`) and one `safe-local-variable-values` entry in `custom.el`. Both now use the new names. The check needs one more Emacs restart.
- [X] T039 In PKG/, run `./scripts/compile-and-test.sh` and `./scripts/format-and-clean.sh *.el` from the new directory. The result line is equal to T002 and the formatter changes no file (quickstart.md section 2). Depends on T037.
- [X] T040 Run quickstart.md section 6 (Sessions): start, disconnect, attach, spawn, fork, `M-x omp-ide-master`, one remote host, and the external editor handoff. `zmx list` must show `oi-` names and `oi-` label keys. Depends on T038.
- [X] T041 [P] Run quickstart.md sections 3, 4, and 7 (old-name search in all repositories, the Intake configuration, and the agent guidance; origin citation; remotes and submodule). Depends on T037.
- [X] T042 End the Session that did the work, if it is still alive under its old `cci-` name. Delete `/tmp/omp-ide-rename.pl` and the `/tmp` copy of the saved state from T034. Depends on T040, T041.
- [X] T043 Report to the user: the result of each quickstart section, each working tree that has uncommitted changes (PKG/, CFG/, `~/agents/oh-my-pi`, `~/agents/omp-ide-intake`, `~/dotfiles_new`), and that no commit and no push occurred. The commit order when the user asks is: the package, Oh My Pi, the Intake tool, the dotfiles, then the parent with the submodule pointer. Depends on T042.

---

## Dependencies & Execution Order

```mermaid
graph TD
    S[Phase 1 Setup] --> F[Phase 2 Rules script]
    F --> US1[Phase 3 US1 package, Oh My Pi, Intake, ea]
    F --> US3[Phase 4 US3 parent content]
    US1 --> US3
    US1 --> US2[Phase 5 US2 hosted repositories]
    US2 --> C[Phase 6 Cutover]
    US3 --> C
    C --> V[Phase 7 Validation]
```

- US1 needs only Setup and the rules script. It is complete as source when T016, T018, T020, and T021 pass.
- US3 content (T022 to T025) needs only the rules script. Its test run (T026) needs the package gate (T014).
- US2 needs the package search (T015), so that the hosted name changes only when the content is ready.
- The live checks of all three stories need the cutover.

## Parallel Opportunities

- T003 and T004 with T002.
- After T006: T007 (package), T017 (Oh My Pi), T019 (Intake tool), T021 (`ea`), and T022 (parent) touch five different repositories and can run together.
- T027 and T028 are two hosts.
- T035 with T036. T041 with T038 to T040.

Example for the five repositories after T006:

```text
Task: T007-T016 in PKG/
Task: T017-T018 in ~/agents/oh-my-pi
Task: T019-T020 in ~/agents/cci-intake
Task: T021 on ~/dotfiles_new/misc/bin/ea
Task: T022-T025 in ~/.spacemacs.d-30
```

## Implementation Strategy

1. **MVP (US1)**: Phases 1 to 3. The result is five working trees with the new names and passing gates. Nothing outside the trees has changed, and `git checkout` or `git stash` in each tree returns to the old state.
2. **US3 content**: Phase 4. Still reversible in the working tree.
3. **Point of no easy return**: Phase 5 and Phase 6. Each **APPROVAL** task changes a hosted repository, a live Session, or a directory. Stop before T027 and confirm with the user that Phases 1 to 4 are good.
4. **Validation**: Phase 7, from a new Session.

## Result (2026-12-12)

- The user approved commits, the Oh My Pi push, and all cutover tasks in one message, and said to ignore `vps`. This replaces the "no commit and no push" text of T043.
- Commits: package `7b1d4f8`, Oh My Pi `692d7af183` (pushed to `Axiweave/oh-my-pi` `main`), Intake tool `3f4bb9f`, dotfiles `8c1ad91`, parent `d251095` plus a pointer bump. Only Oh My Pi is pushed.
- The gate from the new directory gives the T002 result line, and the formatter changes no file. Correction: the first old-name search (T041) did not look in the other submodules of the parent. `site-lisp/magit-lane` and `site-lisp/magit-worktrunk` still called `claude-code-ide-*` functions. Both now call the new names (commits `4d315e0` and `54361e3`, parent `eb221f0`). A search of the parent with all submodules now finds the old package name only in the six origin lines of the README. Two editor backup files with old names stay in the package directory, not tracked: `claude-code-ide-manager.el~` and `claude-code-ide-remote-worktree.el~`.
- Open: T034 (the user quits Emacs), T038, T040, T042. `vps` keeps its old Oh My Pi binary by the decision of the user.
- Fresh Emacs (after the user restarted it): `(featurep 'omp-ide)` is `t`, the saved state loads, and Intake mode answers from `~/agents/omp-ide-intake`. A Session started in `/tmp/oi-check` got the name `oi-omp-oi-check-y9V8Gy`. `(apropos-internal "claude-code-ide")` was not `nil`: it gave 8 names with no function and no value. This fails the T038 check, so T038 is open.
- The rules script and the `/tmp` backups of T034 are already deleted, before T040 was complete. T042 said to delete them after T040.
- Not exercised live in T040: attach after disconnect, spawn, fork, `M-x omp-ide-master`, a remote host, the external editor handoff, and the `oi-state` label of a working Session.
- Left: the Session buffer name still starts with `*claude-code[`. The saved layouts lost the buffers of the old package directory, because the old Emacs wrote the layout file again when it stopped.
- T042 is for the user: end the work Session, then remove the two links under `~/.omp/agent/` that T034 names.

## Phase 8: Convergence

- [X] T044 Complete the second name pass in the package, which is half applied and not committed (10 files): Session buffers are `*omp[…]*`, manager buffers are `*omp-manager…*`, and each message, prompt, menu title, docstring, and test that means a Session of any Agent says "Session" or "OMP IDE" in place of "Claude Code" (69 source lines and 28 test lines still say "Claude Code"). Keep text that means the Claude Code Agent itself. Then run the gate and get the T002 result line per FR-002, FR-004, FR-005 (partial)
- [X] T045 Change the 6 lines in 3 files of the parent configuration that match the old Session buffer name `*claude-code`, and check the other parent files that say "Claude Code" (13 files), so that the configuration agrees with T044 per FR-011 (contradicts)
- [X] T046 Do the live checks that T040 did not do, in the fresh Emacs: attach after a disconnect, spawn, fork, `M-x omp-ide-master`, one remote host, the external editor handoff, and the `oi-state` label of a working Session per SC-005, US3 (missing)
- [X] T047 Revise `README.org` so that Oh My Pi is the main Agent in the title, the introduction, and the examples, and Claude Code is one supported Agent (41 lines still say "Claude Code"). Keep the origin citation and its links. Revise the header line and the commentary of `omp-ide.el` the same way per FR-006, FR-015, FR-017, user direction of 2026-12-12 (partial)
- [X] T048 Set the GitHub description of `Axiweave/omp-ide.el`, which still says "Feature-rich Claude Code IDE integration for Emacs with multi-session management", and add the topics `omp` and `oh-my-pi` per FR-008, user direction of 2026-12-12 (partial)
- [X] T049 Find the source of the 8 unbound `claude-code-ide` symbols that a fresh Emacs interns (for example `claude-code-ide-master`, `claude-code-ide-cli-path`), and remove it if it is saved state or configuration per SC-002, FR-012 (partial)
- [X] T050 Commit T044, T045, and T047 (package first, then the parent with a pointer bump), then start Emacs again and check that the manager and each personal command find Sessions by the new buffer names per FR-005, SC-005 (missing)
  - The commits are done (package `a1bd287`, parent `c360b4b`, `96b48c7`). The running Emacs loaded the changed files, and a new Session got the buffer `*omp[.spacemacs.d-30]*` and the manager buffer is `*omp-manager*`. The check in a restarted Emacs is not done.
- [X] T051 Complete T042: after T046, the user ends the Session `cci-omp-claude-code-ide-el-BA0Gn3`, then the two links under `~/.omp/agent/` go, and `/tmp/omp-names.pl` goes per FR-019 (partial)
- Second fresh Emacs (2026-12-12): `(apropos-internal "claude-code-ide")` is `nil`, `(featurep 'omp-ide)` is `t`, the saved state loads, and no message names the package. This closes T038 and T050. A Session started in `/tmp/oi-check` got the name `oi-omp-oi-check-DDh1d5` and the buffer `*omp[oi-check]*`. After its buffer was killed, the zmx session stayed, the attach list showed it, and the attach made the buffer again.
- T046 stays open for: spawn, fork, `M-x omp-ide-master`, one remote host, the external editor handoff, and the `oi-state` label.
- The attach list also shows the work Session under its old `cci-` name, so `M-x omp-ide-attach` reaches it.
- Live checks of T046 (2026-12-12, Session `oi-omp-oi-check-yLHfOm` in `/tmp/oi-check`), all through `emacsclient`:
  - Fork: the `pi:action;fork-spawn` packet made `oi-omp-oi-check-7x9t4m` with the labels `oi-parent`, `oi-state=idle`, and `oi-turn=0`. Emacs attached it as `*omp[oi-check]*<2>`.
  - Spawn: `/spawn <request>` made `oi-omp-oi-check-dd2lp7`. Its labels were `oi-state=working` with `oi-work`, then `oi-state=idle` with `oi-turn=1`. Emacs attached it as `*omp[oi-check]*<3>`.
  - `oi-state`: only a spawned or launched Session publishes it. A Session that the user starts has only the `title` label, which is the design and not a fault.
  - Master: `(omp-ide-master)` made `oi-omp-dispatch-j5fu29` with `oi-role=master`, and the manager showed it under the `Master` heading.
  - Remote host `ramhorn`: `omp launch-session` made `oi-omp-oi-check-8j90ai`, and `(omp-ide-attach-all "ramhorn")` attached it as `*omp[oi-check@ramhorn]*`.
  - External editor handoff: `omp-ide-session-send-control-g` opened an `omp-editor-*.omp.md` draft in Emacs, for the local Session and for the `ramhorn` Session.
  - All test Sessions and the test Master are stopped, and `/tmp/oi-check` is gone on both hosts.
- T051: the Session `cci-omp-claude-code-ide-el-BA0Gn3` no longer exists. The two links under `~/.omp/agent/` are removed, and their targets stay. `/tmp/omp-names.pl` did not exist.
- Found in the live checks: a generated Session ID started with `claude-` (`omp-ide.el`, two `format` calls), and the manager showed it when two Sessions shared a directory. The prefix is now `session-` (`session-remote-HOST-` for a remote Session). A new Session got the ID `session-oi-check-20261212-005013-9L3WJ6`.

## Phase 9: Convergence

- [x] T052 Change the three texts that still call a Session of any Agent a "Claude session": the docstring of `omp-ide--get-session-buffer` in `omp-ide.el`, and the two `README.org` lines about the focus fallback and the live Session registry. Keep the Claude-specific MCP texts per FR-002, FR-004 (partial)

## Phase 10: Convergence

- [X] T053 In a fresh Emacs after the omp-ade cutover, run `/spawn <request>` in a local Session, `M-x omp-ade-master`, and one `oa launch omp-ade.el` from the Intake tool. Check that `zmx list` shows `oa-` names and `oa-state`, `oa-parent`, and `oa-role=master` labels, and that the manager attaches each one. Then stop each test Session per SC-005, US1/AC4, FR-018 (partial)
  - Spawn: `/spawn` in `oa-omp-oa-t053-MBX5wB` made `oa-omp-oa-t053-zr4nq0` with `oa-parent`, `oa-state=idle`, and `oa-turn=1`. Emacs attached it as `*omp[oa-t053]*<2>`.
  - Master: `(omp-ade-master)` made `oa-omp-dispatch-yb29cf` with `oa-role=master`, `oa-launch`, and `oa-state`. The manager showed it under the `Master` heading.
  - Intake: `oa launch omp-ade.el --main` made `oa-omp-omp-ade-el-7lsor3` with `oa-launch`, `oa-origin`, and `oa-state`. Emacs attached it.
  - The test Sessions and Launches are stopped, and `/tmp/oa-t053` is gone.
