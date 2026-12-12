# Contributing

Each change goes through the [spec-kit](https://github.com/github/spec-kit) workflow. The specs, the templates, and the constitution are in this repository under `specs/` and `.specify/`.

## Setup

1. Install the `specify` CLI: `uv tool install specify-cli --from git+https://github.com/github/spec-kit.git`.
2. In the repository root, install the spec-kit commands for your agent: `specify init --here --integration <agent>` (for example `omp`).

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
