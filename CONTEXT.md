# Context

Glossary for omp-ade.el. One term, one meaning.

## Terms

### Session
The Emacs-side object: keyed by session-id, holds the terminal buffer,
window state, and idle tracking. Without zmx, it owns the agent process
and dies with Emacs.

### Session directory
The directory a Session's Agent runs in, as a path on that Session's host.
It is plain metadata text, never a TRAMP file name, and never given to a
local file predicate.

### Worktree
A working directory of a Git repository, including its main working directory
and linked worktrees. Multiple Sessions can use the same Worktree.

### Worktree operation
A user-requested action with a captured host, targets, intended effects, and reported steps.
Its result can remain unknown after observation ends.

### Outcome check
An explicit read-only examination of a Worktree operation's remote state.
It can establish safe remaining work or leave retry unavailable.

### Worktree backend
The tool that creates a new Worktree for the manager: `lane` or `wt`.
Resolved per repository in this order: a `.lane/` store, a directory-local
`omp-ade-worktree-backend`, the git config key
`omp-ade.worktree-backend`, the global default. The new-worktree
command (`w`) is the only manager command that writes repository state.

### Project group
Sessions that belong to one Git repository and its Worktrees on one host.
Independent clones and different hosts form separate groups.
For non-Git Sessions, the project directory identifies the group.

### Unresolved group
Remote Sessions whose repository identity is unknown and whose exact host
and Session directory match. A Session without a directory forms its own group.

### Host section
The Project groups and Unresolved groups for one Configured host in Grouped view.

### Grouped view
A global manager view that places Session rows under Project group headings.
Each numbered row represents one Session, not one Worktree.
Only Worktrees with manager Sessions appear.

### Flat view
A global manager view that lists Session rows without Project group headings.

### Compact view
A manager sidebar layout with one line per Session. This is the default.

### Detail view
A manager sidebar layout that adds one dim line under each Session row
holding that Session's terminal title. A Session whose terminal reports no
title keeps a single line. `V` in the sidebar switches the running Emacs
between the two, and `omp-ade-manager-show-session-titles` decides
which one a fresh Emacs starts with.

### Focused view
A manager sidebar view that shows only Sessions that need the user: working,
waiting for input, failed, done, or idle with unseen output. The active Session
stays while it is active when it needed the user during this visit. Rows are
numbered from 1. `f` in the sidebar switches the running Emacs between the
focused view and the full list, and `omp-ade-manager-focused-view`
decides which one a fresh Emacs starts with.

### Layout preset
A named definition of the content and window arrangement for a managed Session.
It is distinct from a Saved layout.

### Saved layout
A Session's retained window arrangement and selected window, which take precedence over its default Layout preset.
An explicit reset or restoration failure can replace it, but an exited or missing companion alone cannot.

### Custom layout
A user-defined Layout preset that specifies the whole arrangement, not only the non-Agent window's content.

### Companion shell
An ordinary interactive shell that accompanies exactly one Session, never a shared directory or Worktree.
Within a running Emacs instance, the shell remains an ordinary terminal after its Session ends or is removed.

### Zmx session
A backend-owned persistent PTY managed by the external `zmx` program.
It survives Emacs restarts and buffer kills. Emacs is one attach client
among several; a plain terminal is another.

### Attach
Opening a terminal buffer (or terminal window) as a client of an
existing zmx session. The agent process does not restart.

### Detach
Closing an attach client while the zmx session and its agent process
keep running.

### Disconnect
An explicit Detach that keeps the row as a Disconnected session, exactly
like a terminal buffer kill. It refuses a Session without a zmx session,
because closing that client ends the Agent. Unlike Detach from the
manager (`D`/`X`), it neither removes the row nor cleans Project views.

### Disconnected session
A Session whose connection to its zmx session has ended.
This does not establish whether the Agent has stopped or still runs.
The manager keeps its row, local or remote, until its zmx session is
confirmed gone, a Stop succeeds, or the user detaches it.

### Adoption
Creating a Session for a zmx session that was launched outside Emacs,
so it gains a buffer, idle tracking, and manager visibility.

### Sibling Session
A new top-level Oh My Pi Session that another Session, its parent,
started with `/spawn`. It runs in its own zmx session on the parent's
host. Emacs adopts it when the parent announces its name. The parent
can end it with `/despawn`.

### Intake
The one long-running service, outside Emacs, that receives Triggers and
Launch requests, applies the gate, and starts Launches as Oh My Pi
Sessions in zmx. Emacs adopts each running Launch through
`omp-ade-adopt-session`, by push or by pull.

### Launch
One request to start a Session, and its result. It has an origin
Trigger, a project, a host, a prompt, a zmx session name, and a state:
held, queued, starting, running, ended, failed, or refused. A Launch is
held only when the user must confirm it first.

### Master Session
The one Oh My Pi Session that the user chats with to dispatch work. It
is an Intake Launch of the master kind, belongs to no project, and runs
in its own zmx session. Only its zmx label `oa-role=master` marks it in
Emacs, never its name or directory. The manager shows it under its own
`Master` heading, apart from all Project groups.

### Worker Session
A Session that the Intake started from a Master Session request. It is
an ordinary Launch in one project. Its zmx label `oa-origin=master`
tells Emacs never to move the focus when it attaches it.

### Notice
One short message from the Intake to the Master Session about a change
of a Worker Session: a finished turn, an end, a failure, or a refusal.
It holds only Intake facts and no Worker Session text.

### Trigger
One event from a source, with a stable identity, an actor, a source
link, and the gate result.

### Agent
One of the supported CLIs: Claude Code, Codex, OpenCode, Pi, Oh My Pi.

### Remote agent
An Agent that runs inside a zmx session on another machine owned by the user.
The user accesses it through an attached terminal in local Emacs.

### Agent bootstrap
The remote launch step starts an Agent inside an owned zmx wrapper.
The wrapper records ownership in the private operation resource.
Emacs requires that receipt and fresh zmx identity before it verifies launch.
A name collision never authorizes replacement.
Missing proof leaves launch unverified, not safe to repeat.

### Configured host
A user-approved SSH destination for remote Agent access.
Its name identifies the host in the manager.

### RPC file name
A local file name of the form `/rpc:host:/path` that routes an ordinary
Emacs file or process call to one Configured host. It is built only where a
real remote filesystem or process call happens.

### Agent state
The lifecycle of a turn as the Agent itself reports it: idle, working,
needs input, done, or failed. Absent when the Agent does not report.

### Output idle
A Session whose terminal has produced no output for a while. Inferred
by Emacs, independent of Agent state.

## Known limitation
Environment variables (for example MCP/SSE ports) are fixed when the
zmx session is created. Attaching from a different Emacs instance, or
moving between Emacs and a terminal, keeps the original environment, so
port-based integrations break after such a switch. Accepted; not worked
around.
