# Quickstart: Validate the Rename

Run these checks after the cutover. Use a new terminal and a restarted Emacs. Paths are from the parent repository `~/.spacemacs.d-30`.

## 1. Baseline (before the first edit)

1. In the package directory, run `./scripts/compile-and-test.sh`.
2. Record the result line (tests run, passed, skipped).

## 2. Quality gate

1. `cd site-lisp/omp-ide.el`
2. Run `./scripts/compile-and-test.sh`.
3. Expected: no byte-compile warning, and the result line is equal to the baseline.
4. Run `./scripts/format-and-clean.sh *.el`, then `git status --short`.
5. Expected: the formatter changes no file.

## 3. No old name

1. In the package: `git grep -nIE '[Cc]laude[-_ ][Cc]ode[-_ ](IDE|ide)|CLAUDE_CODE_IDE|cci|CCI|cc-(manager|shell)' -- ':!specs/0[012]*'`. The pattern has no boundary before `cci`, so it also finds `"\ncci_plan"` and `ccide-`.
2. Expected: only `manzaltu/claude-code-ide.el` lines, and words that contain `cci` by chance (read each hit).
3. In the parent: the same pattern with `-- ':!site-lisp'`.
4. Expected: only historical records.
5. Run the same search in `~/agents/oh-my-pi/packages/coding-agent/{src,test}`, `~/agents/omp-ide-intake`, `~/bin/ea`, `~/.config/oi-intake/config.toml`, and the live guidance of the two agent memory folders (`MEMORY.md`, `memory_summary.md`, `skills/`).
6. Expected: no match.
7. Run `oi --help`. Expected: the Intake tool answers. Run `cci --help`. Expected: command not found.
8. `ls ~/.config/oi-intake`. Expected: `config.toml`, `linear-key`, `master-token`, `token`. `~/.config/cci-intake` does not exist.

## 4. Origin citation

1. Open `README.org`.
2. Expected: the introduction says that `omp-ide.el` is a fork of `manzaltu/claude-code-ide.el`, with the link.
3. Expected: the five screenshot links point to `github.com/manzaltu/claude-code-ide.el/...`.
4. `git grep -n 'Yoav Orot' -- '*.el' | wc -l` gives the same count as before the rename.

## 5. Fresh Emacs

1. Restart Emacs.
2. Expected: no error and no warning about the package in `*Messages*` and `*Warnings*`.
3. Evaluate `(apropos-internal "claude-code-ide")`. Expected: `nil`.
4. Evaluate `(featurep 'omp-ide)`. Expected: `t`.
5. Open the Session manager. Expected: the saved rows and layouts from before the rename are there.

## 6. Sessions

1. Start an Oh My Pi Session in a local project.
2. `zmx list`. Expected: the name starts with `oi-omp-`, and the labels use `oi-` keys.
3. In the manager: disconnect, attach again, spawn, and fork. Expected: each works, and the state color changes with the Session state.
4. Run `M-x omp-ide-master`. Expected: the Master Session shows under the `Master` heading.
5. Attach or start a Session on one remote host. Expected: the same results as local.
6. In an attached Oh My Pi Session, open the draft in the external editor. Expected: Emacs opens the draft, which proves that Oh My Pi calls `omp-ide-session-editor-request`.

## 7. Repositories

1. `git remote -v` in the package. Expected: both addresses end in `omp-ide.el`.
2. `git fetch origin && git fetch gitea`. Expected: both succeed.
3. In the parent: `git submodule status`. Expected: a line for `site-lisp/omp-ide.el`, and none for the old path.
4. Open `https://github.com/Axiweave/omp-ide.el`. Expected: the repository with its full history.
