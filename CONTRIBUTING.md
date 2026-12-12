# Contributing

Each change goes through the [spec-kit](https://github.com/github/spec-kit) workflow. The specs, the templates, and the constitution are in this repository under `specs/` and `.specify/`.

## Setup

This repository uses spec-kit v0.16.5 (`speckit_version` in `.specify/init-options.json`). Other versions write different commands.

1. Install the `specify` CLI at that version: `uv tool install specify-cli --from git+https://github.com/github/spec-kit.git@v0.16.5`.
2. Do not run `specify init` here. It can overwrite the customized constitution and templates under `.specify/`.
3. For Oh My Pi, run `specify integration upgrade omp`. It writes the ignored `.omp/commands/`. It also changes only the `installed_at` time in `.specify/integrations/omp.manifest.json`. Discard that change with `git checkout .specify/integrations/omp.manifest.json`.
4. For another agent, run `specify integration install <agent>` (for example `claude`). Do not commit the files it adds or changes.

## Workflow

1. Run `/speckit.specify` with a description of the change. It makes a numbered feature directory under `specs/` on the current branch.
2. Run `/speckit.clarify` when the spec has open questions.
3. Run `/speckit.plan`, then `/speckit.tasks`.
4. Run `/speckit.analyze` to check that the spec, the plan, and the tasks agree.
5. Run `/speckit.implement`.
6. Run `/speckit.converge`. If it adds tasks, run `/speckit.implement` again until it reports no gap.

## Rules

- Each change follows `.specify/memory/constitution.md`.
- Before a commit, `./scripts/compile-and-test.sh` must pass.
- A bug fix comes with a regression test.
- A change that makes `AGENTS.md` wrong updates it in the same commit.
