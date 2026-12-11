# Contract: Names Shared Across Programs

After the cutover, each writer and each reader uses only the new name. No program accepts an old name.

## zmx session name

| Old | New | Writers | Readers |
|---|---|---|---|
| `cci-<agent>-<project>-<id>` | `oi-<agent>-<project>-<id>` | package (`omp-ide-zmx-session-prefix`, default `"oi-"`), Oh My Pi (`sibling-spawn.ts`, `launch-session.ts`) | package (manager discovery), Intake tool |

The rest of the name format does not change.

The writer and reader columns below come from a search of the sources, not from a full trace. The implementation confirms each row with the search in the Check section.

## zmx label keys

| Old | New | Writers | Readers |
|---|---|---|---|
| `cci-role` | `oi-role` | Intake tool (`src/launches.ts`) | package, Intake tool |
| `cci-state`, `cci-turn`, `cci-work` | `oi-state`, `oi-turn`, `oi-work` | Oh My Pi | package, Intake tool |
| `cci-parent`, `cci-origin` | `oi-parent`, `oi-origin` | Oh My Pi | package, Intake tool |
| `cci-launch` | `oi-launch` | Oh My Pi, Intake tool | package |
| `cci-wt-path`, `cci-wt-branch`, `cci-wt-base`, `cci-wt-source` | `oi-wt-path`, `oi-wt-branch`, `oi-wt-base`, `oi-wt-source` | Oh My Pi | package, Intake tool |
| each other `cci-<key>` in the package (`cci-topic`, `cci-operation`, `cci-request`, and the rest) | `oi-<key>` | package | package |

Label values do not change (for example `oi-role=master`, `oi-origin=master`).

## Environment

| Old | New | Writer | Reader |
|---|---|---|---|
| `CLAUDE_CODE_IDE_CLIENT` | `OMP_IDE_CLIENT` | package (remote attach) | package (`zmx print-env`) |
| `CCI_PRIVATE_DIR`, `CCI_ATTEMPT`, `CCI_STEPS`, and each other `CCI_*` of the worktree runner | `OI_*` | package | `scripts/remote-worktree-runner.sh` |
| `CCI_INTAKE_CONFIG`, `CCI_LINEAR_URL` | `OI_INTAKE_CONFIG`, `OI_LINEAR_URL` | user environment | Intake tool |

## Intake tool

| Old | New |
|---|---|
| Repository `Axiweave/cci-intake` | `Axiweave/omp-ide-intake` (full name, only here and in the checkout path) |
| Checkout `~/agents/cci-intake` | `~/agents/omp-ide-intake` |
| Product and `package.json` name `cci-intake` | `oi-intake` |
| Command `cci` | `oi` |
| `~/.config/cci-intake/` (token read by the package) | `~/.config/oi-intake/` |

## Emacs buffer names that the configuration matches

| Old | New |
|---|---|
| `*cc-shell:<owner>*` | `*oi-shell:<owner>*` |
| `cc-manager` in prose and test buffer names | `oi-manager` |

## Worktree runner protocol

| Old | New |
|---|---|
| `protocol=cci-worktree-1` | `protocol=oi-worktree-1` |
| `/tmp/cci-worktree.XXXXXXXXXX` | `/tmp/oi-worktree.XXXXXXXXXX` |
| process names `cci-worktree-*` | `oi-worktree-*` |

The package stages the runner for each operation, so both sides always have the same version.

## Package functions that outside programs call by name

| Old | New | Caller |
|---|---|---|
| `claude-code-ide-session-editor-request` | `omp-ide-session-editor-request` | Oh My Pi (`src/utils/external-editor.ts`) |
| `claude-code-ide-adopt-session` | `omp-ide-adopt-session` | Intake tool |
| `claude-code-ide-master` | `omp-ide-master` | Intake tool, user |
| `claude-code-ide-intake-confirm`, `claude-code-ide-intake-mode` | `omp-ide-intake-confirm`, `omp-ide-intake-mode` | Intake tool |

## Check

One search over the repositories (package outside `specs/001` to `specs/028`, parent configuration, `oh-my-pi/packages/coding-agent/src` and `test`, the Intake tool, the `ea` script) for `claude-code-ide`, `CLAUDE_CODE_IDE`, `cc-manager`, `cc-shell`, and identifiers that start with `cci-`, `cci_`, or `CCI_`. The only permitted match is the origin citation.
