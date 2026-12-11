# Data Model: Name Mapping

This feature has no new data. Its model is the mapping from old names to new names.

## Replacement rules (apply in this order)

| # | Old | New | Scope |
|---|---|---|---|
| 0 | `manzaltu/claude-code-ide.el` | unchanged (protect, then restore) | all repositories |
| 1 | `claude-code-ide` | `omp-ide` | symbols, features, file names, groups, repository URLs, `pkg-claude-code-ide` |
| 2 | `Claude Code IDE` | `OMP IDE` | prose about this package only (check each of the 48 by hand) |
| 3 | `CLAUDE_CODE_IDE` | `OMP_IDE` | environment marker |
| 4 | `cci` as a whole short form: no letter or digit after it, and before it no letter or digit except the `n` or `t` of a `\n` or `\t` escape. This covers `cci-`, `cci_`, `cci.enabled`, the command `cci`, and `"\ncci_plan"`. | `oi` | zmx session names, label keys, process names, protocol string, temporary directory, shell functions, Intake command and tool name |
| 5 | `CCI` with the same boundaries (`CCI_`) | `OI` | shell and environment variables |
| 6 | `ccide-` | `oi-` | temporary file prefixes in tests |
| 7 | `cc-manager`, `cc-shell` | `oi-manager`, `oi-shell` | doc strings, README, buffer names, parent configuration |

## Entities

### Package name

| | Old | New |
|---|---|---|
| Feature and main file | `claude-code-ide` / `claude-code-ide.el` | `omp-ide` / `omp-ide.el` |
| Public prefix | `claude-code-ide-` | `omp-ide-` |
| Internal prefix | `claude-code-ide--` | `omp-ide--` |
| Library files (19 plus tests) | `claude-code-ide-<part>.el` | `omp-ide-<part>.el` |
| Header `URL:` | `https://github.com/axiweave/claude-code-ide.el` | `https://github.com/axiweave/omp-ide.el` |

Validation: after load in a fresh Emacs, `(apropos-internal "claude-code-ide")` returns nil.

### Repository name

| | Old | New |
|---|---|---|
| GitHub | `Axiweave/claude-code-ide.el` | `Axiweave/omp-ide.el` |
| Gitea | `yufu/claude-code-ide.el` | `yufu/omp-ide.el` |
| Origin (cited, not changed) | `manzaltu/claude-code-ide.el` | `manzaltu/claude-code-ide.el` |

### Submodule

| | Old | New |
|---|---|---|
| Path and name | `site-lisp/claude-code-ide.el` | `site-lisp/omp-ide.el` |
| Git directory | `.git/modules/site-lisp/claude-code-ide.el` | `.git/modules/site-lisp/omp-ide.el` |
| Configuration file | `lisp/pkgs/pkg-claude-code-ide.el` | `lisp/pkgs/pkg-omp-ide.el` |
| Configuration test | `tests/pkg-claude-code-ide-test.el` | `tests/pkg-omp-ide-test.el` |

### Shared runtime identifier

The full list with writers and readers is in [contracts/shared-names.md](contracts/shared-names.md).

### Saved state

| | Old | New |
|---|---|---|
| `persist` file | `~/.emacs.d.spacemacs-32/persist/claude-code-ide-manager--persisted-state` | `.../persist/omp-ide-manager--persisted-state` |
| Symbol | `claude-code-ide-manager--persisted-state` | `omp-ide-manager--persisted-state` |

The shape of the saved value does not change. Only names inside it change.

## State transition: a zmx Session at cutover

```mermaid
stateDiagram-v2
    [*] --> AliveOldName: started before the rename
    AliveOldName --> Ended: user approves, Session ends
    AliveOldName --> Hidden: the Session that does the work stays alive
    Hidden --> Ended: work complete
    Ended --> [*]
    [*] --> AliveNewName: started after the rename (oi- name and keys)
```

No transition goes from `AliveOldName` to `AliveNewName`. zmx cannot rename a Session.
