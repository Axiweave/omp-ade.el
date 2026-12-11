;;; omp-ide-manager.el --- Session manager for OMP IDE  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, sessions, tools

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Session manager primitives for OMP IDE.

;;; Code:

(require 'cl-lib)
(require 'avy)
(require 'project)
(require 'subr-x)
(require 'persist)
(require 'vc-git)
(require 'omp-ide-zmx)

(declare-function omp-ide--get-session-buffer "omp-ide" (&optional directory))
(declare-function omp-ide--get-session "omp-ide" (session-id))
(declare-function omp-ide-disconnect "omp-ide" (&optional session-id))
(declare-function omp-ide--start-session "omp-ide" (&optional continue resume directory force-new))
(declare-function omp-ide--start-remote-sibling-session
                  "omp-ide" (host directory))
(declare-function omp-ide--set-session-custom-name "omp-ide" (session name))
(declare-function omp-ide--set-session-group-metadata "omp-ide" (session metadata))
(declare-function omp-ide--preferred-session "omp-ide" (directory &optional host))
(declare-function omp-ide--touch-session "omp-ide" (session-id))
(declare-function omp-ide-session-buffer "omp-ide" (session))
(declare-function omp-ide-session-created-at "omp-ide" (session))
(declare-function omp-ide-session-custom-name "omp-ide" (session))
(declare-function omp-ide-session-directory "omp-ide" (session))
(declare-function omp-ide-session-id "omp-ide" (session))
(declare-function omp-ide-session-order "omp-ide" (session))
(declare-function omp-ide-session-process "omp-ide" (session))
(declare-function omp-ide-session-title "omp-ide" (session))
(declare-function omp-ide-session-zmx-name "omp-ide" (session))
(declare-function omp-ide-session-host "omp-ide" (session))
(declare-function omp-ide-session-group-metadata "omp-ide" (session))
(declare-function omp-ide-session-cli-type "omp-ide" (session))
(declare-function omp-ide-session-master "omp-ide" (session))
(declare-function omp-ide-session-master-mode "omp-ide" (session))
(declare-function omp-ide-session--companion-shell-live-p
                  "omp-ide-session" (buffer))
(declare-function omp-ide-session--create-companion-shell
                  "omp-ide-session" (directory name))
(declare-function omp-ide--show-session-buffer "omp-ide" (buffer))
(declare-function omp-ide-attach "omp-ide" (&optional host))
(declare-function omp-ide-attach-select "omp-ide" (&optional host))
(declare-function omp-ide-stop "omp-ide" (&optional session-id))
(declare-function omp-ide--reattach-session "omp-ide" (session-id))
(declare-function omp-ide--reattach-target "omp-ide" (session-id))
(declare-function omp-ide--project-key "omp-ide" (directory &optional host))
(declare-function omp-ide-session-idle-clear-state "omp-ide-session-idle" (&optional acknowledged))
(declare-function omp-ide-session-idle-disable "omp-ide-session-idle" ())
(declare-function omp-ide-session-idle-reset-timer "omp-ide-session-idle" ())
(declare-function omp-ide-manager-open-menu "omp-ide-transient" ())
(declare-function omp-ide--transient-cli-path "omp-ide-transient" (arg))
(declare-function omp-ide--transient-launch-flags "omp-ide-transient" (&optional bypass))
(declare-function omp-ide-manager-sort-menu "omp-ide-transient" ())
(declare-function omp-ide-manager-dispatch "omp-ide-transient" ())
(declare-function omp-ide-manager-copy-menu "omp-ide-transient" ())
(declare-function omp-ide-log "omp-ide" (format-string &rest args))
(declare-function omp-ide--remote-target-pending-reason "omp-ide" (session-id))
(declare-function omp-ide--read-remote-host "omp-ide" ())
(declare-function omp-ide-remote-project-prepare
                  "omp-ide-remote-project"
                  (session-id host attachment frame reason layout-request))
(declare-function omp-ide-remote-project-resume-layout-request
                  "omp-ide-remote-project"
                  (session-id attachment frame preset))
(declare-function omp-ide-remote-project-rpc-directory
                  "omp-ide-remote-project" (host directory))
(declare-function omp-ide-remote-project-record-display
                  "omp-ide-remote-project"
                  (session-id attachment view-buffer))
(declare-function omp-ide-remote-project-surviving-view
                  "omp-ide-remote-project"
                  (session-id attachment))
(declare-function omp-ide-remote-project-display-allowed-p
                  "omp-ide-remote-project"
                  (session-id attachment))
(declare-function omp-ide-remote-project-suppress
                  "omp-ide-remote-project"
                  (session-id attachment))
(declare-function omp-ide-remote-project-needs-replacement-p
                  "omp-ide-remote-project"
                  (session-id attachment))
(declare-function omp-ide-remote-project-cancel
                  "omp-ide-remote-project"
                  (session-id attachment))
(declare-function omp-ide-remote-project-invalidate
                  "omp-ide-remote-project"
                  (session-id &optional attachment reason))
(declare-function omp-ide-remote-project-cleanup-snapshot
                  "omp-ide-remote-project"
                  (session-id attachment host siblings))
(declare-function omp-ide-remote-project-cleanup
                  "omp-ide-remote-project"
                  (snapshot))
(declare-function omp-ide-remote-worktree-request
                  "omp-ide-remote-worktree"
                  (action host directory &optional options))
(declare-function omp-ide-remote-worktree-show
                  "omp-ide-remote-worktree" (&optional operation-id))
(declare-function omp-ide-remote-worktree-target-for-file
                  "omp-ide-remote-worktree" (filename))
(declare-function omp-ide-manager-remote-worktree-menu
                  "omp-ide-transient" ())

(defvar omp-ide--session-cli-type)
(defvar omp-ide-cli-path)
(defvar omp-ide-remote-hosts)

(defvar omp-ide-session-idle-hook nil)
(defvar omp-ide-session-working-hook nil)
(defvar omp-ide--suppress-initial-display nil)
(defvar omp-ide-cli-extra-flags "")

(defgroup omp-ide-manager nil
  "Session manager for OMP IDE."
  :group 'tools
  :prefix "omp-ide-manager-")

(defconst omp-ide-manager--state-version 4
  "Persisted oi-manager state schema version.")

(defconst omp-ide-manager--remote-repository-limit 20
  "Maximum remembered remote repositories per host.")

(defconst omp-ide-manager--layout-limit 20
  "Maximum persisted session layouts, most recently used first.")

(defconst omp-ide-manager--empty-persisted-state
  `(:version ,omp-ide-manager--state-version
             :scopes nil :layouts nil :remote-repositories nil)
  "Persisted-state value that means \"nothing remembered\".")

(defvar omp-ide-manager--persisted-state
  (copy-tree omp-ide-manager--empty-persisted-state)
  "Serialized manager state stored through `persist'.")

(defvar omp-ide-manager--remote-repositories nil
  "Remote repository paths keyed by exact host, most recent first.")

(defun omp-ide-manager--persist-register ()
  "Register the persisted state symbol with a fixed empty default.
`persist-save' deletes the file when the value equals the registered
default, so the default must stay the empty state rather than track
the last saved value."
  (persist-symbol 'omp-ide-manager--persisted-state
                  omp-ide-manager--empty-persisted-state))

(defun omp-ide-manager--set-persist-state (symbol value)
  "Custom setter for persistence option SYMBOL with VALUE."
  (set-default symbol value)
  (if value
      (omp-ide-manager--persist-register)
    (persist-unpersist 'omp-ide-manager--persisted-state)))

(defcustom omp-ide-manager-persist-state t
  "Whether oi-manager state persists across Emacs sessions."
  :type 'boolean
  :set #'omp-ide-manager--set-persist-state
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-window-width 22
  "Width of the manager side window."
  :type 'integer
  :group 'omp-ide-manager)


(defcustom omp-ide-manager-layout-preset 'magit-left
  "Preset for new manager layouts and explicit resets.
Changing this option does not change saved layouts or running shells."
  :type '(choice (const :tag "Magit left" magit-left)
                 (const :tag "Magit right" magit-right)
                 (const :tag "Shell left" shell-left)
                 (const :tag "Shell right" shell-right)
                 (const :tag "Dired left" dired-left)
                 (const :tag "Dired right" dired-right))
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-companion-min-width nil
  "Minimum Agent window width for an automatic companion split.
When the Agent window is narrower, the layout shows the Agent alone
and opens no Magit, Dired, or shell companion.  Nil always splits."
  :type '(choice (const :tag "Always split" nil) integer)
  :group 'omp-ide-manager)

(defun omp-ide-manager--companion-fits-p (window)
  "Return non-nil when WINDOW is wide enough to split for a companion."
  (or (null omp-ide-manager-companion-min-width)
      (>= (window-total-width window)
          omp-ide-manager-companion-min-width)))

(defvar-local omp-ide-manager--narrow-shell-noted nil
  "Non-nil once a narrow Agent window skipped this companion shell.
The skip names the shell once.  Later switches replay it silently.")

(defconst omp-ide-manager--layout-presets
  '((magit-left git left) (magit-right git right)
    (shell-left shell left) (shell-right shell right)
    (dired-left dired left) (dired-right dired right))
  "Fixed preset names, companion kinds, and companion sides.")

(defun omp-ide-manager--layout-preset (&optional preset)
  "Resolve PRESET or the configured preset, rejecting unknown values."
  (let ((preset (or preset omp-ide-manager-layout-preset)))
    (or (assq preset omp-ide-manager--layout-presets)
        (user-error "Unknown layout preset: %S" preset))))

(defun omp-ide-manager--make-layout-request
    (session-key &optional preset allow-create frame)
  "Capture SESSION-KEY's PRESET and ALLOW-CREATE permission for FRAME."
  (let* ((descriptor (omp-ide-manager--layout-preset preset))
         (kind (nth 1 descriptor))
         (directory (omp-ide-manager--session-directory session-key))
         (host (omp-ide-manager--session-host session-key)))
    (unless (and (stringp directory) (not (string-empty-p directory)))
      (user-error "Session %s has no directory" session-key))
    (when (and host
               (omp-ide-manager--remote-project-enabled-p session-key))
      (unless (or (fboundp 'omp-ide-remote-project-rpc-directory)
                  (require 'omp-ide-remote-project nil t))
        (user-error "Remote project support is unavailable for %s" host))
      (setq directory
            (omp-ide-remote-project-rpc-directory host directory)))
    (list :preset (car descriptor) :companion-kind kind
          :companion-side (nth 2 descriptor)
          :provider (pcase kind
                      ('git omp-ide-manager-status-buffer-function)
                      ('dired #'dired-noselect))
          :directory directory :allow-create allow-create
          :epoch (or (frame-parameter
                      (or frame (selected-frame))
                      'omp-ide-manager-remote-project-epoch)
                     0))))

(defcustom omp-ide-manager-status-buffer-function
  #'omp-ide-manager-magit-status-buffer
  "Function that returns the status buffer for the default layout.
It receives the session project DIRECTORY and returns a buffer shown
beside the session window.  When it signals an error or returns a
non-buffer, the layout falls back to a Dired buffer for DIRECTORY."
  :type '(choice (function-item omp-ide-manager-magit-status-buffer)
                 (function-item dired-noselect)
                 function)
  :group 'omp-ide-manager)

(defcustom omp-ide-remote-project-view-hosts nil
  "Exact approved hosts that may prepare remote Project views.
Each host must also occur in `omp-ide-remote-hosts'.  Setting
this option performs no remote work."
  :type '(repeat string)
  :group 'omp-ide-manager)

(defcustom omp-ide-remote-project-cleanup-hosts nil
  "Exact hosts that permit conservative owned Project-view cleanup.
This option is independent of Project-view preparation.  Setting it
performs no remote work."
  :type '(repeat string)
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-repo-include-nested nil
  "Whether repo-local managers include nested git directories."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-repo-label-strategy 'branch-or-basename
  "Visible label strategy for repo-local managers."
  :type '(choice (const :tag "Branch" branch)
                 (const :tag "Basename" basename)
                 (const :tag "Branch or basename" branch-or-basename))
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-show-session-order nil
  "Whether generated session order suffixes appear in manager rows."
  :type 'boolean
  :group 'omp-ide-manager)

(defun omp-ide-manager--set-and-refresh (symbol value)
  "Set SYMBOL to VALUE and redraw every live manager sidebar."
  (set-default symbol value)
  (omp-ide-manager--refresh-sidebar-state))

(defcustom omp-ide-manager-show-session-titles nil
  "Whether a dim session title line appears under each manager row.

This value decides the view an Emacs session starts with.  The command
`omp-ide-manager-toggle-session-titles', bound to \\`V' in the
manager sidebar, changes the view for the running Emacs only and never
writes this value, so a restart always starts from the value here."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'omp-ide-manager--set-and-refresh
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-hide-branch-prefix nil
  "Whether grouped manager rows hide a common branch name prefix.
When non-nil, a row shows the branch \"feat/login\" as \"login\".
`omp-ide-manager-hidden-branch-prefixes' lists the prefixes."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'omp-ide-manager--set-and-refresh
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-hidden-branch-prefixes
  '("feat/" "feature/" "fix/" "bugfix/" "hotfix/" "chore/" "refactor/"
    "docs/" "test/" "perf/" "build/" "ci/" "style/" "release/")
  "Prefixes that `omp-ide-manager-hide-branch-prefix' hides.
The first matching prefix wins."
  :type '(repeat string)
  :initialize #'custom-initialize-default
  :set #'omp-ide-manager--set-and-refresh
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-focused-view nil
  "Whether the manager sidebar shows only Sessions that need the user.

The focused view lists Sessions that are working, waiting for input,
failed, done, or idle with unseen output, numbered from 1.  The active
Session stays while it is active when it needed the user during this
visit.  This value decides the view an Emacs session starts with.  The
command `omp-ide-manager-toggle-focused-view', bound to \\`f' in
the manager sidebar, changes the view for the running Emacs only and
never writes this value.  The manager state file never stores it."
  :type 'boolean
  :initialize #'custom-initialize-default
  :set #'omp-ide-manager--set-and-refresh
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-pin-order-show-titles t
  "Whether the pin-order editor appends session titles to ambiguous rows.

A row keeps its plain manager label when that label is unique among the
rows of the same editor."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-sort-by 'name
  "Sort manager sessions by this fallback key."
  :type '(choice (const :tag "Name" name)
                 (const :tag "Creation time" created-at))
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-sort-reverse nil
  "Whether to reverse sorting after pin and manual-order precedence."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-master-first t
  "Whether marked Sessions come first in their Project group.
A marked Session shows the master mark; see
`omp-ide-manager--item-marked-p'.  In the grouped view this
rule comes before pins and manual order.  A sidebar move and a
pin-order editor move keep each row on its side of the marked rows,
and the editor refuses to apply an edited order that breaks the rule."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-auto-reattach t
  "Whether selecting a disconnected Session reattaches it.
This covers local and remote zmx-backed rows.  A remote reattach first
asks the host for the zmx session, so an unreachable host blocks the
selection up to the thirty-second control deadline
\(\\[keyboard-quit] cancels).  A row without a remembered Agent type
prompts for one.  When nil, selection reports the disconnected target
and \\`c' reattaches it explicitly."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-default-target 'global
  "Default target for generic manager commands."
  :type '(choice (const :tag "Global" global)
                 (const :tag "Repo-local when in git" repo-local-when-in-git)
                 (const :tag "Repo-local with global fallback" repo-local-always-fallback-global))
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-global-project-source 'auto
  "Project source used by global manager open.

When set to `auto', prefer Projectile when it is available and fall
back to `project.el' otherwise."
  :type '(choice (const :tag "Auto" auto)
                 (const :tag "Projectile" projectile)
                 (const :tag "project.el" project-el)
                 (const :tag "Merged" merged))
  :group 'omp-ide-manager)

(defcustom omp-ide-worktree-backend 'lane
  "Tool that creates a new worktree for `omp-ide-manager-new-worktree'.

`lane' creates a copy-on-write tree under `.lane/trees/' through
`magit-lane'.  `wt' creates a tree where Worktrunk's own path template
says, through `magit-worktrunk'.  A repository that already has a
`.lane/' store always uses `lane'.  Otherwise a directory-local value
of this variable wins, then the git config key
`omp-ide.worktree-backend', then this default."
  :type '(choice (const :tag "Lane (copy-on-write)" lane)
                 (const :tag "Worktrunk (wt)" wt))
  :safe (lambda (value) (memq value '(lane wt)))
  :group 'omp-ide-manager)

(defcustom omp-ide-lane-init-protocol nil
  "Whether a lane store is created with `lane init'.

Nil, the default, creates the bare `.lane/' directory with no question
and no AGENTS.md write.  Non-nil asks once per repository, then runs
`lane init', which writes lane's agent protocol block into AGENTS.md.

Every lane command works on a bare store: new, enter, merge, push,
prune, rm, and even note and why.  What the protocol adds is the
AGENTS.md text that tells agents to read and record lane memory, so
with the default the memory system stays unused unless the user runs
`lane init' by hand."
  :type 'boolean
  :group 'omp-ide-manager)

(defcustom omp-ide-manager-treemacs-split-policy 'half
  "How to split the sidebar when collocating oi-manager with Treemacs."
  :type '(choice (const :tag "Half" half)
                 (const :tag "Adaptive" adaptive))
  :group 'omp-ide-manager)

(defface omp-ide-manager-current-session-face
  '((t :inherit highlight :foreground "white" :weight bold :extend t))
  "Face used to highlight the active session in the manager sidebar."
  :group 'omp-ide-manager)

(defface omp-ide-manager-current-marker-face
  '((t :foreground "#8fcf72" :weight bold))
  "Face used for the active session's left-edge marker."
  :group 'omp-ide-manager)

(defface omp-ide-manager-idle-session-face
  '((t :background "#8a6a14" :foreground "white" :extend t))
  "Face used to highlight output-detected idle sessions in the manager sidebar."
  :group 'omp-ide-manager)

(defface omp-ide-manager-working-session-face
  '((t :background "#3f6b4f" :foreground "white" :extend t))
  "Face used to highlight working sessions in the manager sidebar."
  :group 'omp-ide-manager)

(defface omp-ide-manager-attention-session-face
  '((t :background "red" :foreground "white" :extend t))
  "Face used to highlight sessions that need the user: `needs-input' or `failed'.
Red is reserved for these rows."
  :group 'omp-ide-manager)

(defface omp-ide-manager-done-session-face
  '((t :background "#2f5f8f" :foreground "white" :extend t))
  "Face used to highlight sessions whose agent finished a turn."
  :group 'omp-ide-manager)

(defface omp-ide-manager-host-face
  '((t :inherit font-lock-type-face :weight bold))
  "Face for the remote host label in the manager sidebar.
Used for the `[host]' group heading in the grouped view and for the
`[host]' prefix of a row in the flat view.  A row status face still
wins over this face."
  :group 'omp-ide-manager)

(defface omp-ide-manager-session-title-face
  '((t :inherit shadow))
  "Face for the Session title line under a manager sidebar row.
Inherits `shadow' so the line dims with the user's theme.  It must
not set `:extend', because the row status faces extend to paint a
full-width row and this line must not read as a row."
  :group 'omp-ide-manager)

(defface omp-ide-manager-master-face
  '((t :foreground "#c792ea"))
  "Face for the mark of a Session that dispatches work.
It colors the `◆' glyph and the row name of a Session in omp master
mode and of the Master Session.  It sets only the foreground, so the
row keeps the background of its state face."
  :group 'omp-ide-manager)

(defconst omp-ide-manager--bell-glyph "🔔"
  ;; NOTE: Some fonts render this emoji taller than surrounding fixed-pitch
  ;; text, which can make manager rows look uneven. Keep the current glyph for
  ;; now, but prefer a text-style or ASCII marker if we revisit the gutter UI.
  "Bell glyph used to mark idle sessions in the manager sidebar.")

(defconst omp-ide-manager--working-glyph "⚙︎"
  "Gear glyph used to mark working sessions in the manager sidebar.")

(defconst omp-ide-manager--pin-glyph "📌"
  "Pin glyph used to mark pinned sessions in the manager sidebar.")

(defconst omp-ide-manager--needs-input-glyph "?"
  "Glyph used to mark sessions whose agent waits for the user.
Text-width glyphs only: emoji such as ❓ report `string-width' 1 but
render two cells wide, which breaks gutter alignment.")

(defconst omp-ide-manager--done-glyph "✓"
  "Glyph used to mark sessions whose agent finished a turn.")

(defconst omp-ide-manager--failed-glyph "✗"
  "Glyph used to mark sessions whose agent turn failed.")

(defconst omp-ide-manager--marker-gutter-width 2
  "Fixed display width for the left marker gutter.")

(cl-defstruct omp-ide-manager-item
  "Sidebar row state for a managed session."
  session-key
  directory
  custom-name
  order
  created-at
  display-name
  secondary-text
  pinned
  order-key
  live-p
  host
  zmx-name
  cli-type
  group-metadata
  master
  master-mode)

(defvar omp-ide-manager--items nil
  "Current manager items.")

(defvar omp-ide-manager--scope-state (make-hash-table :test 'equal)
  "Per-scope manager view state keyed by scope key.")

(defvar omp-ide-manager--priority-visits (make-hash-table :test 'equal)
  "Per-scope priority passes.
Each record holds :visited entries, a :resume key, and a :history stack.")

(defvar omp-ide-manager--uncleared-visits (make-hash-table :test 'equal)
  "Per-scope uncleared passes.
Each record holds :visited entries, a :resume key, and a :history stack.")

(defvar omp-ide-manager--pass-switch nil
  "Non-nil while a priority or uncleared pass performs its own switch.
Those commands write their own :history stack, so
`omp-ide-manager--record-switch-history' stands down.")

(defvar omp-ide-manager--layouts (make-hash-table :test 'equal)
  "Saved layouts keyed by session key.")

(defconst omp-ide-manager--layout-persistent-parameters
  '((window-side . writable) (window-slot . writable)
    (clone-of . t) (context . writable))
  "Window parameters captured into a persisted layout's `:window-state'.
Bound as `window-persistent-parameters' while capturing a layout, so
third-party window parameters (for example `better-jumper' jump
history) that other packages register globally are not pulled into
the persisted state.  This mirrors Emacs's own defaults plus the
`window-side'/`window-slot' pair Emacs adds when a side window such as
the manager sidebar is created.")

(defvar omp-ide-manager--companion-shells (make-hash-table :test 'equal)
  "Runtime shell buffer objects keyed by canonical Session ID.")

(defvar omp-ide-manager--legacy-adopted-p nil
  "Non-nil when the current item rebuild adopted directory-keyed state.")

(defconst omp-ide-manager--buffer-name "*claude-code-manager*"
  "Manager sidebar buffer name.")

(defconst omp-ide-manager--buffer-name-regexp
  "^\\*claude-code-manager\\(?:[:].*\\)?\\*$"
  "Regexp matching global and scoped manager buffer names.")

(defun omp-ide-manager--scope-key (scope)
  "Return a stable key for manager SCOPE."
  (pcase (plist-get scope :type)
    ('global "global")
    ('repo (format "repo:%s" (plist-get scope :git-root)))
    (_ (error "Unknown manager scope: %S" scope))))

(defun omp-ide-manager--buffer-name-for-scope (scope)
  "Return the manager buffer name for SCOPE."
  (pcase (plist-get scope :type)
    ('global omp-ide-manager--buffer-name)
    ('repo (let* ((git-root (file-name-as-directory
                             (expand-file-name (plist-get scope :git-root))))
                  (repo-name (file-name-nondirectory
                              (directory-file-name git-root)))
                  (root-hash (substring (md5 git-root) 0 8)))
             (format "*claude-code-manager:%s@%s*" repo-name root-hash)))
    (_ (error "Unknown manager scope: %S" scope))))

(defun omp-ide-manager--scope-state-entry (scope)
  "Return the state plist stored for SCOPE."
  (gethash (omp-ide-manager--scope-key scope)
           omp-ide-manager--scope-state))

(defun omp-ide-manager--set-scope-state-entry (scope state)
  "Store STATE plist for SCOPE and sync legacy global aliases."
  (puthash (omp-ide-manager--scope-key scope)
           state
           omp-ide-manager--scope-state)
  (when (eq (plist-get scope :type) 'global)
    (setq omp-ide-manager--items (plist-get state :items)))
  state)

(defun omp-ide-manager--scope-items (scope)
  "Return the current items stored for SCOPE."
  (if (eq (plist-get scope :type) 'global)
      (or (plist-get (omp-ide-manager--scope-state-entry scope) :items)
          omp-ide-manager--items)
    (plist-get (omp-ide-manager--scope-state-entry scope) :items)))

(defun omp-ide-manager--group-order (scope)
  "Return SCOPE's stored group identities in display order."
  (plist-get (omp-ide-manager--scope-state-entry scope) :group-order))

(defun omp-ide-manager--store-group-order (scope keys)
  "Store KEYS as SCOPE's leading group order, keeping other stored identities."
  ;; ponytail: stale identities are never pruned; prune when the list grows enough to matter.
  (let* ((state (copy-sequence
                 (or (omp-ide-manager--scope-state-entry scope)
                     (list :items omp-ide-manager--items))))
         (rest (cl-remove-if (lambda (key) (member key keys))
                             (plist-get state :group-order))))
    (omp-ide-manager--set-scope-state-entry
     scope (plist-put state :group-order (append keys rest)))))

(defun omp-ide-manager--view (scope)
  "Return the presentation for SCOPE."
  (if (and (eq (plist-get scope :type) 'global)
           (eq (plist-get (omp-ide-manager--scope-state-entry scope) :view)
               'grouped))
      'grouped
    'flat))

(defun omp-ide-manager--normalize-view (view)
  "Return VIEW normalized to `flat' or `grouped'."
  (if (eq view 'grouped) 'grouped 'flat))

(defun omp-ide-manager--valid-group-order (keys)
  "Return KEYS limited to well-formed group identities."
  (cl-remove-if-not
   (lambda (key)
     (and (proper-list-p key) (= (length key) 3)
          (memq (nth 0 key) '(git non-git unresolved unresolved-session))
          (or (null (nth 1 key)) (stringp (nth 1 key)))
          (stringp (nth 2 key))))
   (and (proper-list-p keys) keys)))

(defun omp-ide-manager--valid-group-metadata (metadata host directory)
  "Return validated METADATA for exact HOST and DIRECTORY, or nil."
  (when (and (proper-list-p metadata) (cl-evenp (length metadata)))
    (let ((kind (plist-get metadata :kind))
          (common (plist-get metadata :common-dir))
          (project (plist-get metadata :project-path))
          (worktree (plist-get metadata :worktree-path))
          (branch (plist-get metadata :branch)))
      (when (and (equal host (plist-get metadata :host))
                 (equal directory (plist-get metadata :directory))
                 (or (null host) (omp-ide-zmx--valid-host-p host))
                 (omp-ide-zmx--valid-directory-p directory)
                 (omp-ide-zmx--valid-directory-p project)
                 (or (null branch)
                     (and (stringp branch) (not (string-empty-p branch))
                          (not (string-match-p "[[:cntrl:]]" branch))))
                 (pcase kind
                   ('git
                    (and (omp-ide-zmx--valid-directory-p common)
                         (or (null worktree)
                             (omp-ide-zmx--valid-directory-p worktree))))
                   ('non-git
                    (and (null common) (null worktree) (null branch)
                         (or (null host) (equal project directory))))))
        (list :kind kind
              :host (and host (substring-no-properties host))
              :directory (substring-no-properties directory)
              :common-dir (and common (substring-no-properties common))
              :project-path (substring-no-properties project)
              :worktree-path (and worktree (substring-no-properties worktree))
              :branch (and branch (substring-no-properties branch)))))))

(defun omp-ide-manager--group-key (item)
  "Return the repository identity for ITEM without querying Git or SSH.
A Master Session row has the key (master), which is no Project group."
  (let* ((host (omp-ide-manager-item-host item))
         (directory (omp-ide-manager-item-directory item))
         (metadata (omp-ide-manager-item-group-metadata item)))
    (if (omp-ide-manager-item-master item)
        '(master)
      (pcase (plist-get metadata :kind)
        ('git (list 'git host (plist-get metadata :common-dir)))
        ('non-git (list 'non-git host (plist-get metadata :project-path)))
        (_ (if (and (stringp directory) (not (string-empty-p directory)))
               (list 'unresolved host
                     (if host directory
                       (condition-case nil (directory-file-name (file-truename directory))
                         (file-error directory))))
             (list 'unresolved-session host
                   (omp-ide-manager-item-session-key item))))))))

(defun omp-ide-manager--local-group-metadata (directory)
  "Read local repository metadata for DIRECTORY, or return nil on error."
  (let ((stderr (make-temp-file "oi-git-stderr-"))
        (process-environment (copy-sequence process-environment)))
    (unwind-protect
        (condition-case nil
            (let ((default-directory (file-name-as-directory directory)))
              (dolist (name '("GIT_DIR" "GIT_WORK_TREE" "GIT_COMMON_DIR"))
                (setenv name nil))
              (setenv "LC_ALL" "C")
              (cl-labels
                  ((query (&rest args)
                     (with-temp-buffer
                       (let ((status (apply #'process-file "git" nil
                                            (list (current-buffer) stderr) nil args)))
                         (list status (string-remove-suffix "\n" (buffer-string))
                               (with-temp-buffer
                                 (insert-file-contents stderr)
                                 (buffer-string))))))
                   (value (result)
                     (unless (eq (car result) 0)
                       (error "Git metadata query failed: %s" (nth 2 result)))
                     (cadr result)))
                (let ((common-result (query "rev-parse" "--git-common-dir")))
                  (if (and (eq (car common-result) 128)
                           (string-match-p
                            (concat "\\`fatal: not a git repository (or any "
                                    "\\(?:of the parent directories): \\.git\n"
                                    "\\|parent up to mount point [^\n]+)\n"
                                    "Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set)\\.\n\\)\\'")
                            (nth 2 common-result)))
                      (omp-ide-manager--valid-group-metadata
                       (list :kind 'non-git :host nil :directory directory
                             :project-path (directory-file-name (file-truename directory)))
                       nil directory)
                    (let* ((common (directory-file-name
                                    (file-truename (expand-file-name
                                                    (value common-result) directory))))
                           (root-result (query "rev-parse" "--show-toplevel"))
                           (root (if (eq (car root-result) 0)
                                     (directory-file-name (file-truename (cadr root-result)))
                                   (unless (equal (value (query "rev-parse" "--is-bare-repository")) "true")
                                     (error "Cannot read the Worktree root"))
                                   nil))
                           (branch-result (query "symbolic-ref" "--quiet" "--short" "HEAD"))
                           (branch (unless (eq (car branch-result) 1)
                                     (value branch-result))))
                      (omp-ide-manager--valid-group-metadata
                       (list :kind 'git :host nil :directory directory :common-dir common
                             :project-path (if (equal (file-name-nondirectory common) ".git")
                                               (directory-file-name (file-name-directory common))
                                             common)
                             :worktree-path root :branch branch)
                       nil directory))))))
          (error nil))
      (delete-file stderr))))

(defun omp-ide-manager--refresh-local-group-metadata (items)
  "Refresh local metadata once per unique directory in ITEMS."
  (let ((queried (make-hash-table :test 'equal))
        (missing (make-symbol "missing")))
    (dolist (item items)
      (unless (omp-ide-manager-item-host item)
        (let* ((directory (omp-ide-manager-item-directory item))
               (metadata (gethash directory queried missing)))
          (when (eq metadata missing)
            (setq metadata (and directory
                                (omp-ide-manager--local-group-metadata directory)))
            (puthash directory metadata queried))
          (when metadata
            (setf (omp-ide-manager-item-group-metadata item) metadata)
            (when-let* ((session (omp-ide--get-session
                                  (omp-ide-manager-item-session-key item))))
              (omp-ide--set-session-group-metadata session metadata))))))))

(defun omp-ide-manager--group-path (item)
  "Return ITEM's cached project path without local path interpretation."
  (or (plist-get (omp-ide-manager-item-group-metadata item) :project-path)
      (omp-ide-manager-item-directory item) ""))

(defun omp-ide-manager--group-headings (items)
  "Return group identity to (HEADING . PATH) mappings for ITEMS.
Master Session rows are in no Project group, so they have no entry."
  (let ((groups (make-hash-table :test 'equal))
        (names (make-hash-table :test 'equal)))
    (dolist (item items)
      (let ((key (omp-ide-manager--group-key item)))
        (unless (or (omp-ide-manager-item-master item) (gethash key groups))
          (let* ((path (omp-ide-manager--group-path item))
                 (base (or (car (last (split-string path "/" t))) "/"))
                 (name (if (memq (car key) '(unresolved unresolved-session))
                           (concat base " [unresolved]") base)))
            (puthash key (cons name path) groups)
            (push key (gethash (list (cadr key) name) names))))))
    (maphash
     (lambda (_ keys)
       (when (cdr keys)
         (dolist (key keys)
           (let ((entry (gethash key groups)))
             (setcar entry (format "%s (%s)" (car entry) (cdr entry)))))))
     names)
    (clrhash names)
    (maphash (lambda (key entry) (push key (gethash (list (cadr key) (car entry)) names)))
             groups)
    (maphash
     (lambda (_ keys)
       (when (cdr keys)
         (dolist (key keys)
           (let ((entry (gethash key groups)))
             (setcar entry (format "%s %S" (car entry) key))))))
     names)
    groups))

(defun omp-ide-manager--grouped-labels (items)
  "Return cached, unambiguous grouped row labels keyed by ITEM."
  (let ((groups (make-hash-table :test 'equal))
        (labels (make-hash-table :test 'eq)))
    (dolist (item items)
      (push item (gethash (omp-ide-manager--group-key item) groups)))
    (maphash
     (lambda (_ group)
       (let ((counts (make-hash-table :test 'equal))
             bases)
         (dolist (item group)
           (let* ((metadata (omp-ide-manager-item-group-metadata item))
                  (branch (or (when-let* ((name (plist-get metadata :branch)))
                                (let ((prefix (and omp-ide-manager-hide-branch-prefix
                                                   (seq-find (lambda (p) (string-prefix-p p name))
                                                             omp-ide-manager-hidden-branch-prefixes))))
                                  (if (and prefix (> (length name) (length prefix)))
                                      (substring name (length prefix))
                                    name)))
                              (car (last (split-string
                                          (or (plist-get metadata :worktree-path)
                                              (omp-ide-manager-item-directory item) "")
                                          "/" t)))
                              "/"))
                  (custom (omp-ide-manager-item-custom-name item))
                  (base (if custom (concat branch " · " custom) branch)))
             (setq base (replace-regexp-in-string
                         "[[:cntrl:]]" " " (substring-no-properties base)))
             (push base bases)
             (puthash base (1+ (gethash base counts 0)) counts)))
         (setq bases (nreverse bases))
         (cl-mapc
          (lambda (item name) (puthash item name labels))
          group
          (omp-ide-manager--disambiguate-display-names
           group
           (cl-mapcar
            (lambda (item base)
              (if (and (> (gethash base counts) 1)
                       (null (omp-ide-manager-item-custom-name item)))
                  (format "%s · %s" base (or (omp-ide-manager-item-order item)
                                             (omp-ide-manager-item-session-key item)))
                base))
            group bases)))))
     groups)
    labels))

(defun omp-ide-manager--group-less-p (left right headings positions)
  "Compare LEFT and RIGHT group identities using HEADINGS and stored POSITIONS."
  (let ((left-position (and positions (gethash left positions)))
        (right-position (and positions (gethash right positions))))
    (cond
     ((and left-position right-position) (< left-position right-position))
     (left-position t)
     (right-position nil)
     (t
      (let ((left-name (car (gethash left headings)))
            (right-name (car (gethash right headings)))
            (left-host (cadr left))
            (right-host (cadr right)))
        (cond
         ((not (equal left-name right-name))
          (string-version-lessp left-name right-name))
         ((equal left-host right-host)
          (string< (prin1-to-string left) (prin1-to-string right)))
         ((null left-host) t)
         ((null right-host) nil)
         (t (string-version-lessp left-host right-host))))))))

(defun omp-ide-manager--scope-selected-session-key (scope)
  "Return the last selected session key stored for SCOPE."
  (plist-get (omp-ide-manager--scope-state-entry scope)
             :selected-session-key))

(defun omp-ide-manager--scope-active-session-key (scope)
  "Return the active session key stored for SCOPE."
  (plist-get (omp-ide-manager--scope-state-entry scope)
             :active-session-key))

(defun omp-ide-manager--set-scope-selected-session-key
    (scope session-key)
  "Store SESSION-KEY as the last selected row for SCOPE."
  (let ((state (copy-sequence
                (or (omp-ide-manager--scope-state-entry scope)
                    (and (eq (plist-get scope :type) 'global)
                         (list :items omp-ide-manager--items))))))
    (omp-ide-manager--set-scope-state-entry
     scope
     (plist-put state :selected-session-key session-key))))

(defun omp-ide-manager--set-scope-active-session-key
    (scope session-key)
  "Store SESSION-KEY as the active session for SCOPE."
  (let ((state (copy-sequence
                (or (omp-ide-manager--scope-state-entry scope)
                    (and (eq (plist-get scope :type) 'global)
                         (list :items omp-ide-manager--items))))))
    (omp-ide-manager--set-scope-state-entry
     scope
     (plist-put state :active-session-key session-key))))

(defun omp-ide-manager--set-scope-items (scope items)
  "Store ITEMS for SCOPE."
  (let ((state (copy-sequence (omp-ide-manager--scope-state-entry scope))))
    (omp-ide-manager--set-scope-state-entry
     scope
     (plist-put state :items items))))

(defun omp-ide-manager--git-dir-checkout (git-dir)
  "Return the checkout of GIT-DIR, or nil when it has none.
Git reports a submodule's gitdir (.git/modules/X) as its main worktree;
`--show-toplevel' run there follows core.worktree to the real checkout."
  (car (ignore-errors
         (process-lines "git" "-C" git-dir "rev-parse" "--show-toplevel"))))

(defun omp-ide-manager--current-git-root ()
  "Return the current Git root directory when available."
  (or
   (when-let* ((default-directory (and default-directory
                                       (file-name-as-directory
                                        (expand-file-name default-directory))))
               (common-dir-line (car (ignore-errors
                                       (process-lines "git" "-C" default-directory
                                                      "rev-parse" "--git-common-dir"))))
               (common-dir (directory-file-name
                            (expand-file-name common-dir-line default-directory)))
               (root (if (string-equal (file-name-nondirectory common-dir) ".git")
                         (file-name-directory common-dir)
                       (omp-ide-manager--git-dir-checkout common-dir))))
     (file-name-as-directory root))
   (when-let* ((root (ignore-errors (vc-git-root default-directory))))
     (file-name-as-directory (expand-file-name root)))))

(defun omp-ide-manager--session-record (session-or-key)
  "Return the live session represented by SESSION-OR-KEY, or nil."
  (if (and (recordp session-or-key)
           (eq (type-of session-or-key) 'omp-ide-session))
      session-or-key
    (omp-ide--get-session session-or-key)))

(defun omp-ide-manager--session-host (session-or-key)
  "Return the remote host of SESSION-OR-KEY, including remembered targets."
  (if-let* ((session (omp-ide-manager--session-record session-or-key)))
      (omp-ide-session-host session)
    (when-let* ((item (omp-ide-manager--item-by-session-key session-or-key)))
      (omp-ide-manager-item-host item))))

(defun omp-ide-manager--remote-project-enabled-p
    (session-key &optional expected-host)
  "Return non-nil when SESSION-KEY's exact host admits Project views.
When EXPECTED-HOST is non-nil, require that exact current host."
  (when-let* ((host
               (omp-ide-manager--session-host session-key)))
    (and
     (or (null expected-host) (equal host expected-host))
     (member host omp-ide-remote-hosts)
     (member host omp-ide-remote-project-view-hosts))))

(defun omp-ide-manager--maybe-prepare-remote-project
    (session-key attachment frame reason)
  "Prepare SESSION-KEY's enabled remote Project view.
ATTACHMENT, FRAME, and REASON establish exact display ownership.
Saved shell layouts restore their existing windows without preparation.
Return nil without loading the feature when the host is not admitted."
  (when-let* ((host
               (omp-ide-manager--session-host session-key))
              ((omp-ide-manager--remote-project-enabled-p
                session-key))
              ((or (featurep 'omp-ide-remote-project)
                   (require 'omp-ide-remote-project nil t))))
    (let* ((intent (frame-parameter
                    (or frame (selected-frame))
                    'omp-ide-manager-remote-project-display))
           (request
            (or (and (equal session-key (plist-get intent :session-key))
                     (eq attachment (plist-get intent :attachment))
                     (plist-get intent :layout-request))
                (omp-ide-manager--make-layout-request
                 session-key
                 (when (memq reason '(replacement reattach))
                   (or (plist-get (gethash session-key omp-ide-manager--layouts)
                                  :preset)
                       'magit-left))
                 (memq reason '(first-display reset)) frame)))
           (shell-p (eq (plist-get request :companion-kind) 'shell)))
      (unless (and shell-p (not (plist-get request :allow-create)))
        (omp-ide-remote-project-prepare
         session-key host attachment frame reason request)))
    t))

(defun omp-ide-manager--session-directory (session-or-key)
  "Return the directory represented by SESSION-OR-KEY."
  (or (when-let* ((session
                   (omp-ide-manager--session-record session-or-key)))
        (omp-ide-session-directory session))
      (when-let* ((item (and (stringp session-or-key)
                             (omp-ide-manager--item-by-session-key
                              session-or-key))))
        (omp-ide-manager-item-directory item))
      session-or-key))

(defun omp-ide-manager--session-buffer (session-key)
  "Return SESSION-KEY's owned buffer, or its local legacy directory buffer."
  (if-let* ((session (omp-ide--get-session session-key)))
      (when (or (null (omp-ide-session-host session))
                (process-live-p (omp-ide-session-process session)))
        (or (and (buffer-live-p (omp-ide-session-buffer session))
                 (omp-ide-session-buffer session))
            (let ((process (omp-ide-session-process session)))
              (cond
               ((bufferp process) (and (buffer-live-p process) process))
               ((processp process) (process-buffer process))))))
    (when (and (stringp session-key)
               (file-name-absolute-p session-key)
               (not (omp-ide-manager--session-host session-key)))
      (omp-ide--get-session-buffer session-key))))

(defun omp-ide-manager--session-for-project-view-buffer (&optional buffer)
  "Return the live Session whose active layout owns BUFFER."
  (let* ((buffer (or buffer (current-buffer)))
         (session-key omp-ide-manager--current-session-key)
         (layout (and session-key
                      (gethash session-key omp-ide-manager--layouts)))
         (session (and session-key
                       (omp-ide--get-session session-key))))
    (when (and session
               (eq buffer (plist-get layout :project-view-buffer))
               (omp-ide-manager--session-buffer session-key))
      session)))

(defun omp-ide-manager--session-git-root (session-or-key)
  "Return the local Git root for SESSION-OR-KEY when available."
  (unless (omp-ide-manager--session-host session-or-key)
    (let ((default-directory
           (omp-ide-manager--session-directory session-or-key)))
      (omp-ide-manager--current-git-root))))

(defun omp-ide-manager--session-branch-name (session-or-key)
  "Return the local branch name for SESSION-OR-KEY when available."
  (unless (omp-ide-manager--session-host session-or-key)
    (car (ignore-errors
           (process-lines "git" "-C"
                          (omp-ide-manager--session-directory session-or-key)
                          "branch" "--show-current")))))

(defun omp-ide-manager--echo-path (path host)
  "Return PATH for echo text.

Abbreviate the home prefix only for a local path.  A remote PATH keeps
its full form, because HOST names a file system this Emacs never reads."
  (if (and (stringp path) (null host))
      (abbreviate-file-name path)
    path))

(defun omp-ide-manager--session-help-echo (session-key path)
  "Return help text for SESSION-KEY using PATH.

Append the current branch when SESSION-KEY is on a named branch."
  (let ((branch (omp-ide-manager--session-branch-name session-key))
        (path (omp-ide-manager--echo-path
               path (omp-ide-manager--session-host session-key))))
    (if (and (stringp branch) (not (string-empty-p branch)))
        (format "%s [%s]" path branch)
      path)))

(defun omp-ide-manager--resolve-scope (target)
  "Resolve TARGET into a manager scope plist."
  (pcase target
    ('global '(:type global))
    ('repo (if-let* ((git-root (omp-ide-manager--current-git-root)))
               (list :type 'repo :git-root git-root)
             (user-error "No git repo for repo-local manager")))
    ((pred listp) target)
    (_ (error "Unknown manager target: %S" target))))

(defun omp-ide-manager--default-target ()
  "Return the configured default manager target."
  (pcase omp-ide-manager-default-target
    ('global 'global)
    ('repo-local-when-in-git
     (if (omp-ide-manager--current-git-root) 'repo 'global))
    ('repo-local-always-fallback-global
     (if (omp-ide-manager--current-git-root) 'repo 'global))
    (_ (error "Unknown manager default target: %S"
              omp-ide-manager-default-target))))

(defun omp-ide-manager--scope-session-keys (scope session-keys)
  "Return SESSION-KEYS visible within SCOPE."
  (pcase (plist-get scope :type)
    ('global session-keys)
    ('repo
     (cl-remove-if-not
      (lambda (session-key)
        (let ((root (omp-ide-manager--session-git-root session-key))
              (target-root (plist-get scope :git-root)))
          (if omp-ide-manager-repo-include-nested
              (and root (string-prefix-p target-root root))
            (equal root target-root))))
      session-keys))
    (_ (error "Unknown manager scope: %S" scope))))

(defun omp-ide-manager--remote-label (host directory order &optional custom-name)
  "Return a host-qualified label without local interpretation of DIRECTORY."
  (format "[%s] %s · %s" host
          (or (car (last (split-string directory "/" t))) "/")
          (or custom-name order)))

(defun omp-ide-manager--default-session-label (session)
  "Return SESSION's stable project label."
  (if-let* ((host (omp-ide-session-host session)))
      (omp-ide-manager--remote-label
       host (omp-ide-session-directory session)
       (omp-ide-session-order session))
    (format "%s · %d"
            (file-name-nondirectory
             (directory-file-name (omp-ide-session-directory session)))
            (omp-ide-session-order session))))

(defun omp-ide-manager--scope-display-name (scope session-or-key)
  "Return the display name for SESSION-OR-KEY within SCOPE."
  (if-let* ((host (omp-ide-manager--session-host session-or-key)))
      (let* ((session (omp-ide-manager--session-record session-or-key))
             (item (unless session
                     (omp-ide-manager--item-by-session-key session-or-key))))
        (omp-ide-manager--remote-label
         host (omp-ide-manager--session-directory session-or-key)
         (if session (omp-ide-session-order session)
           (omp-ide-manager-item-order item))))
    (if-let* ((session (omp-ide-manager--session-record session-or-key)))
        (pcase (plist-get scope :type)
          ('global (omp-ide-manager--default-session-label session))
          ('repo
           (let* ((directory (omp-ide-session-directory session))
                  (basename (file-name-nondirectory
                             (directory-file-name directory)))
                  (base
                   (pcase omp-ide-manager-repo-label-strategy
                     ('basename basename)
                     ((or 'branch 'branch-or-basename)
                      (or (omp-ide-manager--session-branch-name session)
                          basename))
                     (_ (error "Unknown repo label strategy: %S"
                               omp-ide-manager-repo-label-strategy)))))
             (format "%s · %d" base (omp-ide-session-order session))))
          (_ (error "Unknown manager scope: %S" scope)))
      ;; Directory-key compatibility for callers without a live record.
      (let ((directory (omp-ide-manager--session-directory session-or-key)))
        (pcase (plist-get scope :type)
          ('global (file-name-nondirectory (directory-file-name directory)))
          ('repo
           (pcase omp-ide-manager-repo-label-strategy
             ('basename (file-name-nondirectory (directory-file-name directory)))
             ((or 'branch 'branch-or-basename)
              (or (omp-ide-manager--session-branch-name session-or-key)
                  (file-name-nondirectory (directory-file-name directory))))
             (_ (error "Unknown repo label strategy: %S"
                       omp-ide-manager-repo-label-strategy))))
          (_ (error "Unknown manager scope: %S" scope)))))))

(defun omp-ide-manager--disambiguate-display-names (items &optional names)
  "Disambiguate ITEMS' labels, or supplied NAMES without path suffixes."
  (let ((groups (make-hash-table :test 'equal))
        (labels (make-hash-table :test 'eq))
        (remaining names))
    (dolist (item items)
      (let ((display-name (or (pop remaining)
                              (omp-ide-manager-item-display-name item))))
        (push item (gethash display-name groups))
        (puthash item display-name labels)))
    (dolist (display-name (unless names (hash-table-keys groups)))
      (let ((group (nreverse (gethash display-name groups))))
        (when (> (length group) 1)
          (let ((suffix-length 1)
                resolved)
            (while (not resolved)
              (let ((seen (make-hash-table :test 'equal))
                    (collision nil))
                (dolist (item group)
                  (let* ((parts (split-string
                                 (directory-file-name
                                  (or (omp-ide-manager-item-directory item)
                                      (omp-ide-manager-item-session-key item)))
                                 "/" t))
                         (suffix-parts (last parts (min suffix-length
                                                        (length parts))))
                         (suffix (string-join suffix-parts "/")))
                    (if (gethash suffix seen)
                        (setq collision t)
                      (puthash suffix item seen))))
                (if (or (not collision)
                        (cl-every
                         (lambda (item)
                           (<= (length (split-string
                                        (directory-file-name
                                         (or (omp-ide-manager-item-directory item)
                                             (omp-ide-manager-item-session-key item)))
                                        "/" t))
                               suffix-length))
                         group))
                    (progn
                      (maphash
                       (lambda (suffix item)
                         (puthash item
                                  (format "%s [%s]" display-name suffix)
                                  labels))
                       seen)
                      (setq resolved t))
                  (setq suffix-length (1+ suffix-length)))))))))
    ;; Path suffixes can themselves match a literal custom name.  Extend only
    ;; those final collisions with the immutable session ID until all labels
    ;; are distinct.
    (let ((resolved nil))
      (while (not resolved)
        (let ((final-groups (make-hash-table :test 'equal)))
          (setq resolved t)
          (dolist (item items)
            (push item (gethash (gethash item labels) final-groups)))
          (maphash
           (lambda (label group)
             (when (> (length group) 1)
               (setq resolved nil)
               (dolist (item group)
                 (puthash
                  item
                  (format "%s [%s]" label
                          (omp-ide-manager-item-session-key item))
                  labels))))
           final-groups))))
    (mapcar (lambda (item) (gethash item labels)) items)))

(defvar omp-ide--sessions)

(defvar omp-ide-manager--current-session-key nil
  "Session key currently active in the manager frame.")

(defvar omp-ide-manager--focus-kept-session-key nil
  "Session that earned a focused-view row during its current activation.
It counts only while it equals `omp-ide-manager--current-session-key'.")

(defvar omp-ide-manager--focus-activation-key nil
  "Session most recently recorded as becoming current.
A window change records it before the manager makes it current, and
the idle handler renders in between.  Until the keys match, the old
current Session must not take the kept slot.")

(defvar omp-ide-manager--command-scope nil
  "Dynamic scope override for manager command helpers.")

(defvar omp-ide-manager--open-target nil
  "Directory currently selected for manager-open transient actions.")

(defvar omp-ide-manager--open-scope nil
  "Manager scope currently associated with open transient actions.")

(defvar omp-ide-manager--in-window-config-refresh nil
  "Non-nil while oi-manager is reasserting sidebar state after layout changes.")

(defun omp-ide-manager--advance-layout-epoch (&optional frame)
  "Advance FRAME's layout epoch and clear its old display and command intent."
  (let ((frame (or frame (selected-frame))))
    (set-frame-parameter
     frame 'omp-ide-manager-remote-project-epoch
     (1+
      (or
       (frame-parameter
        frame 'omp-ide-manager-remote-project-epoch)
       0)))
    (set-frame-parameter
     frame 'omp-ide-manager-remote-project-display nil)
    (set-frame-parameter
     frame 'omp-ide-manager-remote-project-command nil)))

(defun omp-ide-manager--set-remote-project-frame-intent
    (session-key terminal view view-window &optional frame request)
  "Record SESSION-KEY's TERMINAL, VIEW, VIEW-WINDOW, and REQUEST on FRAME."
  (let* ((frame (or frame (selected-frame)))
         (previous (frame-parameter frame 'omp-ide-manager-remote-project-display))
         (request (or request
                      (and (equal session-key (plist-get previous :session-key))
                           (eq terminal (plist-get previous :attachment))
                           (plist-get previous :layout-request))
                      (and (featurep 'omp-ide-remote-project)
                           (omp-ide-remote-project-resume-layout-request
                            session-key terminal frame
                            (plist-get (gethash session-key omp-ide-manager--layouts)
                                       :preset)))
                      (omp-ide-manager--make-layout-request
                       session-key
                       (or (plist-get (gethash session-key omp-ide-manager--layouts)
                                      :preset)
                           'magit-left)
                       nil frame))))
    (set-frame-parameter
     frame 'omp-ide-manager-remote-project-display
     (list
      :session-key session-key
      :attachment terminal
      :view view
      :view-window view-window
      :layout-request request
      :epoch
      (or
       (frame-parameter
        frame 'omp-ide-manager-remote-project-epoch)
       0)))))

(defun omp-ide-manager--remote-project-pre-command ()
  "Capture a visible remote Project-view layout before a user command.
Skip commands inside the minibuffer.  A top-level command such as
`find-file' runs them, and their hooks would clobber its snapshot."
  (let* ((frame (selected-frame))
         (intent
          (frame-parameter
           frame 'omp-ide-manager-remote-project-display))
         (terminal (plist-get intent :attachment))
         (view (plist-get intent :view))
         (terminal-window
          (and
           (buffer-live-p terminal)
           (get-buffer-window terminal frame)))
         (view-window
          (and
           (buffer-live-p view)
           (get-buffer-window view frame))))
    (when (zerop (minibuffer-depth))
      (set-frame-parameter
       frame 'omp-ide-manager-remote-project-command
       (when (and terminal-window view-window)
         (list
          :session-key (plist-get intent :session-key)
          :attachment terminal
          :view view
          :view-window view-window
          :epoch (plist-get intent :epoch)
          :started-in-view
          (eq (selected-window) view-window)))))))

(defun omp-ide-manager--remote-project-post-command ()
  "Record an actual user dismissal of a displayed remote Project view."
  (let* ((frame (selected-frame))
         (snapshot
          (and (zerop (minibuffer-depth))
               (frame-parameter
                frame 'omp-ide-manager-remote-project-command)))
         (intent
          (frame-parameter
           frame 'omp-ide-manager-remote-project-display)))
    (when snapshot
      (set-frame-parameter
       frame 'omp-ide-manager-remote-project-command nil)
      (let* ((session-key (plist-get snapshot :session-key))
             (attachment (plist-get snapshot :attachment))
             (view (plist-get snapshot :view))
             (view-window (plist-get snapshot :view-window))
             (gone
              (or
               (not (buffer-live-p view))
               (not (get-buffer-window view frame))))
             (dismissed
              (or
               (not (window-live-p view-window))
               (not (buffer-live-p view))
               (plist-get snapshot :started-in-view))))
        (when
            (and
             gone dismissed
             (equal session-key (plist-get intent :session-key))
             (eq attachment (plist-get intent :attachment))
             (eq attachment
                 (omp-ide-manager--session-buffer session-key))
             (equal
              (plist-get snapshot :epoch)
              (plist-get intent :epoch)))
          (omp-ide-remote-project-suppress
           session-key attachment)
          (set-frame-parameter
           frame 'omp-ide-manager-remote-project-display
           (plist-put
            (plist-put intent :view nil)
            :view-window nil)))))))

(add-hook 'pre-command-hook
          #'omp-ide-manager--remote-project-pre-command)
(add-hook 'post-command-hook
          #'omp-ide-manager--remote-project-post-command)

(defvar-local omp-ide-manager--managed-session nil
  "Non-nil when the current session buffer has been shown through oi-manager.")

(defvar-local omp-ide-manager--scope nil
  "Scope descriptor associated with the current manager buffer.")

(defvar-local omp-ide-manager--last-point-path nil
  "Last full path shown in the echo area for the current manager buffer.")

(defvar-local omp-ide-manager--pin-order-scope nil
  "Scope edited by the current pin-order buffer.")

(defvar-local omp-ide-manager--pin-order-snapshot nil
  "Opening pin-order snapshot as ordered (SESSION-KEY . NAME) pairs.")

(defvar-local omp-ide-manager--pin-order-view 'flat
  "View captured when the current order editor opened.")

(defvar-local omp-ide-manager--pin-order-grouping nil
  "Captured group identities, fixed headings, and baseline flat Session IDs.")

(defvar-local omp-ide-manager--pin-order-marked nil
  "Session IDs whose editor row shows the master mark.")

(defvar-local omp-ide-manager--pin-order-return-window nil
  "Content window replaced by the current pin-order buffer.")

(defvar-local omp-ide-manager--pin-order-return-buffer nil
  "Content buffer replaced by the current pin-order buffer.")

(defun omp-ide-manager--manager-buffer-p (&optional buffer)
  "Return non-nil when BUFFER is a manager buffer."
  (when-let* ((buffer (or buffer (current-buffer))))
    (with-current-buffer buffer
      (derived-mode-p 'omp-ide-manager-mode))))

(defun omp-ide-manager--scope-from-buffer (&optional buffer)
  "Return the manager scope stored in BUFFER, defaulting to global."
  (or (and buffer
           (with-current-buffer buffer
             (and (omp-ide-manager--manager-buffer-p buffer)
                  omp-ide-manager--scope)))
      '(:type global)))

(defun omp-ide-manager--visible-sidebar-scope-for-frame (&optional frame)
  "Return the visible manager sidebar scope for FRAME, if any.
When multiple manager sidebars are visible, prefer the configured default
scope when it is visible; otherwise return the first visible scope."
  (let* ((frame (or frame (selected-frame)))
         (visible-scopes nil)
         (current-git-root (ignore-errors
                             (omp-ide-manager--current-git-root))))
    (walk-windows
     (lambda (window)
       (when (and (window-live-p window)
                  (eq (window-frame window) frame)
                  (omp-ide-manager--valid-sidebar-window-p window))
         (when-let* ((scope (omp-ide-manager--scope-from-buffer
                             (window-buffer window))))
           (push scope visible-scopes))))
     'no-minibuf
     frame)
    (setq visible-scopes (nreverse visible-scopes))
    (or (and (= (length visible-scopes) 1)
             (car visible-scopes))
        (cl-find-if (lambda (scope)
                      (and (eq (plist-get scope :type) 'repo)
                           current-git-root
                           (equal (plist-get scope :git-root)
                                  current-git-root)))
                    visible-scopes)
        (let ((default-scope (omp-ide-manager--resolve-scope
                              (omp-ide-manager--default-target))))
          (when (member default-scope visible-scopes)
            default-scope))
        (car visible-scopes))))

(defun omp-ide-manager--scope-for-command ()
  "Return the manager scope for the current command context."
  (if omp-ide-manager--command-scope
      omp-ide-manager--command-scope
    (if (omp-ide-manager--manager-buffer-p)
        (omp-ide-manager--scope-from-buffer (current-buffer))
      (or (omp-ide-manager--visible-sidebar-scope-for-frame)
          (omp-ide-manager--resolve-scope
           (omp-ide-manager--default-target))))))

(defun omp-ide-manager--manager-buffers ()
  "Return all live manager buffers."
  (cl-remove-if-not #'omp-ide-manager--manager-buffer-p
                    (buffer-list)))

(defun omp-ide-manager--apply-window-compatibility ()
  "Hide the manager sidebar from common window-selection packages."
  (when (boundp 'winum-ignored-buffers-regexp)
    (add-to-list 'winum-ignored-buffers-regexp
                 (regexp-quote omp-ide-manager--buffer-name))
    (add-to-list 'winum-ignored-buffers-regexp
                 omp-ide-manager--buffer-name-regexp))
  (when (boundp 'aw-ignored-buffers)
    (add-to-list 'aw-ignored-buffers 'omp-ide-manager-mode)))

(with-eval-after-load 'winum
  (omp-ide-manager--apply-window-compatibility))

(with-eval-after-load 'ace-window
  (omp-ide-manager--apply-window-compatibility))

(omp-ide-manager--apply-window-compatibility)

(declare-function evil-set-initial-state "evil" (mode state))
(declare-function evil-define-key* "evil-core" (state keymap &rest bindings))

(defvar omp-ide-manager-mode-map (make-sparse-keymap)
  "Keymap for `omp-ide-manager-mode'.")

(define-key omp-ide-manager-mode-map (kbd "g") #'omp-ide-manager-avy-switch)
(define-key omp-ide-manager-mode-map (kbd "G") #'omp-ide-manager-avy-switch-all-or-refresh)
(define-key omp-ide-manager-mode-map (kbd "v") #'omp-ide-manager-toggle-grouped-view)
(define-key omp-ide-manager-mode-map (kbd "V") #'omp-ide-manager-toggle-session-titles)
(define-key omp-ide-manager-mode-map (kbd "f") #'omp-ide-manager-toggle-focused-view)
(define-key omp-ide-manager-mode-map (kbd "RET") #'omp-ide-manager-switch-at-point)
(define-key omp-ide-manager-mode-map (kbd "<mouse-1>") #'omp-ide-manager-switch-at-mouse)
(define-key omp-ide-manager-mode-map (kbd "SPC") #'omp-ide-manager-switch-at-point-preserve-focus)
(define-key omp-ide-manager-mode-map (kbd "n") #'omp-ide-manager-next-line)
(define-key omp-ide-manager-mode-map (kbd "p") #'omp-ide-manager-previous-line)
(define-key omp-ide-manager-mode-map (kbd "j") #'omp-ide-manager-next-line)
(define-key omp-ide-manager-mode-map (kbd "k") #'omp-ide-manager-previous-line)
(define-key omp-ide-manager-mode-map (kbd "C-j") #'omp-ide-manager-next-project-group)
(define-key omp-ide-manager-mode-map (kbd "C-k") #'omp-ide-manager-previous-project-group)
(define-key omp-ide-manager-mode-map (kbd "]") #'omp-ide-manager-next-priority-session)
(define-key omp-ide-manager-mode-map (kbd "[") #'omp-ide-manager-previous-priority-session)
(define-key omp-ide-manager-mode-map (kbd "o") #'omp-ide-manager-open)
(define-key omp-ide-manager-mode-map (kbd "w") #'omp-ide-manager-new-worktree)
(define-key omp-ide-manager-mode-map (kbd "W") #'omp-ide-manager-remote-worktree-menu)
(define-key omp-ide-manager-mode-map (kbd "s") #'omp-ide-manager-start-session-at-point)
(define-key omp-ide-manager-mode-map (kbd "S") #'omp-ide-manager-fork-at-point)
(define-key omp-ide-manager-mode-map (kbd "a") #'omp-ide-attach)
(define-key omp-ide-manager-mode-map (kbd "A") #'omp-ide-attach-select)
(define-key omp-ide-manager-mode-map (kbd "d") #'omp-ide-manager-disconnect-at-point)
(define-key omp-ide-manager-mode-map (kbd "X") #'omp-ide-manager-detach-at-point)
(define-key omp-ide-manager-mode-map (kbd "D") #'omp-ide-manager-detach-at-point)
(define-key omp-ide-manager-mode-map (kbd "P") #'omp-ide-manager-toggle-pin)
(define-key omp-ide-manager-mode-map (kbd "E") #'omp-ide-manager-edit-pin-order)
(define-key omp-ide-manager-mode-map (kbd "r") #'omp-ide-manager-rename-at-point)
(define-key omp-ide-manager-mode-map (kbd "R") #'omp-ide-manager-reset-layout-at-point)
(define-key omp-ide-manager-mode-map (kbd "c") #'omp-ide-manager-reattach-at-point)
(define-key omp-ide-manager-mode-map (kbd "K") #'omp-ide-manager-stop-at-point)
(define-key omp-ide-manager-mode-map (kbd "M-p") #'omp-ide-manager-move-up)
(define-key omp-ide-manager-mode-map (kbd "M-n") #'omp-ide-manager-move-down)
(define-key omp-ide-manager-mode-map (kbd "M-k") #'omp-ide-manager-move-up)
(define-key omp-ide-manager-mode-map (kbd "M-j") #'omp-ide-manager-move-down)
(define-key omp-ide-manager-mode-map (kbd "M-P") #'omp-ide-manager-move-group-up)
(define-key omp-ide-manager-mode-map (kbd "M-N") #'omp-ide-manager-move-group-down)
(define-key omp-ide-manager-mode-map (kbd "M-K") #'omp-ide-manager-move-group-up)
(define-key omp-ide-manager-mode-map (kbd "M-J") #'omp-ide-manager-move-group-down)
(define-key omp-ide-manager-mode-map (kbd "C-s") #'omp-ide-manager-sort-menu)
(define-key omp-ide-manager-mode-map (kbd "y") #'omp-ide-manager-copy-menu)
(define-key omp-ide-manager-mode-map (kbd "!") #'omp-ide-manager-clear-all-idle-state)
(define-key omp-ide-manager-mode-map (kbd "?") #'omp-ide-manager-dispatch)

(defvar omp-ide-manager-pin-order-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'omp-ide-manager-pin-order-apply)
    (define-key map (kbd "C-c C-k") #'omp-ide-manager-pin-order-cancel)
    (define-key map (kbd "C-c C-s") #'omp-ide-manager-sort-menu)
    (define-key map (kbd "M-p") #'omp-ide-manager-pin-order-move-up)
    (define-key map (kbd "M-n") #'omp-ide-manager-pin-order-move-down)
    (define-key map (kbd "M-k") #'omp-ide-manager-pin-order-move-up)
    (define-key map (kbd "M-j") #'omp-ide-manager-pin-order-move-down)
    (define-key map (kbd "M-P") #'omp-ide-manager-pin-order-move-group-up)
    (define-key map (kbd "M-N") #'omp-ide-manager-pin-order-move-group-down)
    (define-key map (kbd "M-K") #'omp-ide-manager-pin-order-move-group-up)
    (define-key map (kbd "M-J") #'omp-ide-manager-pin-order-move-group-down)
    map)
  "Keymap for `omp-ide-manager-pin-order-mode'.")
(dotimes (index 10)
  (let ((slot (if (= index 9) 10 (1+ index))))
    (define-key
     omp-ide-manager-mode-map
     (kbd (number-to-string (mod (1+ index) 10)))
     (lambda ()
       (interactive)
       (omp-ide-manager-switch-by-slot-preserve-focus slot)))))

(defun omp-ide-manager--setup-evil-state ()
  "Start manager and attach-select buffers in Evil emacs state.
No-op when Evil is unavailable."
  (when (fboundp 'evil-set-initial-state)
    (evil-set-initial-state 'omp-ide-manager-mode 'emacs)
    (evil-set-initial-state 'omp-ide-attach-select-mode 'emacs)))

(defun omp-ide-manager--setup-pin-order-evil-keys ()
  "Mirror pin-order editor M- bindings into Evil normal state.
Does nothing when Evil is not available.  Keymaps store M- keys
under the ESC prefix, so iterate that sub-keymap."
  (when (fboundp 'evil-define-key*)
    (let ((esc-map (lookup-key omp-ide-manager-pin-order-mode-map
                               (kbd "ESC"))))
      (when (keymapp esc-map)
        (map-keymap
         (lambda (event definition)
           (when (and (integerp event) (commandp definition))
             (evil-define-key* 'normal
                               omp-ide-manager-pin-order-mode-map
                               (vector 27 event) definition)))
         esc-map)))))

(with-eval-after-load 'evil
  (omp-ide-manager--setup-evil-state)
  (omp-ide-manager--setup-pin-order-evil-keys))

(omp-ide-manager--setup-evil-state)
(omp-ide-manager--setup-pin-order-evil-keys)

(define-derived-mode omp-ide-manager-mode special-mode "CC-Manager"
  "Major mode for the oi-manager sidebar."
  (setq truncate-lines t)
  ;; The sidebar is rendered output, so it needs no undo.  With undo on, the
  ;; list reached 2.45M entries after 4 days: half of the live heap, and each
  ;; GC pause went from 0.24s to 0.54s.
  (buffer-disable-undo)
  (setq-local global-hl-line-mode nil)
  (setq-local omp-ide-manager--last-point-path nil)
  (add-hook 'post-command-hook #'omp-ide-manager--show-point-path nil t)
  (when (featurep 'hl-line)
    (hl-line-mode -1)))

(define-derived-mode omp-ide-manager-pin-order-mode text-mode
  "CC-Pin-Order"
  "Major mode for editing the complete manager pin order."
  (setq truncate-lines t)
  ;; `kill-ring-deindent-mode' advises the global filter and re-inserts
  ;; killed indentation without text properties.  Cut rows and headings
  ;; must keep their hidden Session and heading identities.
  (setq-local filter-buffer-substring-function #'buffer-substring--filter)
  ;; Yank strips these by default, so a pasted heading would lose its
  ;; color and path tooltip.
  (setq-local yank-excluded-properties
              (if (listp yank-excluded-properties)
                  (cl-set-difference yank-excluded-properties '(font-lock-face help-echo))
                yank-excluded-properties)))

(defun omp-ide-manager--serialize-item (item)
  "Convert manager ITEM to a persistable plist."
  (list :session-key (omp-ide-manager-item-session-key item)
        :directory (omp-ide-manager-item-directory item)
        :host (omp-ide-manager-item-host item)
        :zmx-name (omp-ide-manager-item-zmx-name item)
        :cli-type (omp-ide-manager-item-cli-type item)
        :custom-name (omp-ide-manager-item-custom-name item)
        :order (omp-ide-manager-item-order item)
        :created-at (omp-ide-manager-item-created-at item)
        :display-name (omp-ide-manager-item-display-name item)
        :secondary-text (omp-ide-manager-item-secondary-text item)
        :pinned (omp-ide-manager-item-pinned item)
        :order-key (omp-ide-manager-item-order-key item)
        :live-p (omp-ide-manager-item-live-p item)
        :group-metadata (omp-ide-manager--valid-group-metadata
                         (omp-ide-manager-item-group-metadata item)
                         (omp-ide-manager-item-host item)
                         (omp-ide-manager-item-directory item))
        :master (omp-ide-manager-item-master item)
        :master-mode (omp-ide-manager-item-master-mode item)))

(defun omp-ide-manager--deserialize-item (data)
  "Convert persisted DATA into an item, rejecting invalid remote metadata."
  (let* ((host (plist-get data :host))
         (directory (plist-get data :directory))
         (order (plist-get data :order))
         (custom-name (plist-get data :custom-name)))
    (if (and host
             (not (and (omp-ide-zmx--valid-host-p host)
                       (omp-ide-zmx--valid-name-p (plist-get data :zmx-name))
                       (omp-ide-zmx--valid-directory-p directory)
                       (memq (plist-get data :cli-type) '(claude codex opencode pi omp))
                       (stringp (plist-get data :session-key))
                       (not (string-empty-p (plist-get data :session-key)))
                       (or (null order) (and (integerp order) (> order 0)))
                       (or (null custom-name) (stringp custom-name)))))
        (progn
          (message "Ignored invalid remote history for %S. Discover the target again." host)
          nil)
      (make-omp-ide-manager-item
       :session-key (plist-get data :session-key)
       :directory directory
       :host host
       :zmx-name (plist-get data :zmx-name)
       :cli-type (plist-get data :cli-type)
       :custom-name custom-name
       :order (if host (or order 1) order)
       :created-at (plist-get data :created-at)
       :display-name (if host
                         (omp-ide-manager--remote-label
                          host directory (or order 1) custom-name)
                       (plist-get data :display-name))
       :secondary-text (if host directory (plist-get data :secondary-text))
       :pinned (plist-get data :pinned)
       :order-key (plist-get data :order-key)
       :live-p (and (null host) (plist-get data :live-p))
       :group-metadata (omp-ide-manager--valid-group-metadata
                        (plist-get data :group-metadata) host directory)
       :master (and (plist-get data :master) t)
       :master-mode (and (plist-get data :master-mode) t)))))

(defun omp-ide-manager--persistable-layout (layout)
  "Return LAYOUT without memory-only companion identity."
  (if (not (listp layout))
      layout
    (let (persistable)
      (while layout
        (let ((key (pop layout))
              (value (pop layout)))
          (unless
              (memq key
                    '(:project-view-buffer :project-view-name :shell-buffer))
            (push key persistable)
            (push value persistable))))
      (nreverse persistable))))

(defun omp-ide-manager--serialize-layouts ()
  "Return persisted layout data as an alist.
All layouts are kept as candidates: none are dropped just because a
session is not currently enumerable, since remote zmx sessions may
not be known yet at startup.  Candidates whose session key is in
`omp-ide-manager--all-items' sort before unknown ones, and
ties break by `:captured-at' descending (missing counts as 0).  The
result is capped at `omp-ide-manager--layout-limit' entries
so persisted state stays bounded."
  (let ((known-keys (make-hash-table :test 'equal))
        layouts)
    (dolist (item (omp-ide-manager--all-items))
      (puthash (omp-ide-manager-item-session-key item) t known-keys))
    (maphash
     (lambda (session-key layout)
       (push
        (cons
         session-key
         (omp-ide-manager--persistable-layout layout))
        layouts))
     omp-ide-manager--layouts)
    (setq layouts
          (sort layouts
                (lambda (a b)
                  (let ((a-known (and (gethash (car a) known-keys) t))
                        (b-known (and (gethash (car b) known-keys) t)))
                    (if (not (eq a-known b-known))
                        a-known
                      (> (or (plist-get (cdr a) :captured-at) 0)
                         (or (plist-get (cdr b) :captured-at) 0)))))))
    (if (> (length layouts) omp-ide-manager--layout-limit)
        (cl-subseq layouts 0 omp-ide-manager--layout-limit)
      layouts)))

(defun omp-ide-manager--serialize-scope-state ()
  "Return persisted scope view state as an alist."
  (let ((global-scope '(:type global))
        serialized)
    ;; Keep the legacy global alias synchronized until all callers are scope-aware.
    (omp-ide-manager--set-scope-items global-scope omp-ide-manager--items)
    (maphash
     (lambda (scope-key state)
       (push (cons scope-key
                   (append
                    (list :items (mapcar #'omp-ide-manager--serialize-item
                                         (plist-get state :items))
                          :selected-session-key
                          (plist-get state :selected-session-key)
                          :active-session-key
                          (plist-get state :active-session-key))
                    (when (equal scope-key "global")
                      (list :view (omp-ide-manager--normalize-view
                                   (plist-get state :view))
                            :group-order (plist-get state :group-order)))))
             serialized))
     omp-ide-manager--scope-state)
    (nreverse serialized)))

(defun omp-ide-manager--deserialize-scope-state (scopes)
  "Return hash table for persisted SCOPES."
  (let ((table (make-hash-table :test 'equal)))
    (dolist (entry scopes)
      (puthash (car entry)
               (append
                (list :items (delq nil (mapcar #'omp-ide-manager--deserialize-item
                                               (plist-get (cdr entry) :items)))
                      :selected-session-key
                      (plist-get (cdr entry) :selected-session-key)
                      :active-session-key
                      (plist-get (cdr entry) :active-session-key))
                (when (equal (car entry) "global")
                  (list :view (omp-ide-manager--normalize-view
                               (plist-get (cdr entry) :view))
                        :group-order
                        (omp-ide-manager--valid-group-order
                         (plist-get (cdr entry) :group-order)))))
               table))
    table))

(defun omp-ide-manager--deserialize-layouts (layouts)
  "Return hash table for persisted LAYOUTS."
  (let ((table (make-hash-table :test 'equal)))
    (dolist (entry layouts)
      (puthash (car entry) (cdr entry) table))
    table))

(defun omp-ide-manager--repository-path (path)
  "Return PATH without its trailing slashes.
One repository reaches this history from an Agent's own start
directory and from a picker choice, so both shapes must converge.  The
strip is lexical, and an all-slash PATH collapses to the host root,
which stays usable.  An empty or non-string PATH is untrusted metadata
that passes through unchanged, for its caller to reject."
  (if (and (stringp path) (not (string-empty-p path)))
      (let ((trimmed (replace-regexp-in-string "/+\\'" "" path)))
        (if (string-empty-p trimmed) "/" trimmed))
    path))

(defun omp-ide-manager--normalize-remote-repositories (repositories)
  "Return validated, deduplicated, bounded REPOSITORIES metadata.
Paths converge on one shape first, so two spellings of one repository
yield one candidate."
  (let (result)
    (when (proper-list-p repositories)
      (dolist (entry repositories)
        (when (and (consp entry)
                   (omp-ide-zmx--valid-host-p (car entry))
                   (proper-list-p (cdr entry))
                   (not (assoc (car entry) result)))
          (let (paths)
            (dolist (path (cdr entry))
              (let ((path (omp-ide-manager--repository-path path)))
                (when (and (< (length paths)
                              omp-ide-manager--remote-repository-limit)
                           (omp-ide-zmx--valid-directory-p path)
                           (not (member path paths)))
                  (setq paths (append paths (list path))))))
            (when paths
              (push (cons (copy-sequence (car entry)) paths) result))))))
    (nreverse result)))

(defun omp-ide-manager--record-remote-repository (host repository)
  "Record accepted HOST and REPOSITORY as the most recent target.
REPOSITORY drops its trailing slashes, so one repository stays one
candidate however the path arrived."
  (omp-ide-zmx--validate-host host)
  (setq repository (omp-ide-manager--repository-path repository))
  (unless (omp-ide-zmx--valid-directory-p repository)
    (user-error "Host %s requires an absolute repository path" host))
  (let* ((entry (assoc host omp-ide-manager--remote-repositories))
         (paths (cons (copy-sequence repository)
                      (delete repository (copy-sequence (cdr entry))))))
    (setq paths
          (cl-subseq paths 0 (min (length paths)
                                  omp-ide-manager--remote-repository-limit)))
    (if entry
        (setcdr entry paths)
      (push (cons (copy-sequence host) paths)
            omp-ide-manager--remote-repositories))
    (omp-ide-manager--save-state)))

(defun omp-ide-manager--serialize-state ()
  "Return current manager state as a plist."
  (list :version omp-ide-manager--state-version
        :scopes (omp-ide-manager--serialize-scope-state)
        :layouts (omp-ide-manager--serialize-layouts)
        :remote-repositories
        (copy-tree omp-ide-manager--remote-repositories)))

(defun omp-ide-manager--restore-state (data)
  "Restore manager state from persisted DATA."
  (setq omp-ide-manager--scope-state
        (if-let* ((scopes (plist-get data :scopes)))
            (omp-ide-manager--deserialize-scope-state scopes)
          (let ((table (make-hash-table :test 'equal)))
            (puthash "global"
                     (list :items (delq nil (mapcar #'omp-ide-manager--deserialize-item
                                                    (plist-get data :items)))
                           :view 'flat)
                     table)
            table)))
  (setq omp-ide-manager--items
        (omp-ide-manager--scope-items '(:type global)))
  (setq omp-ide-manager--layouts
        (omp-ide-manager--deserialize-layouts
         (plist-get data :layouts)))
  (setq omp-ide-manager--remote-repositories
        (omp-ide-manager--normalize-remote-repositories
         (plist-get data :remote-repositories)))
  (maphash
   (lambda (scope-key state)
     (let ((active (plist-get state :active-session-key)))
       (when (and active
                  (omp-ide-manager--session-host active)
                  (not (buffer-live-p (omp-ide-manager--session-buffer active))))
         (puthash scope-key (plist-put state :active-session-key nil)
                  omp-ide-manager--scope-state))))
   omp-ide-manager--scope-state)
  (when (and omp-ide-manager--current-session-key
             (omp-ide-manager--session-host
              omp-ide-manager--current-session-key)
             (not (buffer-live-p
                   (omp-ide-manager--session-buffer
                    omp-ide-manager--current-session-key))))
    (setq omp-ide-manager--current-session-key nil)))

(defun omp-ide-manager--load-state ()
  "Load persisted manager state when enabled.
An unreadable state file, such as one truncated by a crash during
`persist-save', only drops the saved state.  It must not abort loading
the package."
  (when omp-ide-manager-persist-state
    (omp-ide-manager--persist-register)
    (condition-case err
        (persist-load 'omp-ide-manager--persisted-state)
      (error
       (message "omp-ide: ignoring unreadable manager state: %s"
                (error-message-string err))))
    (when (and (listp omp-ide-manager--persisted-state)
               (memq (or (plist-get omp-ide-manager--persisted-state :version) 0)
                     '(1 2 3 4)))
      (omp-ide-manager--restore-state
       omp-ide-manager--persisted-state))))

(defun omp-ide-manager--save-state ()
  "Persist current manager state when enabled.
Skips the disk write when the freshly serialized state matches the
last state written, since `persist-save' still pays for a full print
and file write even when nothing changed."
  (when omp-ide-manager-persist-state
    (omp-ide-manager--persist-register)
    (let ((state (omp-ide-manager--serialize-state))
          (previous omp-ide-manager--persisted-state))
      (setq omp-ide-manager--persisted-state state)
      (unless (equal state previous)
        (persist-save 'omp-ide-manager--persisted-state)))))

(defun omp-ide-manager--initialize ()
  "Initialize manager persistence for the current Emacs session."
  (omp-ide-manager--load-state))

(defun omp-ide-manager--reset-state ()
  "Reset in-memory manager state."
  (setq omp-ide-manager--items nil)
  (setq omp-ide-manager--scope-state (make-hash-table :test 'equal))
  (setq omp-ide-manager--priority-visits (make-hash-table :test 'equal))
  (setq omp-ide-manager--uncleared-visits (make-hash-table :test 'equal))
  (setq omp-ide-manager--layouts (make-hash-table :test 'equal))
  (setq omp-ide-manager--companion-shells (make-hash-table :test 'equal))
  (setq omp-ide-manager--current-session-key nil)
  (setq omp-ide-manager--focus-kept-session-key nil)
  (setq omp-ide-manager--focus-activation-key nil)
  (setq omp-ide-manager--remote-repositories nil)
  (setq omp-ide-manager--persisted-state
        (copy-tree omp-ide-manager--empty-persisted-state)))

(defun omp-ide-manager--item-by-session-key (scope-or-session-key
                                             &optional session-key)
  "Return existing item matching SESSION-KEY within SCOPE-OR-SESSION-KEY.

When SESSION-KEY is nil, treat SCOPE-OR-SESSION-KEY as the session key and
default to the global scope for backward compatibility."
  (let ((scope (if session-key scope-or-session-key '(:type global)))
        (session-key (or session-key scope-or-session-key)))
    (cl-find-if (lambda (item)
                  (equal (omp-ide-manager-item-session-key item)
                         session-key))
                (omp-ide-manager--scope-items scope))))

(defun omp-ide-manager--all-items ()
  "Return every distinct manager item across scopes."
  (let (items)
    (maphash (lambda (_ state)
               (dolist (item (plist-get state :items))
                 (cl-pushnew item items :test #'eq)))
             omp-ide-manager--scope-state)
    (dolist (item omp-ide-manager--items)
      (cl-pushnew item items :test #'eq))
    items))

(defun omp-ide-manager--clear-manual-order ()
  "Clear stored manual order keys across every scope.
Return non-nil when any key was cleared."
  (let (cleared)
    (dolist (item (omp-ide-manager--all-items))
      (let ((key (omp-ide-manager-item-order-key item)))
        (when (and key (/= key most-positive-fixnum))
          (setf (omp-ide-manager-item-order-key item) nil)
          (setq cleared t))))
    (when cleared
      (omp-ide-manager--save-state))
    cleared))

(defun omp-ide-manager--replace-display-suffix
    (display-name old-suffix new-suffix)
  "Replace OLD-SUFFIX with NEW-SUFFIX in DISPLAY-NAME."
  (let ((pattern
         (concat "\\`\\(.*\\)"
                 (regexp-quote (format " · %s" old-suffix))
                 "\\(\\(?: \\[.*\\]\\)*\\)\\'")))
    (if (string-match pattern display-name)
        (let ((prefix (match-string 1 display-name))
              (tail (or (match-string 2 display-name) "")))
          (if new-suffix
              (format "%s · %s%s" prefix new-suffix tail)
            (format "%s%s" prefix tail)))
      (if new-suffix
          (format "%s · %s" display-name new-suffix)
        display-name))))

(defun omp-ide-manager--live-sessions ()
  "Return live Claude Code session records in stable fallback order."
  (let (sessions)
    (maphash
     (lambda (session-id _)
       (when-let* ((session (omp-ide--get-session session-id)))
         (when (process-live-p (omp-ide-session-process session))
           (push session sessions))))
     omp-ide--sessions)
    (sort sessions
          (lambda (left right)
            (let ((left-directory (omp-ide-session-directory left))
                  (right-directory (omp-ide-session-directory right)))
              (if (equal left-directory right-directory)
                  (< (omp-ide-session-order left)
                     (omp-ide-session-order right))
                (string< left-directory right-directory)))))))

(defun omp-ide-manager--live-session-keys ()
  "Return IDs for live Claude Code sessions."
  (mapcar #'omp-ide-session-id
          (omp-ide-manager--live-sessions)))

(defun omp-ide-manager--scope-sessions (scope sessions)
  "Return SESSIONS visible within SCOPE."
  (pcase (plist-get scope :type)
    ('global sessions)
    ('repo
     (cl-remove-if-not
      (lambda (session)
        (let ((root (omp-ide-manager--session-git-root session))
              (target-root (plist-get scope :git-root)))
          (if omp-ide-manager-repo-include-nested
              (and root (string-prefix-p target-root root))
            (equal root target-root))))
      sessions))
    (_ (error "Unknown manager scope: %S" scope))))

(defun omp-ide-manager--make-item (scope session)
  "Build a manager item for SESSION within SCOPE."
  (let* ((session-key (omp-ide-session-id session))
         (directory (omp-ide-session-directory session))
         (host (omp-ide-session-host session))
         (existing (omp-ide-manager--item-by-session-key scope session-key))
         (legacy
          (and (null host) (null existing)
               (cl-find-if
                (lambda (item)
                  (let ((old-key
                         (omp-ide-manager-item-session-key item)))
                    (and (null (omp-ide-manager-item-directory item))
                         (stringp old-key)
                         (file-name-absolute-p old-key)
                         (equal (file-name-as-directory
                                 (expand-file-name old-key))
                                (file-name-as-directory
                                 (expand-file-name directory))))))
                (omp-ide-manager--scope-items scope))))
         (existing (or existing legacy))
         (persisted-name
          (or (and existing
                   (omp-ide-manager-item-custom-name existing))
              (cl-loop for item in (omp-ide-manager--all-items)
                       when (and
                             (equal session-key
                                    (omp-ide-manager-item-session-key item))
                             (omp-ide-manager-item-custom-name item))
                       return (omp-ide-manager-item-custom-name item))))
         (order (omp-ide-session-order session))
         (display-name (omp-ide-manager--scope-display-name scope session))
         (group-metadata
          (or (omp-ide-manager--valid-group-metadata
               (omp-ide-session-group-metadata session) host directory)
              (and existing
                   (omp-ide-manager--valid-group-metadata
                    (omp-ide-manager-item-group-metadata existing)
                    host directory)))))
    (when (and persisted-name
               (null (omp-ide-session-custom-name session)))
      (omp-ide--set-session-custom-name session persisted-name))
    (omp-ide--set-session-group-metadata session group-metadata)
    (when legacy
      (setq omp-ide-manager--legacy-adopted-p t)
      (let ((old-key (omp-ide-manager-item-session-key legacy))
            (missing (make-symbol "missing")))
        (setf (omp-ide-manager-item-session-key legacy) session-key
              (omp-ide-manager-item-directory legacy) directory
              (omp-ide-manager-item-order legacy) order)
        (let ((layout (gethash old-key omp-ide-manager--layouts missing)))
          (unless (eq layout missing)
            (puthash session-key layout omp-ide-manager--layouts)
            (remhash old-key omp-ide-manager--layouts)))
        (when (equal (omp-ide-manager--scope-selected-session-key scope)
                     old-key)
          (omp-ide-manager--set-scope-selected-session-key scope session-key))
        (when (equal (omp-ide-manager--scope-active-session-key scope)
                     old-key)
          (omp-ide-manager--set-scope-active-session-key scope session-key))))
    (let ((custom-name (omp-ide-session-custom-name session)))
      (make-omp-ide-manager-item
       :session-key session-key
       :directory directory
       :host host
       :zmx-name (omp-ide-session-zmx-name session)
       :cli-type (omp-ide-session-cli-type session)
       :custom-name custom-name
       :order order
       :created-at (omp-ide-session-created-at session)
       :display-name (if custom-name
                         (omp-ide-manager--replace-display-suffix
                          display-name order custom-name)
                       display-name)
       :secondary-text (if host directory (abbreviate-file-name directory))
       :pinned (and existing (omp-ide-manager-item-pinned existing))
       :order-key (or (and existing
                           (omp-ide-manager-item-order-key existing))
                      most-positive-fixnum)
       :group-metadata group-metadata
       :master (omp-ide-session-master session)
       ;; With no report yet, keep the row's saved mark (FR-015).
       :master-mode (pcase (omp-ide-session-master-mode session)
                      ('on t)
                      ('off nil)
                      (_ (and existing
                              (omp-ide-manager-item-master-mode existing))))
       :live-p t))))


(defvar omp-ide-manager--local-rows-checked nil
  "Non-nil after this Emacs instance checked remembered local rows.
The first global build lists local zmx sessions once and drops rows
whose session is gone; see `omp-ide-manager--build-items'.")

(defun omp-ide-manager--drop-gone-local-rows (remembered)
  "Return REMEMBERED without local rows whose zmx session is gone.
List local zmx sessions once per Emacs instance, and save the state
after a drop.  A missing zmx or a failed list keeps every row and
reports nothing.  Remote rows are never checked here."
  (if (or omp-ide-manager--local-rows-checked
          (not (cl-find-if-not #'omp-ide-manager-item-host remembered)))
      remembered
    (setq omp-ide-manager--local-rows-checked t)
    (let* ((names (and (executable-find omp-ide-zmx-program)
                       (ignore-errors
                         (cons 'listed (omp-ide-zmx-session-names)))))
           (gone (and names
                      (cl-remove-if
                       (lambda (item)
                         (or (omp-ide-manager-item-host item)
                             (member (omp-ide-manager-item-zmx-name item)
                                     (cdr names))))
                       remembered))))
      (when gone
        (dolist (item gone)
          (remhash (omp-ide-manager-item-session-key item)
                   omp-ide-manager--layouts))
        (omp-ide-manager--set-scope-items
         '(:type global)
         (cl-remove-if (lambda (item) (memq item gone))
                       (omp-ide-manager--scope-items '(:type global))))
        (omp-ide-manager--save-state))
      (cl-remove-if (lambda (item) (memq item gone)) remembered))))

(defun omp-ide-manager--build-items (scope)
  "Merge live items with remembered zmx-backed targets in SCOPE."
  (let ((live (mapcar (lambda (session)
                        (omp-ide-manager--make-item scope session))
                      (omp-ide-manager--scope-sessions
                       scope (omp-ide-manager--live-sessions))))
        remembered)
    (when (eq (plist-get scope :type) 'global)
      (dolist (item (omp-ide-manager--scope-items scope))
        (when (and (omp-ide-manager-item-zmx-name item)
                   (not (cl-find (omp-ide-manager-item-session-key item) live
                                 :key #'omp-ide-manager-item-session-key
                                 :test #'equal)))
          (setf (omp-ide-manager-item-live-p item) nil)
          (push item remembered)))
      (setq remembered (omp-ide-manager--drop-gone-local-rows remembered)))
    (append live (nreverse remembered))))

(defun omp-ide-manager--remember-session (session)
  "Remember zmx-backed SESSION as disconnected without refresh or network requests."
  (when (omp-ide-session-zmx-name session)
    (let* ((scope '(:type global))
           (session-id (omp-ide-session-id session))
           (item (omp-ide-manager--make-item scope session)))
      (setf (omp-ide-manager-item-live-p item) nil)
      (omp-ide-manager--set-scope-items
       scope
       (cons item (cl-remove session-id (omp-ide-manager--scope-items scope)
                             :key #'omp-ide-manager-item-session-key :test #'equal)))
      (maphash
       (lambda (scope-key state)
         (when (equal session-id (plist-get state :active-session-key))
           (puthash scope-key (plist-put state :active-session-key nil)
                    omp-ide-manager--scope-state)))
       omp-ide-manager--scope-state)
      (when (equal session-id omp-ide-manager--current-session-key)
        (setq omp-ide-manager--current-session-key nil))
      (omp-ide-manager--save-state)
      item)))

(defun omp-ide-manager--sorted-items (items &optional ignore-pin-order scope view)
  "Return ordered Session ITEMS for SCOPE and VIEW.
IGNORE-PIN-ORDER bypasses pins and manual keys, not group boundaries."
  (let* ((scope (or scope '(:type global)))
         (grouped (and (eq (plist-get scope :type) 'global)
                       (eq (or view (omp-ide-manager--view scope)) 'grouped)))
         (labels (and grouped (omp-ide-manager--grouped-labels items)))
         (headings (and grouped (omp-ide-manager--group-headings items)))
         (positions (and grouped
                         (let ((table (make-hash-table :test 'equal))
                               (index 0))
                           (dolist (key (omp-ide-manager--group-order scope))
                             (unless (gethash key table)
                               (puthash key index table)
                               (setq index (1+ index))))
                           table)))
         (keys (and grouped (make-hash-table :test 'eq)))
         (base-predicate
          (pcase omp-ide-manager-sort-by
            ('name
             (lambda (left right)
               (let ((left-name
                      (or (and labels (gethash left labels))
                          (omp-ide-manager-item-display-name left)
                          (omp-ide-manager-item-session-key left)))
                     (right-name
                      (or (and labels (gethash right labels))
                          (omp-ide-manager-item-display-name right)
                          (omp-ide-manager-item-session-key right))))
                 (cond
                  ((string-version-lessp left-name right-name) t)
                  ((string-version-lessp right-name left-name) nil)
                  (t
                   (string< (omp-ide-manager-item-session-key left)
                            (omp-ide-manager-item-session-key right)))))))
            ('created-at
             (lambda (left right)
               (let ((left-created-at
                      (or (omp-ide-manager-item-created-at left) 0))
                     (right-created-at
                      (or (omp-ide-manager-item-created-at right) 0)))
                 (if (= left-created-at right-created-at)
                     (string< (omp-ide-manager-item-session-key left)
                              (omp-ide-manager-item-session-key right))
                   (< left-created-at right-created-at)))))
            (_
             (error "Unknown manager sort key: %S"
                    omp-ide-manager-sort-by))))
         (fallback-predicate
          (if omp-ide-manager-sort-reverse
              (lambda (left right)
                (funcall base-predicate right left))
            base-predicate)))
    (when grouped
      (dolist (item items)
        (puthash item (omp-ide-manager--group-key item) keys)))
    (sort (copy-sequence items)
          (lambda (left right)
            (cond
             ;; Master Session rows come before every Project group.
             ((and grouped (not (eq (omp-ide-manager-item-master left)
                                    (omp-ide-manager-item-master right))))
              (omp-ide-manager-item-master left))
             ((and grouped (not (equal (gethash left keys) (gethash right keys))))
              (omp-ide-manager--group-less-p
               (gethash left keys) (gethash right keys) headings positions))
             ;; Marked rows come first in their Project group.
             ((and grouped omp-ide-manager-master-first
                   (not (eq (omp-ide-manager--item-marked-p left)
                            (omp-ide-manager--item-marked-p right))))
              (omp-ide-manager--item-marked-p left))
             (ignore-pin-order (funcall fallback-predicate left right))
             ((and (omp-ide-manager-item-pinned left)
                   (not (omp-ide-manager-item-pinned right)))
              t)
             ((and (omp-ide-manager-item-pinned right)
                   (not (omp-ide-manager-item-pinned left)))
              nil)
             ((/= (or (omp-ide-manager-item-order-key left)
                      most-positive-fixnum)
                  (or (omp-ide-manager-item-order-key right)
                      most-positive-fixnum))
              (< (or (omp-ide-manager-item-order-key left)
                     most-positive-fixnum)
                 (or (omp-ide-manager-item-order-key right)
                     most-positive-fixnum)))
             (t
              (funcall fallback-predicate left right)))))))

(defun omp-ide-manager--displayed-items (scope &optional view)
  "Return SCOPE's Session items in sidebar order for VIEW.
With `omp-ide-manager-focused-view' on, keep only members of
the focused set.  A monitored current Session is first recorded as kept,
so it stays after a later switch or clear acknowledges it."
  (let ((current omp-ide-manager--current-session-key)
        (items (omp-ide-manager--sorted-items
                (omp-ide-manager--scope-items scope) nil scope view)))
    (when (and current
               (member omp-ide-manager--focus-activation-key (list nil current))
               (< (omp-ide-manager--session-priority current) 5))
      (setq omp-ide-manager--focus-activation-key current
            omp-ide-manager--focus-kept-session-key current))
    (if omp-ide-manager-focused-view
        (cl-remove-if-not
         (lambda (item)
           (omp-ide-manager--focus-member-p
            (omp-ide-manager-item-session-key item)))
         items)
      items)))

(defun omp-ide-manager--slot-map (items &optional sorted-p scope view)
  "Return quick slots for ITEMS, using SCOPE and VIEW unless SORTED-P."
  (let ((slots (make-hash-table :test 'equal))
        (slot 1))
    (dolist (item (if sorted-p items
                    (omp-ide-manager--sorted-items items nil scope view)))
      (when (<= slot 10)
        (puthash (omp-ide-manager-item-session-key item) slot slots)
        (setq slot (1+ slot))))
    slots))

(defun omp-ide-manager--buffer-local-value (variable buffer)
  "Return VARIABLE's value in BUFFER when VARIABLE is bound there."
  (when (buffer-live-p buffer)
    (condition-case nil
        (buffer-local-value variable buffer)
      (void-variable nil))))

(defun omp-ide-manager--session-idle-p (session-key)
  "Return non-nil when SESSION-KEY's live buffer is idle-enabled and idle."
  (when-let* ((buffer (omp-ide-manager--session-buffer session-key)))
    (and (omp-ide-manager--buffer-local-value
          'omp-ide-session-idle-enabled buffer)
         (omp-ide-manager--buffer-local-value
          'omp-ide-session-idle-p buffer))))

(defun omp-ide-manager--session-working-p (session-key)
  "Return non-nil when SESSION-KEY's live buffer has tracked activity."
  (when-let* ((buffer (omp-ide-manager--session-buffer session-key)))
    (and (omp-ide-manager--buffer-local-value
          'omp-ide-session-idle-enabled buffer)
         (omp-ide-manager--buffer-local-value
          'omp-ide-session-working-p buffer))))

(defun omp-ide-manager--session-agent-state (session-key)
  "Return the CLI-reported agent state for SESSION-KEY's live buffer, or nil."
  (when-let* ((buffer (omp-ide-manager--session-buffer session-key)))
    (omp-ide-manager--buffer-local-value 'omp-ide-session-agent-state buffer)))

(defun omp-ide-manager--session-priority (session-key)
  "Return SESSION-KEY's state rank, with lower ranks first."
  (pcase (omp-ide-manager--session-agent-state session-key)
    ('needs-input 0)
    ('failed 1)
    ('done 2)
    ('working 4)
    ('nil (cond
           ((omp-ide-manager--session-idle-p session-key) 3)
           ((omp-ide-manager--session-working-p session-key) 4)
           (t 5)))
    (_ 5)))

(defun omp-ide-manager--focus-member-p (session-key)
  "Return non-nil when SESSION-KEY belongs in the focused view.
A Session belongs when it needs the user, or when it is the current
Session and it needed the user during this activation."
  (or (< (omp-ide-manager--session-priority session-key) 5)
      (and (equal session-key omp-ide-manager--focus-kept-session-key)
           (equal session-key omp-ide-manager--current-session-key))))

(defun omp-ide-manager--note-focus-activation (session-key)
  "Record whether SESSION-KEY earns a focused-view row as it becomes current.
Callers run this before anything acknowledges SESSION-KEY, because
acknowledgment drops the status that earns the row."
  (unless (equal session-key omp-ide-manager--current-session-key)
    (setq omp-ide-manager--focus-activation-key session-key
          omp-ide-manager--focus-kept-session-key
          (and (< (omp-ide-manager--session-priority session-key) 5)
               session-key))))

(defun omp-ide-manager--marker-gutter (item)
  "Return a fixed-width marker gutter for ITEM.
A CLI-reported agent state takes precedence over terminal-output
markers, which take precedence over the pin marker."
  (let* ((session-key (omp-ide-manager-item-session-key item))
         (agent-state (omp-ide-manager--session-agent-state session-key))
         (marker (cond
                  ((eq agent-state 'needs-input) omp-ide-manager--needs-input-glyph)
                  ((eq agent-state 'done) omp-ide-manager--done-glyph)
                  ((eq agent-state 'failed) omp-ide-manager--failed-glyph)
                  ((eq agent-state 'working) omp-ide-manager--working-glyph)
                  ((and (null agent-state)
                        (omp-ide-manager--session-idle-p session-key))
                   omp-ide-manager--bell-glyph)
                  ((and (null agent-state)
                        (omp-ide-manager--session-working-p session-key))
                   omp-ide-manager--working-glyph)
                  ((omp-ide-manager-item-pinned item)
                   omp-ide-manager--pin-glyph)
                  (t "")))
         (padding (max 0 (- omp-ide-manager--marker-gutter-width
                            (string-width marker)))))
    (concat marker (make-string padding ?\s))))

(defun omp-ide-manager--row-face (scope session-key)
  "Return the face to apply to SESSION-KEY's row within SCOPE."
  (let ((agent-state (omp-ide-manager--session-agent-state session-key)))
    (cond
     ((equal session-key
             (or (omp-ide-manager--scope-active-session-key scope)
                 omp-ide-manager--current-session-key))
      'omp-ide-manager-current-session-face)
     ((memq agent-state '(needs-input failed))
      'omp-ide-manager-attention-session-face)
     ((eq agent-state 'done)
      'omp-ide-manager-done-session-face)
     ((eq agent-state 'working)
      'omp-ide-manager-working-session-face)
     ((and (null agent-state) (omp-ide-manager--session-idle-p session-key))
      'omp-ide-manager-idle-session-face)
     ((and (null agent-state) (omp-ide-manager--session-working-p session-key))
      'omp-ide-manager-working-session-face))))

(defun omp-ide-manager--session-key-for-buffer (buffer)
  "Return the session key whose live buffer is BUFFER."
  (let (match)
    (maphash
     (lambda (session-id _)
       (when (null match)
         (let* ((session (omp-ide--get-session session-id))
                (process (omp-ide-session-process session))
                (session-buffer
                 (or (omp-ide-session-buffer session)
                     (cond
                      ((bufferp process)
                       (and (buffer-live-p process) process))
                      ((processp process)
                       (process-buffer process))))))
           (when (eq buffer session-buffer)
             (setq match (omp-ide-session-id session))))))
     omp-ide--sessions)
    match))

(defun omp-ide-manager--visible-layout-session-key (&optional frame)
  "Return the visible session key that best matches FRAME's restored layout."
  (let* ((frame (or frame (selected-frame)))
         (selected (selected-window))
         (windows (window-list frame 'no-minibuf))
         (ordered (if (memq selected windows)
                      (cons selected (delq selected windows))
                    windows))
         session-key)
    (while (and ordered (null session-key))
      (let* ((window (pop ordered))
             (buffer (window-buffer window)))
        (unless (omp-ide-manager--manager-buffer-p buffer)
          (setq session-key
                (omp-ide-manager--session-key-for-buffer buffer)))))
    session-key))

(defun omp-ide-manager--visible-window (&optional scope)
  "Return the live manager window for SCOPE when the sidebar is visible."
  (omp-ide-manager--sidebar-window scope))

(defun omp-ide-manager--refresh-on-idle-transition (&rest _args)
  "Refresh visible manager sidebars after an idle state transition."
  (omp-ide-manager--refresh-sidebar-state))

(defun omp-ide-manager--window-change-session-key ()
  "Return the Session key a window change makes current, or nil.
This is the visible layout Session while a manager window is visible."
  (and (cl-some (lambda (window)
                  (omp-ide-manager--manager-buffer-p (window-buffer window)))
                (window-list nil 'no-minibuf))
       (omp-ide-manager--visible-layout-session-key)))

(defun omp-ide-manager--note-focus-on-window-change ()
  "Record focused-view membership for the Session a window change activates.
This runs before the idle visibility handler clears that Session."
  (unless omp-ide-manager--in-window-config-refresh
    (when-let* ((session-key (omp-ide-manager--window-change-session-key)))
      (omp-ide-manager--note-focus-activation session-key))))

(defun omp-ide-manager--refresh-on-window-configuration-change ()
  "Reassert visible manager sidebars after window configuration changes."
  (unless omp-ide-manager--in-window-config-refresh
    (let* ((selected-window (selected-window))
           (selected-buffer (and (window-live-p selected-window)
                                 (window-buffer selected-window)))
           (selected-scope (and (omp-ide-manager--manager-buffer-p
                                 selected-buffer)
                                (omp-ide-manager--scope-from-buffer
                                 selected-buffer)))
           (layout-session-key
            (omp-ide-manager--window-change-session-key))
           (layout-session-changed
            (and layout-session-key
                 (not (equal layout-session-key
                             omp-ide-manager--current-session-key))))
           (omp-ide-manager--in-window-config-refresh t))
      (when layout-session-changed
        (setq omp-ide-manager--current-session-key layout-session-key))
      (omp-ide-manager--reassert-visible-sidebar-state)
      (when layout-session-changed
        (omp-ide-manager--set-scope-active-session-key
         '(:type global)
         layout-session-key)
        (omp-ide-manager--save-state)
        (omp-ide-manager--refresh-sidebar-state nil nil))
      (when selected-scope
        (when-let* ((sidebar-window
                     (omp-ide-manager--sidebar-window selected-scope)))
          (select-window sidebar-window))))))

(defvar omp-ide-manager--focused-window nil
  "Window the last command finished in.
`post-command-hook' compares it with the window of the next command,
which is how entering the sidebar becomes visible.")

(defun omp-ide-manager--park-cursor-on-current-session (window)
  "Park WINDOW's cursor on the Session the sidebar highlights.
The active Session carries the highlight, so the cursor and the highlight
agree.  Yield in turn to the Session a visible window displays and to the
Session the frame last used when a candidate holds no row, so an exited
Session does not block the move."
  (let* ((frame (window-frame window))
         (buffer (window-buffer window))
         (scope (omp-ide-manager--scope-from-buffer buffer))
         (candidates
          (list (omp-ide-manager--scope-active-session-key scope)
                (omp-ide-manager--visible-layout-session-key frame)
                omp-ide-manager--current-session-key)))
    (with-current-buffer buffer
      (catch 'parked
        (dolist (session-key candidates)
          (when (and session-key
                     (omp-ide-manager--move-point-to-session-key
                      session-key))
            (set-window-point window (point))
            (throw 'parked (point))))))))

(defun omp-ide-manager--park-sidebar-cursors ()
  "Park every visible manager cursor on its active Session.
A layout snapshot must not record another Session's row as a sidebar
cursor, so capture parks the cursors before it reads the window state."
  (dolist (buffer (omp-ide-manager--manager-buffers))
    (dolist (window (get-buffer-window-list buffer nil t))
      (omp-ide-manager--park-cursor-on-current-session window))))

(defun omp-ide-manager--park-cursor-on-focus-entry ()
  "Park the sidebar cursor on the active Session when focus enters it.
Run from `post-command-hook'.  Focus marks the Session in use, so a
sidebar visit must not resume on the row an earlier visit left behind.

A minibuffer window is not an entry.  A command that prompts the user
selects it and then returns, so counting it would re-park the cursor and
pull it off the row the user chose."
  (let ((window (selected-window)))
    (unless (or (window-minibuffer-p window)
                (eq window omp-ide-manager--focused-window))
      (setq omp-ide-manager--focused-window window)
      (when (and (window-live-p window)
                 (omp-ide-manager--valid-sidebar-window-p window))
        (omp-ide-manager--park-cursor-on-current-session window)))))

(defun omp-ide-manager--session-status-snapshot ()
  "Return the current buffer's manager-visible idle/working status."
  (list (bound-and-true-p omp-ide-session-idle-enabled)
        (bound-and-true-p omp-ide-session-idle-p)
        (bound-and-true-p omp-ide-session-working-p)
        (bound-and-true-p omp-ide-session-agent-state)))

(defun omp-ide-manager--refresh-after-session-status-change (orig-fn &rest args)
  "Refresh the sidebar when ORIG-FN changes manager-visible session status."
  (let ((before (omp-ide-manager--session-status-snapshot)))
    (prog1 (apply orig-fn args)
      (let* ((after (omp-ide-manager--session-status-snapshot))
             (before-idle (and (nth 0 before) (nth 1 before) (null (nth 3 before))))
             (after-idle (and (nth 0 after) (nth 1 after) (null (nth 3 after)))))
        (when (or (not (eq (nth 3 before) (nth 3 after)))
                  (not (eq before-idle after-idle)))
          (when-let* ((key (omp-ide-manager--session-key-for-buffer
                            (current-buffer))))
            (dolist (passes (list omp-ide-manager--priority-visits
                                  omp-ide-manager--uncleared-visits))
              (maphash
               (lambda (_scope record)
                 (let ((visited (plist-get record :visited)))
                   (when (and visited (gethash key visited))
                     (puthash key
                              (if (or after-idle
                                      (memq (nth 3 after) '(needs-input failed done)))
                                  'attention
                                t)
                              visited))))
               passes))))
        (unless (equal before after)
          (omp-ide-manager--refresh-on-idle-transition))))))

(defun omp-ide-manager--refresh-after-idle-timer (orig-fn buffer &rest args)
  "Track idle transitions from ORIG-FN in BUFFER with ARGS."
  (if (buffer-live-p buffer)
      (with-current-buffer buffer
        (apply #'omp-ide-manager--refresh-after-session-status-change
               orig-fn buffer args))
    (apply orig-fn buffer args)))

(defun omp-ide-manager--install-idle-refresh-hooks ()
  "Refresh the manager sidebar when session idle state changes."
  (unless (advice-member-p #'omp-ide-manager--refresh-after-idle-timer
                           'omp-ide-session-idle--fire-timer)
    (advice-add 'omp-ide-session-idle--fire-timer
                :around #'omp-ide-manager--refresh-after-idle-timer))
  (unless (memq #'omp-ide-manager--refresh-on-idle-transition
                omp-ide-session-idle-hook)
    (add-hook 'omp-ide-session-idle-hook
              #'omp-ide-manager--refresh-on-idle-transition))
  (unless (memq #'omp-ide-manager--refresh-on-idle-transition
                omp-ide-session-working-hook)
    (add-hook 'omp-ide-session-working-hook
              #'omp-ide-manager--refresh-on-idle-transition))
  (when (advice-member-p #'omp-ide-manager--refresh-on-idle-transition
                         'omp-ide-session-idle-reset-timer)
    (advice-remove 'omp-ide-session-idle-reset-timer
                   #'omp-ide-manager--refresh-on-idle-transition))
  (when (advice-member-p #'omp-ide-manager--refresh-on-idle-transition
                         'omp-ide-session-idle-disable)
    (advice-remove 'omp-ide-session-idle-disable
                   #'omp-ide-manager--refresh-on-idle-transition))
  (when (advice-member-p #'omp-ide-manager--refresh-on-idle-transition
                         'omp-ide-session-idle-clear-state)
    (advice-remove 'omp-ide-session-idle-clear-state
                   #'omp-ide-manager--refresh-on-idle-transition))
  (unless (advice-member-p #'omp-ide-manager--refresh-after-session-status-change
                           'omp-ide-session-idle-reset-timer)
    (advice-add 'omp-ide-session-idle-reset-timer
                :around #'omp-ide-manager--refresh-after-session-status-change))
  (unless (advice-member-p #'omp-ide-manager--refresh-after-session-status-change
                           'omp-ide-session-idle-disable)
    (advice-add 'omp-ide-session-idle-disable
                :around #'omp-ide-manager--refresh-after-session-status-change))
  (unless (advice-member-p #'omp-ide-manager--refresh-after-session-status-change
                           'omp-ide-session-idle-clear-state)
    (advice-add 'omp-ide-session-idle-clear-state
                :around #'omp-ide-manager--refresh-after-session-status-change))
  (unless (advice-member-p #'omp-ide-manager--refresh-after-session-status-change
                           'omp-ide-session-idle-set-agent-state)
    (advice-add 'omp-ide-session-idle-set-agent-state
                :around #'omp-ide-manager--refresh-after-session-status-change))
  (when (advice-member-p #'omp-ide-manager--refresh-after-session-status-change
                         'omp-ide-session-idle-record-activity)
    (advice-remove 'omp-ide-session-idle-record-activity
                   #'omp-ide-manager--refresh-after-session-status-change)))

(defun omp-ide-manager--install-window-config-refresh-hook ()
  "Install a hook that keeps visible manager windows behaving like sidebars.
Also install the focused-view capture at depth -90.  The idle module
loads later and puts its visibility handler first at depth 0.  That
handler acknowledges the Session a window change shows, so the capture
must run before it."
  (unless (memq #'omp-ide-manager--refresh-on-window-configuration-change
                window-configuration-change-hook)
    (add-hook 'window-configuration-change-hook
              #'omp-ide-manager--refresh-on-window-configuration-change))
  (unless (memq #'omp-ide-manager--note-focus-on-window-change
                window-configuration-change-hook)
    (add-hook 'window-configuration-change-hook
              #'omp-ide-manager--note-focus-on-window-change -90))
  (unless (memq #'omp-ide-manager--park-cursor-on-focus-entry
                post-command-hook)
    (add-hook 'post-command-hook
              #'omp-ide-manager--park-cursor-on-focus-entry)))

(with-eval-after-load 'omp-ide-session-idle
  (omp-ide-manager--install-idle-refresh-hooks))

(omp-ide-manager--install-window-config-refresh-hook)

(defun omp-ide-manager-refresh-items (&optional scope state-loaded-p)
  "Refresh manager items for SCOPE from the live session registry.
When STATE-LOADED-P is non-nil, do not reload persisted state."
  (let* ((scope (or scope (omp-ide-manager--scope-for-command)))
         (omp-ide-manager--legacy-adopted-p nil)
         (items nil))
    (unless state-loaded-p
      (omp-ide-manager--load-state))
    (setq items (omp-ide-manager--build-items scope))
    (when (eq (plist-get scope :type) 'global)
      (omp-ide-manager--refresh-local-group-metadata items))
    (cl-mapc (lambda (item display-name)
               (setf (omp-ide-manager-item-display-name item)
                     display-name))
             items
             (omp-ide-manager--disambiguate-display-names items))
    (omp-ide-manager--set-scope-items scope items)
    (when omp-ide-manager--legacy-adopted-p
      (omp-ide-manager--save-state))
    items))

(defun omp-ide-manager--get-buffer (&optional scope)
  "Return the manager buffer for SCOPE."
  (let* ((scope (or scope '(:type global)))
         (buffer (get-buffer-create
                  (omp-ide-manager--buffer-name-for-scope scope))))
    (with-current-buffer buffer
      (unless (derived-mode-p 'omp-ide-manager-mode)
        (omp-ide-manager-mode))
      (setq-local omp-ide-manager--scope scope))
    buffer))

(defun omp-ide-manager--item-at-point ()
  "Return manager item referenced by point."
  (when-let* ((session-key (get-text-property (point) 'omp-ide-manager-session-key)))
    (omp-ide-manager--item-by-session-key
     (omp-ide-manager--scope-for-command)
     session-key)))

(defun omp-ide-manager-copy-path-at-point ()
  "Copy the directory of the row at point to the kill ring."
  (interactive)
  (let* ((item (or (omp-ide-manager--item-at-point)
                   (user-error "No session row at point")))
         (path (or (omp-ide-manager-item-directory item)
                   (user-error "Row has no directory"))))
    (kill-new path)
    (message "Copied path: %s" path)))

(defun omp-ide-manager-copy-zmx-name-at-point ()
  "Copy the zmx name of the row at point to the kill ring."
  (interactive)
  (let* ((item (or (omp-ide-manager--item-at-point)
                   (user-error "No session row at point")))
         (zmx-name (or (omp-ide-manager-item-zmx-name item)
                       (user-error "Session is not zmx-backed"))))
    (kill-new zmx-name)
    (message "Copied zmx name: %s" zmx-name)))

(defun omp-ide-manager-copy-branch-at-point ()
  "Copy the full branch name of the row at point to the kill ring.
The name keeps any prefix that `omp-ide-manager-hide-branch-prefix'
hides in the row label."
  (interactive)
  (let* ((item (or (omp-ide-manager--item-at-point)
                   (user-error "No session row at point")))
         (branch (or (plist-get (omp-ide-manager-item-group-metadata item)
                                :branch)
                     (user-error "Row has no branch"))))
    (kill-new branch)
    (message "Copied branch: %s" branch)))

(defun omp-ide-manager--show-point-path ()
  "Show the current row's full path in the echo area.
This mirrors mouse hover text for keyboard navigation in the manager."
  (when (eq (current-buffer) (window-buffer (selected-window)))
    (when-let* ((session-key (get-text-property (point)
                                                'omp-ide-manager-session-key)))
      (omp-ide-manager--set-scope-selected-session-key
       (omp-ide-manager--scope-from-buffer (current-buffer))
       session-key))
    (let ((path (get-text-property (point) 'help-echo)))
      (unless (equal path omp-ide-manager--last-point-path)
        (setq omp-ide-manager--last-point-path path)
        (if path
            (message "%s" path)
          (message ""))))))

(defun omp-ide-manager--visible-session-keys (scope)
  "Return visible session keys for SCOPE in sidebar order."
  (mapcar #'omp-ide-manager-item-session-key
          (omp-ide-manager--displayed-items scope)))

(defun omp-ide-manager--item-visible-name (item &optional grouped-label)
  "Return ITEM's visible name, optionally GROUPED-LABEL, with disconnected status."
  (let ((name (or grouped-label
                  (omp-ide-manager-item-display-name item))))
    (concat
     (if (or omp-ide-manager-show-session-order
             (omp-ide-manager-item-custom-name item))
         name
       (omp-ide-manager--replace-display-suffix
        name
        (format "%s" (omp-ide-manager-item-order item))
        nil))
     (when (and (omp-ide-manager-item-zmx-name item)
                (not (omp-ide-manager-item-live-p item)))
       " [disconnected]"))))

(defun omp-ide-manager--pin-order-item-names (items &optional view)
  "Return ordered (SESSION-KEY . NAME) rows for ITEMS in VIEW."
  (let* ((labels (and (eq view 'grouped)
                      (omp-ide-manager--grouped-labels items)))
         (bases (mapcar (lambda (item)
                          (omp-ide-manager--item-visible-name
                           item (and labels (gethash item labels))))
                        items))
         (counts (make-hash-table :test 'equal)))
    (dolist (base bases)
      (puthash base (1+ (gethash base counts 0)) counts))
    (cl-loop
     for item in items
     for base in bases
     for session-key = (omp-ide-manager-item-session-key item)
     for title = (and (not labels) omp-ide-manager-pin-order-show-titles
                      (> (gethash base counts) 1)
                      (omp-ide-manager--item-title item))
     collect
     (cons session-key
           (if title (concat base " - " title) base)))))

(defconst omp-ide-manager--title-space-regexp
  "[ \t\f\r\n\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]+"
  "Whitespace a terminal title can carry, including non-ASCII spaces.
`string-trim' handles only space, tab, newline, and carriage return, so a
title of one no-break space would otherwise read as text.")

(defconst omp-ide-manager--title-prefix-regexp
  "\\`\\(?:\\(?:π◆\\|[>*π✳✻⠀-⣿]\\) +\\)*\\(?:\\(?:π◆\\|[>*π✳✻⠀-⣿]\\)\\'\\)?"
  "Leading agent status glyphs a terminal title carries before its text.
A CLI prefixes its title with a glyph for itself and one for its state,
for example \"π > \" when waiting and \"π ⠋ \" when working.  Each glyph
is one character followed by a space, so the text after the last such
pair is the title the user wrote.  The omp master-mode brand \"π◆\" is
the one two-character glyph.  A glyph with no text after it is a
prefix too, so a title of glyphs alone leaves nothing.

The set holds only glyphs a CLI uses as status chrome: the Pi and Claude
marks, the ASCII prompt and busy marks, and the braille block every
spinner draws from.  Any other leading character is text the user wrote,
so a title like \"日本語 work\" or \"• Fix parser\" keeps its first word.")

(defun omp-ide-manager--item-title (item)
  "Return ITEM's Session title as one line, or nil when it has none.
Flattens every whitespace run to a single space so the title never
breaks a manager row, and drops the leading agent status glyphs
described by `omp-ide-manager--title-prefix-regexp'.  Returns
nil for a missing Session, a nil title, and a title that carries no text
of its own."
  (when-let* ((session (omp-ide-manager--session-record
                        (omp-ide-manager-item-session-key item)))
              (title (omp-ide-session-title session))
              ((stringp title))
              (flat (string-trim
                     (replace-regexp-in-string
                      omp-ide-manager--title-space-regexp " " title)))
              (text (string-trim
                     (replace-regexp-in-string
                      omp-ide-manager--title-prefix-regexp "" flat)))
              ((not (string-empty-p text))))
    text))

(defun omp-ide-manager--pin-order-capture (items)
  "Capture opening labels and grouping for the displayed ITEMS."
  (setq omp-ide-manager--pin-order-snapshot
        (omp-ide-manager--pin-order-item-names
         items omp-ide-manager--pin-order-view)
        omp-ide-manager--pin-order-grouping nil
        omp-ide-manager--pin-order-marked
        (mapcar #'omp-ide-manager-item-session-key
                (cl-remove-if-not #'omp-ide-manager--item-marked-p items)))
  (when (eq omp-ide-manager--pin-order-view 'grouped)
    (let ((groups (make-hash-table :test 'equal))
          (names (omp-ide-manager--group-headings items))
          headings previous-group)
      (dolist (item items)
        (let* ((key (omp-ide-manager--group-key item))
               (host (omp-ide-manager-item-host item))
               (heading (gethash key names)))
          (puthash (omp-ide-manager-item-session-key item) key groups)
          (unless (equal key previous-group)
            (push (if (equal key '(master))
                      (list key "Master" nil nil)
                    (list key
                          (if host (format "[%s]\n  %s" host (car heading)) (car heading))
                          (omp-ide-manager--echo-path (cdr heading) host)
                          host))
                  headings)
            (setq previous-group key))))
      (setq omp-ide-manager--pin-order-grouping
            (list :groups groups :headings (nreverse headings)
                  :flat-order
                  (mapcar #'omp-ide-manager-item-session-key
                          (omp-ide-manager--sorted-items
                           items nil omp-ide-manager--pin-order-scope 'flat)))))))

(defun omp-ide-manager--pin-order-number (index)
  "Return the row number for INDEX, aligned like a manager sidebar row."
  (format "%5d." index))

(defun omp-ide-manager--render-pin-order-editor (snapshot)
  "Render ordered SNAPSHOT rows with captured project headings.
A marked row keeps its `N.' text, so the row parsers do not change; the
dot only displays as the master glyph."
  (let ((inhibit-read-only t)
        (groups (plist-get omp-ide-manager--pin-order-grouping :groups))
        (headings (plist-get omp-ide-manager--pin-order-grouping :headings)))
    (erase-buffer)
    (cl-loop for (session-key . name) in snapshot
             for index from 1
             for group = (and groups (gethash session-key groups))
             do
             (when (and headings (equal (caar headings) group))
               (let ((heading (pop headings))
                     (start (point)))
                 (omp-ide-manager--insert-group-heading
                  (nth 1 heading) (nth 2 heading) (car heading))
                 (when-let* ((host (nth 3 heading))
                             (face 'omp-ide-manager-host-face))
                   (add-text-properties
                    start (+ start (length host) 2)
                    (list 'face face 'font-lock-face face)))))
             (insert (omp-ide-manager--pin-order-number index) " ")
             (let ((name-start (point))
                   (marked (member session-key omp-ide-manager--pin-order-marked)))
               (when marked
                 (put-text-property
                  (- name-start 2) (1- name-start) 'display
                  (propertize "◆" 'face 'omp-ide-manager-master-face)))
               (insert name)
               (add-text-properties
                name-start (point)
                (append
                 (list 'omp-ide-manager-session-key session-key
                       'rear-nonsticky '(omp-ide-manager-session-key))
                 (when marked
                   (list 'face 'omp-ide-manager-master-face
                         'font-lock-face 'omp-ide-manager-master-face)))))
             (insert "\n"))
    (goto-char (or (text-property-not-all
                    (point-min) (point-max) 'omp-ide-manager-session-key nil)
                   (point-min)))
    (back-to-indentation)))

(defun omp-ide-manager--pin-order-resync ()
  "Rebuild the order editor with current sorting and its captured view."
  (let* ((scope omp-ide-manager--pin-order-scope)
         (items (omp-ide-manager--sorted-items
                 (omp-ide-manager-refresh-items scope) t scope
                 omp-ide-manager--pin-order-view)))
    (unless items
      (user-error "No Sessions in the selected manager scope"))
    (omp-ide-manager--pin-order-capture items)
    (omp-ide-manager--render-pin-order-editor
     omp-ide-manager--pin-order-snapshot)
    (message "The editor reloaded rows and replaced unsaved edits.")))

(defun omp-ide-manager--pin-order-renumber ()
  "Renumber Session rows without changing headings or empty lines."
  (save-excursion
    (goto-char (point-min))
    (let ((index 1))
      (while (< (point) (point-max))
        (unless (or (looking-at-p "^$")
                    (get-text-property (point) 'omp-ide-manager-group-heading))
          (unless (looking-at "\\( *[0-9]+\\)\\.")
            (user-error "Cannot renumber malformed row %d" index))
          ;; Replace only the digits, so a marked dot keeps its glyph.
          (replace-match (substring (omp-ide-manager--pin-order-number index) 0 -1)
                         t t nil 1)
          (setq index (1+ index)))
        (forward-line 1)))))

(defun omp-ide-manager--pin-order-row-key ()
  "Return the hidden Session ID on the current numbered editor row."
  (save-excursion
    (beginning-of-line)
    (when (looking-at " *[0-9]+\\. ")
      (get-text-property (match-end 0) 'omp-ide-manager-session-key))))

(defun omp-ide-manager--pin-order-move-row (direction)
  "Move the current Session row in DIRECTION within its opening group.
With `omp-ide-manager-master-first', a grouped row also stays
on its side of the marked rows."
  (let* ((key (omp-ide-manager--pin-order-row-key))
         (current-start (line-beginning-position))
         (current-end (line-beginning-position 2))
         (groups (plist-get omp-ide-manager--pin-order-grouping :groups))
         (neighbor-start
          (save-excursion
            (while (and (zerop (forward-line direction))
                        (looking-at-p "^$")))
            (point)))
         (neighbor-key (save-excursion
                         (goto-char neighbor-start)
                         (omp-ide-manager--pin-order-row-key))))
    (when (and key neighbor-key (/= neighbor-start current-start)
               (or (null groups)
                   (and (equal (gethash key groups) (gethash neighbor-key groups))
                        (or (not omp-ide-manager-master-first)
                            (eq (not (member key omp-ide-manager--pin-order-marked))
                                (not (member neighbor-key
                                             omp-ide-manager--pin-order-marked)))))))
      (let ((neighbor-end (save-excursion
                            (goto-char neighbor-start)
                            (line-beginning-position 2)))
            (marker (copy-marker current-start)))
        (unwind-protect
            (progn
              (atomic-change-group
                (transpose-regions current-start current-end neighbor-start neighbor-end)
                (omp-ide-manager--pin-order-renumber))
              (goto-char marker)
              (beginning-of-line))
          (set-marker marker nil))))))

(defun omp-ide-manager-pin-order-move-up ()
  "Move the current pin-order row up."
  (interactive)
  (omp-ide-manager--pin-order-move-row -1))

(defun omp-ide-manager-pin-order-move-down ()
  "Move the current pin-order row down."
  (interactive)
  (omp-ide-manager--pin-order-move-row 1))

(defun omp-ide-manager--pin-order-block-starts ()
  "Return group heading start positions in buffer order.
A remote heading spans a host line and a project line but starts one block."
  (save-excursion
    (goto-char (point-min))
    (let (starts)
      (while (< (point) (point-max))
        (when-let* ((identity (get-text-property
                               (point) 'omp-ide-manager-group-heading))
                    ((or (bobp)
                         (not (equal identity
                                     (get-text-property
                                      (1- (point))
                                      'omp-ide-manager-group-heading))))))
          (push (point) starts))
        (forward-line 1))
      (nreverse starts))))

(defun omp-ide-manager--pin-order-move-group (direction)
  "Move the group block at point in DIRECTION."
  (let ((headings (plist-get omp-ide-manager--pin-order-grouping :headings)))
    (unless headings
      (user-error "The flat order editor has no project groups"))
    (let* ((starts (omp-ide-manager--pin-order-block-starts))
           (line (line-beginning-position))
           (index (cl-position-if (lambda (start) (<= start line)) starts :from-end t))
           (target (and index (+ index direction))))
      (when (and index target (>= target 0) (< target (length starts)))
        (let* ((low (min index target))
               (first-start (nth low starts))
               (middle (nth (1+ low) starts))
               (end (or (nth (+ low 2) starts) (point-max)))
               (marker (copy-marker (point))))
          (unwind-protect
              (progn
                (atomic-change-group
                  (transpose-regions first-start middle middle end)
                  (omp-ide-manager--pin-order-renumber))
                (goto-char marker)
                (beginning-of-line))
            (set-marker marker nil)))))))

(defun omp-ide-manager-pin-order-move-group-up ()
  "Move the current group block up."
  (interactive)
  (omp-ide-manager--pin-order-move-group -1))

(defun omp-ide-manager-pin-order-move-group-down ()
  "Move the current group block down."
  (interactive)
  (omp-ide-manager--pin-order-move-group 1))

(defun omp-ide-manager--validate-pin-order-editor ()
  "Validate all editor rows and return their ordered Session IDs."
  (let* ((snapshot omp-ide-manager--pin-order-snapshot)
         (groups (plist-get omp-ide-manager--pin-order-grouping :groups))
         (headings (plist-get omp-ide-manager--pin-order-grouping :headings))
         (opening (make-hash-table :test 'equal))
         (seen (make-hash-table :test 'equal))
         (row-number 0)
         current-group unmarked-seen keys)
    (dolist (row snapshot)
      (puthash (car row) row opening))
    (save-excursion
      (goto-char (point-min))
      (while (< (point) (point-max))
        (cond
         ((looking-at-p "^$"))
         ((and groups (get-text-property (point) 'omp-ide-manager-group-heading))
          (let* ((identity (get-text-property (point) 'omp-ide-manager-group-heading))
                 (heading (assoc identity headings))
                 (end (and heading (+ (point) (length (nth 1 heading))))))
            (unless (and heading
                         (<= end (point-max))
                         (memq (char-after end) '(?\n nil))
                         (equal (buffer-substring-no-properties (point) end) (nth 1 heading))
                         (not (text-property-not-all
                               (point) end 'omp-ide-manager-group-heading identity))
                         (not (text-property-not-all
                               (point) end 'omp-ide-manager-session-key nil)))
              (user-error "A project heading changed or appears more than once"))
            ;; Skip the project line of a two-line remote heading.
            (goto-char end)
            (setq headings (remove heading headings)
                  current-group identity
                  unmarked-seen nil)))
         (t
          (cl-incf row-number)
          (unless (looking-at " *[0-9]+\\. \\(.+\\)$")
            (user-error "Malformed row %d" row-number))
          (let* ((name (match-string-no-properties 1))
                 (name-start (match-beginning 1))
                 (name-end (match-end 1))
                 (session-key (get-text-property name-start 'omp-ide-manager-session-key))
                 (snapshot-row (and session-key (gethash session-key opening))))
            (unless (and session-key
                         (equal (next-single-property-change
                                 name-start 'omp-ide-manager-session-key nil name-end)
                                name-end)
                         (equal (get-text-property
                                 (1- name-end) 'omp-ide-manager-session-key)
                                session-key))
              (user-error "Row %d has no complete Session identity" row-number))
            (unless snapshot-row
              (user-error "Row %d has a foreign Session identity" row-number))
            (when (gethash session-key seen)
              (user-error "A Session appears more than once"))
            (unless (equal name (cdr snapshot-row))
              (user-error "Row %d has a changed Session name" row-number))
            (when (and groups (not (equal (gethash session-key groups) current-group)))
              (user-error "A Session moved to another project group"))
            (if (not (member session-key omp-ide-manager--pin-order-marked))
                (setq unmarked-seen t)
              (when (and groups omp-ide-manager-master-first unmarked-seen)
                (user-error "A marked Session moved below another row of its group")))
            (puthash session-key t seen)
            (push session-key keys))))
        (forward-line 1)))
    (when headings
      (user-error "A project heading is missing"))
    (dolist (row snapshot)
      (unless (gethash (car row) seen)
        (user-error "A snapshot Session is missing")))
    (if groups
        (let ((current (make-hash-table :test 'equal)))
          (dolist (item (omp-ide-manager--scope-items
                         omp-ide-manager--pin-order-scope))
            (puthash (omp-ide-manager-item-session-key item)
                     (omp-ide-manager--group-key item) current))
          (dolist (row snapshot)
            (unless (gethash (car row) current)
              (user-error "A Session vanished. Reopen the order editor"))
            (unless (equal (gethash (car row) groups) (gethash (car row) current))
              (user-error "A project group changed. Reopen the order editor"))))
      (let ((live-visible-keys
             (mapcar #'omp-ide-session-id
                     (omp-ide-manager--scope-sessions
                      omp-ide-manager--pin-order-scope
                      (omp-ide-manager--live-sessions)))))
        (dolist (row snapshot)
          (unless (member (car row) live-visible-keys)
            (user-error "A snapshot Session is no longer live in this scope")))))
    (nreverse keys)))

(defun omp-ide-manager-pin-order-apply ()
  "Validate and apply the complete Session order, then clear scope pins."
  (interactive)
  (let* ((scope omp-ide-manager--pin-order-scope)
         (grouping omp-ide-manager--pin-order-grouping)
         (session-keys (omp-ide-manager--validate-pin-order-editor)))
    (unless grouping
      (omp-ide-manager-refresh-items scope))
    (when grouping
      (let ((groups (plist-get grouping :groups))
            sequence)
        (dolist (key session-keys)
          (cl-pushnew (gethash key groups) sequence :test #'equal))
        (omp-ide-manager--store-group-order scope (nreverse sequence)))
      (setq session-keys
            (omp-ide-manager--merge-group-order
             (plist-get grouping :flat-order) session-keys (plist-get grouping :groups))))
    (let ((by-key (make-hash-table :test 'equal)))
      (dolist (item (omp-ide-manager--scope-items scope))
        (puthash (omp-ide-manager-item-session-key item) item by-key))
      (unless (cl-every (lambda (key) (gethash key by-key)) session-keys)
        (user-error "A snapshot Session vanished before apply"))
      (dolist (item (omp-ide-manager--scope-items scope))
        (setf (omp-ide-manager-item-pinned item) nil))
      (cl-loop for key in session-keys
               for order-key from 1
               do (setf (omp-ide-manager-item-order-key (gethash key by-key)) order-key))
      (omp-ide-manager--save-state)
      (omp-ide-manager--render scope)
      (set-buffer-modified-p nil)
      (omp-ide-manager--close-pin-order-editor)
      (message "The manager saved the Session order and cleared all pins."))))

(defun omp-ide-manager-pin-order-cancel ()
  "Discard pin-order edits and close the editor."
  (interactive)
  (set-buffer-modified-p nil)
  (omp-ide-manager--close-pin-order-editor))

(defun omp-ide-manager--close-pin-order-editor ()
  "Close the current pin-order editor and restore its content buffer."
  (let ((editor (current-buffer))
        (return-window omp-ide-manager--pin-order-return-window)
        (return-buffer omp-ide-manager--pin-order-return-buffer))
    (when (and (window-live-p return-window)
               (buffer-live-p return-buffer))
      (set-window-buffer return-window return-buffer)
      (select-window return-window))
    (kill-buffer editor)))

;;;###autoload
(defun omp-ide-manager-edit-pin-order ()
  "Edit the complete Session order using the selected manager scope and view."
  (interactive)
  (let* ((scope (omp-ide-manager--scope-for-command))
         (view (omp-ide-manager--view scope))
         (items (omp-ide-manager-refresh-items scope))
         (items (omp-ide-manager--sorted-items items nil scope view)))
    (unless items
      (user-error "No Sessions in the selected manager scope"))
    (let* ((window (omp-ide-manager--content-window))
           (return-buffer (window-buffer window))
           (editor (generate-new-buffer "*claude-code-manager-pin-order*")))
      (with-current-buffer editor
        (omp-ide-manager-pin-order-mode)
        (setq-local omp-ide-manager--pin-order-scope scope
                    omp-ide-manager--pin-order-view view
                    omp-ide-manager--pin-order-return-window window
                    omp-ide-manager--pin-order-return-buffer return-buffer)
        (omp-ide-manager--pin-order-capture items)
        (omp-ide-manager--render-pin-order-editor
         omp-ide-manager--pin-order-snapshot))
      (set-window-buffer window editor)
      (select-window window)
      (message
       "C-c C-c applies. C-c C-k cancels. M-p/M-k move rows. M-P/M-K move groups."))))

(defun omp-ide-manager--row-letters (row)
  "Return the letter label for ROW past the ten quick slots.
Row 11 is \"A\", 36 is \"Z\", 37 is \"AA\", and 712 is \"ZZ\".  Later rows
get nil.  A letter label names a row only: no hotkey reaches it."
  (let ((n (- row 11)))
    (cond ((< n 26) (string (+ ?A n)))
          ((< (setq n (- n 26)) 676) (string (+ ?A (/ n 26)) (+ ?A (% n 26)))))))

(defun omp-ide-manager--item-marked-p (item)
  "Return non-nil when ITEM's row shows the master mark.
The Master Session and a Session in omp master mode both dispatch work."
  (or (omp-ide-manager-item-master item)
      (omp-ide-manager-item-master-mode item)))

(defun omp-ide-manager--insert-item (scope item slot &optional grouped-label)
  "Insert ITEM with SLOT in SCOPE, optionally using GROUPED-LABEL.
Reserve one active-marker cell and two status-marker cells before SLOT."
  (let* ((start (point))
         (session-key (omp-ide-manager-item-session-key item))
         (current-p
          (equal session-key
                 (or (omp-ide-manager--scope-active-session-key scope)
                     omp-ide-manager--current-session-key)))
         (title (and omp-ide-manager-show-session-titles
                     (omp-ide-manager--item-title item)))
         (marked (omp-ide-manager--item-marked-p item))
         mark-start name-from name-end)
    (insert (if current-p
                (propertize
                 "▌" 'display
                 (propertize "▌" 'face
                             'omp-ide-manager-current-marker-face))
              " "))
    (insert (omp-ide-manager--marker-gutter item))
    (insert (propertize " " 'display '(space :align-to 3)))
    ;; The master mark takes the separator cell after the label, so no
    ;; column moves.
    (insert (cond ((numberp slot) (format "%2d" slot))
                  (slot (format "%2s" slot))
                  (t " ")))
    (setq mark-start (point))
    (insert (cond (marked "◆") (slot ".") (t "-")))
    (insert (if slot " " "  "))
    (let ((name-start (point)))
      (insert (omp-ide-manager--item-visible-name item grouped-label) "\n")
      (setq name-from name-start
            name-end (1- (point)))
      (when-let* ((host (and (null grouped-label)
                             (omp-ide-manager-item-host item)))
                  (prefix (format "[%s]" host))
                  (end (+ name-start (length prefix)))
                  ((<= end (1- (point))))
                  ((equal (buffer-substring-no-properties name-start end) prefix)))
        (put-text-property name-start end
                           'face 'omp-ide-manager-host-face)
        (setq name-from end))
      (put-text-property name-start (min (1+ name-start) (1- (point)))
                         'omp-ide-manager-session-name-start t))
    (add-text-properties
     start (1- (point))
     '(mouse-face highlight))
    (add-text-properties
     start (point)
     (append
      (list 'omp-ide-manager-session-key session-key
            'help-echo
            (let* ((host (omp-ide-manager-item-host item))
                   (zmx-name (omp-ide-manager-item-zmx-name item))
                   (base
                    (if (eq (plist-get scope :type) 'global)
                        (let* ((branch (plist-get (omp-ide-manager-item-group-metadata item) :branch))
                               (raw (or (omp-ide-manager-item-secondary-text item)
                                        (omp-ide-manager-item-directory item)))
                               (path (omp-ide-manager--echo-path raw host)))
                          (if branch (format "%s [%s]" path branch) path))
                      (omp-ide-manager--session-help-echo
                       session-key (omp-ide-manager-item-secondary-text item))))
                   (details (if zmx-name (format "%s (%s)" base zmx-name) base))
                   (text (if (and zmx-name
                                  (not (omp-ide-manager-item-live-p item)))
                             (format "%s. Session is disconnected. Press c to reattach." details)
                           details)))
              (let ((echo (if host (format "[%s] %s" host text) text)))
                (if title (format "%s — %s" echo title) echo))))
      (when-let* ((face (omp-ide-manager--row-face
                         scope session-key)))
        (list 'face face))))
    (when marked
      (add-face-text-property mark-start (1+ mark-start)
                              'omp-ide-manager-master-face)
      (when (< name-from name-end)
        (add-face-text-property name-from name-end
                                'omp-ide-manager-master-face)))
    (when title
      (let ((title-start (point)))
        (insert (propertize " " 'display '(space :align-to 7)) title "\n")
        (add-text-properties
         title-start (point)
         (list 'face 'omp-ide-manager-session-title-face
               'omp-ide-manager-session-key session-key))))))

(defun omp-ide-manager--insert-group-heading (text path &optional identity)
  "Insert non-selectable heading TEXT with PATH and optional IDENTITY."
  (let ((start (point))
        (face (if (eq (car-safe identity) 'host)
                  'omp-ide-manager-host-face
                'font-lock-keyword-face)))
    (insert text "\n")
    ;; `font-lock-face' survives Font Lock in the text-mode order editor.
    (set-text-properties
     start (point)
     (list 'face face 'font-lock-face face
           'help-echo path
           'omp-ide-manager-group-heading identity 'rear-nonsticky t))))

(defun omp-ide-manager-toggle-grouped-view ()
  "Toggle global grouped view without switching or acknowledging a Session."
  (interactive)
  (let* ((scope '(:type global))
         (buffer (get-buffer (omp-ide-manager--buffer-name-for-scope scope)))
         (window (and buffer (get-buffer-window buffer t)))
         (selected (or (and window
                            (with-current-buffer buffer
                              (get-text-property (window-point window)
                                                 'omp-ide-manager-session-key)))
                       (omp-ide-manager--scope-selected-session-key scope)))
         (state (copy-sequence (or (omp-ide-manager--scope-state-entry scope)
                                   (list :items omp-ide-manager--items)))))
    (setq state (plist-put state :view
                           (if (eq (omp-ide-manager--view scope) 'grouped)
                               'flat 'grouped)))
    (when selected (setq state (plist-put state :selected-session-key selected)))
    (omp-ide-manager--set-scope-state-entry scope state)
    (omp-ide-manager--save-state)
    (when buffer
      (omp-ide-manager--render scope)
      (dolist (visible (get-buffer-window-list buffer nil t))
        (set-window-point visible (with-current-buffer buffer (point)))))
    (message "Global manager view: %s" (plist-get state :view))))

(defun omp-ide-manager-toggle-session-titles ()
  "Toggle the session title line in every manager sidebar.
Changes the view for this Emacs only.  The saved value of
`omp-ide-manager-show-session-titles' stays as it is, so a
restart returns to it.  The message reports how many Sessions carry a
title, because a Session whose terminal reports none keeps a single row."
  (interactive)
  (setq omp-ide-manager-show-session-titles
        (not omp-ide-manager-show-session-titles))
  (omp-ide-manager--refresh-sidebar-state)
  (let* ((items (omp-ide-manager--scope-items
                 (omp-ide-manager--scope-for-command)))
         (titled (cl-count-if #'omp-ide-manager--item-title items)))
    (message "Manager session titles: %s (%d of %d Sessions have a title)"
             (if omp-ide-manager-show-session-titles "on" "off")
             titled (length items))))

(defun omp-ide-manager-toggle-focused-view ()
  "Toggle the focused view in every manager sidebar.
Changes the view for this Emacs only.  The saved value of
`omp-ide-manager-focused-view' stays as it is, so a restart
returns to it.  No Session status changes."
  (interactive)
  (setq omp-ide-manager-focused-view
        (not omp-ide-manager-focused-view))
  (omp-ide-manager--refresh-sidebar-state)
  (if omp-ide-manager-focused-view
      (let ((scope (omp-ide-manager--scope-for-command)))
        (message "Manager focused view: on (%d of %d Sessions)"
                 (length (omp-ide-manager--displayed-items scope))
                 (length (omp-ide-manager--scope-items scope))))
    (message "Manager focused view: off")))

(defun omp-ide-manager--render (&optional scope)
  "Render the manager sidebar for SCOPE."
  (let* ((scope (or scope (omp-ide-manager--scope-for-command)))
         (items (omp-ide-manager--displayed-items scope))
         (all-items (if omp-ide-manager-focused-view
                        (omp-ide-manager--sorted-items
                         (omp-ide-manager--scope-items scope) nil scope)
                      items))
         (visible-session-keys (mapcar #'omp-ide-manager-item-session-key items))
         (grouped (eq (omp-ide-manager--view scope) 'grouped))
         ;; Labels and headings come from every Session, so a filtered
         ;; row keeps the text it has in the full view.
         (labels (and grouped (omp-ide-manager--grouped-labels all-items)))
         (headings (and grouped (omp-ide-manager--group-headings all-items)))
         (active-session-key (omp-ide-manager--scope-active-session-key scope)))
    (with-current-buffer (omp-ide-manager--get-buffer scope)
      (let* ((selection-window
              (or (omp-ide-manager--sidebar-window scope)
                  (omp-ide-manager--visible-manager-window scope)))
             (stored-session-key
              (omp-ide-manager--scope-selected-session-key scope))
             (selected-session-key
              (or (and (window-live-p selection-window)
                       (get-text-property
                        (window-point selection-window)
                        'omp-ide-manager-session-key))
                  stored-session-key
                  (get-text-property (point) 'omp-ide-manager-session-key)))
             (inhibit-read-only t)
             (slots (omp-ide-manager--slot-map items t))
             (row 0)
             previous-group previous-host)
        (erase-buffer)
        (when omp-ide-manager-focused-view
          (insert (propertize
                   (if items
                       (format "Focused: %d of %d" (length items) (length all-items))
                     "Focused: no Session needs attention")
                   'face 'shadow)
                  "\n"))
        (dolist (item items)
          (when grouped
            (let* ((key (omp-ide-manager--group-key item))
                   (host (omp-ide-manager-item-host item))
                   (heading (gethash key headings)))
              (cond
               ((equal key previous-group))
               ((equal key '(master))
                (omp-ide-manager--insert-group-heading "Master" nil key)
                (setq previous-group key))
               (t
                (when (and host (not (equal host previous-host)))
                  (omp-ide-manager--insert-group-heading
                   (format "[%s]" host) host (list 'host host)))
                (omp-ide-manager--insert-group-heading
                 (concat (if host "  " "") (car heading))
                 (omp-ide-manager--echo-path (cdr heading) host) key)
                (setq previous-group key previous-host host)))))
          (setq row (1+ row))
          (omp-ide-manager--insert-item
           scope item
           (or (gethash (omp-ide-manager-item-session-key item) slots)
               (omp-ide-manager--row-letters row))
           (and labels (gethash item labels))))
        (goto-char (point-min))
        (when-let* ((target-session-key
                     (cond
                      ((and selected-session-key
                            (member selected-session-key visible-session-keys))
                       selected-session-key)
                      ((and active-session-key
                            (member active-session-key visible-session-keys))
                       active-session-key)
                      ((and omp-ide-manager--current-session-key
                            (member omp-ide-manager--current-session-key
                                    visible-session-keys))
                       omp-ide-manager--current-session-key))))
          (omp-ide-manager--set-scope-selected-session-key
           scope target-session-key)
          (omp-ide-manager--move-point-to-session-key
           target-session-key))))))

(defun omp-ide-manager--content-window ()
  "Return a non-sidebar content window for layout operations."
  (or (cl-find-if (lambda (window)
                    (and (not (window-parameter window 'window-side))
                         (not (window-parameter
                               window
                               'omp-ide-manager-collocated))))
                  (window-list nil 'no-minibuf))
      (selected-window)))

(defun omp-ide-manager--treemacs-window ()
  "Return the visible Treemacs sidebar window when available."
  (cl-find-if
   (lambda (window)
     (when-let* ((buffer (window-buffer window)))
       (with-current-buffer buffer
         (and (eq major-mode 'treemacs-mode)
              (eq (window-parameter window 'window-side) 'left)))))
   (window-list nil 'no-minibuf)))

(defun omp-ide-manager--treemacs-visible-p ()
  "Return non-nil when Treemacs is currently visible in a sidebar."
  (not (null (omp-ide-manager--treemacs-window))))

(defun omp-ide-manager--collocated-sidebar-height (treemacs-window)
  "Return the Treemacs top-pane height in a collocated sidebar."
  (let* ((total (max 2 (window-total-height treemacs-window)))
         (max-top (1- total)))
    (pcase omp-ide-manager-treemacs-split-policy
      ('adaptive (max 1 (min max-top (/ (* total 3) 4))))
      (_ (max 1 (min max-top (round (/ total 2.0))))))))

(defun omp-ide-manager--collocated-treemacs-params (treemacs-window)
  "Capture Treemacs window parameters used by collocation."
  (list :window-side (window-parameter treemacs-window 'window-side)
        :no-delete-other-windows (window-parameter treemacs-window 'no-delete-other-windows)
        :no-other-window (window-parameter treemacs-window 'no-other-window)
        :window-size-fixed (window-parameter treemacs-window 'window-size-fixed)))

(defun omp-ide-manager--restore-collocated-treemacs-params
    (treemacs-window treemacs-params)
  "Restore TREEMACS-WINDOW using TREEMACS-PARAMS."
  (when (window-live-p treemacs-window)
    (set-window-parameter treemacs-window
                          'window-side
                          (plist-get treemacs-params :window-side))
    (set-window-parameter treemacs-window
                          'no-delete-other-windows
                          (plist-get treemacs-params :no-delete-other-windows))
    (set-window-parameter treemacs-window
                          'no-other-window
                          (plist-get treemacs-params :no-other-window))
    (set-window-parameter treemacs-window
                          'window-size-fixed
                          (plist-get treemacs-params :window-size-fixed))))

(defun omp-ide-manager--sidebar-window (&optional scope)
  "Return the manager-owned sidebar window for SCOPE."
  (let ((buffer (omp-ide-manager--get-buffer scope)))
    (cl-find-if
     (lambda (window)
       (and (window-live-p window)
            (eq (window-buffer window) buffer)
            (omp-ide-manager--valid-sidebar-window-p window)))
     (window-list nil 'no-minibuf))))

(defun omp-ide-manager--visible-manager-window (&optional scope)
  "Return any visible window displaying the manager buffer for SCOPE."
  (let ((buffer (omp-ide-manager--get-buffer scope)))
    (cl-find-if
     (lambda (window)
       (and (window-live-p window)
            (eq (window-buffer window) buffer)))
     (window-list nil 'no-minibuf))))

(defun omp-ide-manager--stale-collocated-sidebar-window (&optional scope)
  "Return a stale collocated manager window for SCOPE when Treemacs is gone."
  (let ((buffer (omp-ide-manager--get-buffer scope)))
    (cl-find-if
     (lambda (window)
       (and (window-live-p window)
            (eq (window-buffer window) buffer)
            (window-parameter window 'omp-ide-manager-collocated)
            (not (omp-ide-manager--valid-collocated-sidebar-window-p
                  window))))
     (window-list nil 'no-minibuf))))

(defun omp-ide-manager--valid-standalone-sidebar-window-p (window)
  "Return non-nil when WINDOW is a valid standalone manager sidebar."
  (and (window-live-p window)
       (window-parameter window 'omp-ide-manager-sidebar)
       (not (window-parameter window 'omp-ide-manager-collocated))
       (eq (window-parameter window 'window-side) 'left)
       (window-at-side-p window 'left)))

(defun omp-ide-manager--valid-collocated-sidebar-window-p (window)
  "Return non-nil when WINDOW is a valid collocated manager sidebar."
  (when-let* ((treemacs-window (omp-ide-manager--treemacs-window)))
    (and (window-live-p window)
         (window-parameter window 'omp-ide-manager-sidebar)
         (window-parameter window 'omp-ide-manager-collocated)
         (omp-ide-manager--window-collocated-with-treemacs-p
          window treemacs-window))))

(defun omp-ide-manager--valid-sidebar-window-p (window)
  "Return non-nil when WINDOW is a valid manager-owned sidebar."
  (or (omp-ide-manager--valid-standalone-sidebar-window-p window)
      (omp-ide-manager--valid-collocated-sidebar-window-p window)))

(defun omp-ide-manager--visible-sidebar-scopes ()
  "Return the scopes whose manager sidebars are currently visible."
  (let (scopes)
    (dolist (buffer (omp-ide-manager--manager-buffers))
      (when-let* ((scope (omp-ide-manager--scope-from-buffer buffer)))
        (when (omp-ide-manager--sidebar-window scope)
          (push scope scopes))))
    (nreverse scopes)))

(defun omp-ide-manager--adopt-visible-sidebar-window (window)
  "Mark WINDOW as a manager-owned sidebar without changing its geometry."
  (set-window-parameter window 'omp-ide-manager-sidebar t)
  (if-let* ((treemacs-window (omp-ide-manager--treemacs-window)))
      (if (omp-ide-manager--window-collocated-with-treemacs-p
           window treemacs-window)
          (let ((treemacs-params
                 (omp-ide-manager--collocated-treemacs-params
                  treemacs-window)))
            (set-window-parameter window 'omp-ide-manager-collocated t)
            (set-window-parameter
             window
             'omp-ide-manager-collocated-treemacs-params
             treemacs-params))
        (set-window-parameter window 'omp-ide-manager-collocated nil)
        (set-window-parameter window
                              'omp-ide-manager-collocated-treemacs-params
                              nil))
    (set-window-parameter window 'omp-ide-manager-collocated nil)
    (set-window-parameter window
                          'omp-ide-manager-collocated-treemacs-params
                          nil)))

(defun omp-ide-manager--adopt-visible-sidebars (scopes)
  "Adopt any already-visible manager windows for SCOPES as sidebars."
  (dolist (scope scopes)
    (when-let* ((window (omp-ide-manager--visible-manager-window scope)))
      (when (omp-ide-manager--valid-sidebar-window-p window)
        (omp-ide-manager--adopt-visible-sidebar-window window)))))

(defun omp-ide-manager--restore-visible-sidebars (scopes)
  "Ensure each scope in SCOPES has a visible manager sidebar."
  (dolist (scope scopes)
    (unless (omp-ide-manager--sidebar-window scope)
      (omp-ide-manager--show-sidebar scope))))

(defun omp-ide-manager--session-managed-p (session-key)
  "Return non-nil when SESSION-KEY already has manager-owned layout state."
  (when-let* ((buffer (omp-ide-manager--session-buffer session-key)))
    (and (buffer-live-p buffer)
         (buffer-local-value 'omp-ide-manager--managed-session buffer))))

(defun omp-ide-manager--mark-session-managed (session-key)
  "Mark SESSION-KEY's live session buffer as manager-owned."
  (when-let* ((buffer (omp-ide-manager--session-buffer session-key)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (setq-local omp-ide-manager--managed-session t)))))

(defun omp-ide-manager--evict-manager-buffer-from-window (window buffer)
  "Remove BUFFER from non-sidebar WINDOW."
  (condition-case nil
      (delete-window window)
    (error
     (switch-to-prev-buffer window 'bury)
     (when (eq (window-buffer window) buffer)
       (set-window-buffer
        window
        (or (get-buffer "*scratch*")
            (other-buffer buffer t)))))))

(defun omp-ide-manager--normalize-visible-manager-windows (&optional scope)
  "Ensure the manager buffer for SCOPE is only visible in the sidebar."
  (let ((buffer (omp-ide-manager--get-buffer scope)))
    (dolist (window (window-list nil 'no-minibuf))
      (when (and (window-live-p window)
                 (eq (window-buffer window) buffer)
                 (not (omp-ide-manager--valid-sidebar-window-p window)))
        (omp-ide-manager--evict-manager-buffer-from-window window buffer)))))

(defun omp-ide-manager--sync-collocated-side-metadata
    (treemacs-window manager-window)
  "Make TREEMACS-WINDOW and MANAGER-WINDOW share side-window metadata."
  (let ((side (window-parameter treemacs-window 'window-side))
        (slot (window-parameter treemacs-window 'window-slot)))
    (when (window-live-p manager-window)
      (set-window-parameter manager-window 'window-side side)
      (set-window-parameter manager-window 'window-slot slot))
    (when-let* ((parent (window-parent treemacs-window)))
      (set-window-parameter parent 'window-side side))))

(defun omp-ide-manager--clear-collocated-side-metadata
    (treemacs-window manager-window)
  "Clear side-window metadata for a collocated Treemacs branch."
  (when (window-live-p treemacs-window)
    (set-window-parameter treemacs-window 'window-side nil))
  (when (window-live-p manager-window)
    (set-window-parameter manager-window 'window-side nil))
  (when-let* ((parent (or (and (window-live-p treemacs-window)
                               (window-parent treemacs-window))
                          (and (window-live-p manager-window)
                               (window-parent manager-window)))))
    (set-window-parameter parent 'window-side nil)))

(defun omp-ide-manager--clear-sidebar-markers (window)
  "Clear oi-manager bookkeeping parameters from WINDOW."
  (when (window-live-p window)
    (set-window-parameter window 'omp-ide-manager-sidebar nil)
    (set-window-parameter window 'omp-ide-manager-collocated nil)
    (set-window-parameter window
                          'omp-ide-manager-collocated-treemacs-params
                          nil)))

(defun omp-ide-manager--collocated-window-attached-p (window treemacs-window)
  "Return non-nil when WINDOW is still collocated beneath TREEMACS-WINDOW."
  (and (window-live-p window)
       (window-live-p treemacs-window)
       (window-parameter window 'omp-ide-manager-collocated)
       (eq (window-parent window) (window-parent treemacs-window))
       (> (nth 1 (window-edges window))
          (nth 1 (window-edges treemacs-window)))))

(defun omp-ide-manager--show-collocated-sidebar (treemacs-window scope)
  "Show the manager buffer beneath TREEMACS-WINDOW for SCOPE."
  (let* ((buffer (omp-ide-manager--get-buffer scope))
         (existing-window (omp-ide-manager--sidebar-window scope))
         (height (omp-ide-manager--collocated-sidebar-height treemacs-window))
         (treemacs-params (omp-ide-manager--collocated-treemacs-params
                           treemacs-window))
         (treemacs-side (plist-get treemacs-params :window-side)))
    (omp-ide-manager--clear-sidebar-markers treemacs-window)
    (if (omp-ide-manager--collocated-window-attached-p
         existing-window treemacs-window)
        (progn
          (set-window-buffer existing-window buffer)
          (omp-ide-manager--sync-collocated-side-metadata
           treemacs-window existing-window)
          (set-window-parameter existing-window
                                'omp-ide-manager-collocated-treemacs-params
                                treemacs-params)
          existing-window)
      (dolist (window (window-list nil 'no-minibuf))
        (when (and (window-live-p window)
                   (not (eq window treemacs-window))
                   (eq (window-buffer window) buffer)
                   (window-parameter window 'omp-ide-manager-sidebar))
          (delete-window window)))
      ;; Emacs will not split a side window directly, so temporarily clear the
      ;; side metadata, split below, and restore the Treemacs window as the top
      ;; pane of the sidebar stack.
      (set-window-parameter treemacs-window 'window-side nil)
      (unwind-protect
          (let ((manager-window (split-window treemacs-window height 'below)))
            (set-window-buffer manager-window buffer)
            (set-window-parameter manager-window
                                  'omp-ide-manager-sidebar t)
            (set-window-parameter manager-window
                                  'omp-ide-manager-collocated t)
            (set-window-parameter manager-window
                                  'omp-ide-manager-collocated-treemacs-params
                                  treemacs-params)
            (set-window-parameter treemacs-window 'window-side treemacs-side)
            (dolist (window (list treemacs-window manager-window))
              (set-window-parameter window 'no-delete-other-windows t)
              (set-window-parameter window 'no-other-window t))
            (set-window-parameter treemacs-window 'window-size-fixed 'both)
            (set-window-parameter manager-window 'window-size-fixed nil)
            (omp-ide-manager--sync-collocated-side-metadata
             treemacs-window manager-window)
            manager-window)
        (unless (eq (window-parameter treemacs-window 'window-side) treemacs-side)
          (set-window-parameter treemacs-window 'window-side treemacs-side))))))

(defun omp-ide-manager--delete-stale-collocated-sidebar-windows (&optional scope)
  "Delete stale collocated manager windows for SCOPE."
  (let ((buffer (omp-ide-manager--get-buffer scope)))
    (dolist (window (window-list nil 'no-minibuf))
      (when (and (window-live-p window)
                 (eq (window-buffer window) buffer)
                 (window-parameter window 'omp-ide-manager-collocated))
        (delete-window window)))))

(defun omp-ide-manager--hide-collocated-sidebar (window)
  "Hide collocated sidebar WINDOW while preserving Treemacs."
  (let* ((treemacs-window (omp-ide-manager--treemacs-window))
         (treemacs-params (or (window-parameter
                               window
                               'omp-ide-manager-collocated-treemacs-params)
                              (and (window-live-p treemacs-window)
                                   (omp-ide-manager--collocated-treemacs-params
                                    treemacs-window)))))
    (if (window-live-p treemacs-window)
        (let ((treemacs-side (plist-get treemacs-params :window-side)))
          (omp-ide-manager--clear-collocated-side-metadata
           treemacs-window window)
          (unwind-protect
              (when (window-live-p window)
                (delete-window window))
            (omp-ide-manager--restore-collocated-treemacs-params
             treemacs-window treemacs-params)
            (when (window-live-p treemacs-window)
              (set-window-parameter treemacs-window 'window-side treemacs-side))))
      (when (window-live-p window)
        (delete-window window)))))

(defun omp-ide-manager--neighbor-in-bucket (scope session-key direction)
  "Return neighboring item for SCOPE SESSION-KEY in DIRECTION.
DIRECTION should be -1 for up or 1 for down."
  (let* ((sorted (omp-ide-manager--displayed-items scope))
         (index (cl-position session-key sorted
                             :key #'omp-ide-manager-item-session-key
                             :test #'equal)))
    (when index
      (let* ((current (nth index sorted))
             (target-index (+ index direction))
             (candidate (and (>= target-index 0) (nth target-index sorted))))
        (when (and candidate
                   (eq (omp-ide-manager-item-pinned current)
                       (omp-ide-manager-item-pinned candidate))
                   (or (not (eq (omp-ide-manager--view scope) 'grouped))
                       (and (equal (omp-ide-manager--group-key current)
                                   (omp-ide-manager--group-key candidate))
                            (or (not omp-ide-manager-master-first)
                                (eq (omp-ide-manager--item-marked-p current)
                                    (omp-ide-manager--item-marked-p candidate))))))
          candidate)))))

(defun omp-ide-manager--displayed-groups (scope)
  "Return SCOPE's displayed (GROUP-KEY . FIRST-ITEM) pairs in grouped order."
  (let (groups previous)
    (dolist (item (omp-ide-manager--displayed-items scope 'grouped))
      (let ((key (omp-ide-manager--group-key item)))
        (unless (equal key previous)
          (push (cons key item) groups)
          (setq previous key))))
    (nreverse groups)))

(defun omp-ide-manager--origin-item (scope)
  "Return the item for point, or SCOPE's selected or active row."
  (cl-loop for key in (list (get-text-property (point) 'omp-ide-manager-session-key)
                            (omp-ide-manager--scope-selected-session-key scope)
                            (omp-ide-manager--scope-active-session-key scope))
           for item = (and key (omp-ide-manager--item-by-session-key scope key))
           when item return item))

(defun omp-ide-manager--merge-group-order (baseline ordered groups)
  "Fill each group's BASELINE positions from ORDERED using Session GROUPS.
BASELINE and ORDERED contain Session IDs. GROUPS maps each ID to its group."
  (let ((queues (make-hash-table :test 'equal)))
    (dolist (key ordered)
      (push key (gethash (gethash key groups) queues)))
    (maphash (lambda (group keys) (puthash group (nreverse keys) queues)) queues)
    (mapcar (lambda (key) (pop (gethash (gethash key groups) queues))) baseline)))

(defun omp-ide-manager--materialize-order-keys (scope)
  "Assign explicit order keys matching SCOPE's current visible order."
  (cl-loop for item in (omp-ide-manager--sorted-items
                        (omp-ide-manager--scope-items scope) nil scope)
           for order-key from 1
           do (setf (omp-ide-manager-item-order-key item) order-key)))

(defun omp-ide-manager--swap-order (scope left right)
  "Swap order keys for LEFT and RIGHT within SCOPE."
  (if (eq (omp-ide-manager--view scope) 'grouped)
      (let* ((items (omp-ide-manager--scope-items scope))
             (groups (make-hash-table :test 'equal))
             (by-key (make-hash-table :test 'equal))
             (baseline
              (mapcar #'omp-ide-manager-item-session-key
                      (omp-ide-manager--sorted-items items nil scope 'flat)))
             (ordered
              (mapcar (lambda (item)
                        (omp-ide-manager-item-session-key
                         (cond ((eq item left) right)
                               ((eq item right) left)
                               (t item))))
                      (omp-ide-manager--sorted-items items nil scope 'grouped))))
        (dolist (item items)
          (let ((key (omp-ide-manager-item-session-key item)))
            (puthash key (omp-ide-manager--group-key item) groups)
            (puthash key item by-key)))
        (cl-loop for key in (omp-ide-manager--merge-group-order baseline ordered groups)
                 for order from 1
                 do (setf (omp-ide-manager-item-order-key (gethash key by-key)) order)))
    (omp-ide-manager--materialize-order-keys scope)
    (let ((left-order (omp-ide-manager-item-order-key left))
          (right-order (omp-ide-manager-item-order-key right)))
      (setf (omp-ide-manager-item-order-key left) right-order)
      (setf (omp-ide-manager-item-order-key right) left-order)))
  (omp-ide-manager--save-state)
  (omp-ide-manager--render scope))

(defun omp-ide-manager-refresh (&optional scope)
  "Refresh live sessions and redraw the manager for SCOPE."
  (interactive)
  (let ((scope (or scope (omp-ide-manager--scope-for-command))))
    (omp-ide-manager-refresh-items scope)
    (omp-ide-manager--render scope)))

(defun omp-ide-manager-refresh-all ()
  "Refresh live records and redraw visible manager sidebars."
  (omp-ide-manager--load-state)
  (dolist (buffer (omp-ide-manager--manager-buffers))
    (let ((scope (omp-ide-manager--scope-from-buffer buffer)))
      (omp-ide-manager-refresh-items scope t)
      (omp-ide-manager--render scope))))

(defun omp-ide-manager-session-ended (session-key &optional forget)
  "Retain a disconnected zmx-backed SESSION-KEY, or remove an ended plain row.
With FORGET, remove the zmx-backed row after Stop, detach, or a confirmed
absence of its zmx session.  Released shells remain ordinary terminals."
  (when (featurep 'omp-ide-remote-project)
    (omp-ide-remote-project-invalidate
     session-key nil
     (if forget 'detach 'session-ended)))
  (let ((retain (and (not forget)
                     (if-let* ((session (omp-ide-manager--session-record session-key)))
                         (omp-ide-session-zmx-name session)
                       (when-let* ((item (omp-ide-manager--item-by-session-key session-key)))
                         (omp-ide-manager-item-zmx-name item))))))
    (when-let* ((item (and retain
                           (omp-ide-manager--item-by-session-key session-key))))
      (setf (omp-ide-manager-item-live-p item) nil))
    (maphash
     (lambda (scope-key state)
       (unless retain
         (setq state
               (plist-put
                state :items
                (cl-remove session-key (plist-get state :items)
                           :key #'omp-ide-manager-item-session-key
                           :test #'equal)))
         (when (equal session-key (plist-get state :selected-session-key))
           (setq state (plist-put state :selected-session-key nil))))
       (when (equal session-key (plist-get state :active-session-key))
         (setq state (plist-put state :active-session-key nil)))
       (puthash scope-key state omp-ide-manager--scope-state)
       (when (equal scope-key "global")
         (setq omp-ide-manager--items (plist-get state :items))))
     omp-ide-manager--scope-state)
    (unless retain
      (remhash session-key omp-ide-manager--companion-shells)
      (setq omp-ide-manager--items
            (cl-remove session-key omp-ide-manager--items
                       :key #'omp-ide-manager-item-session-key :test #'equal))
      (remhash session-key omp-ide-manager--layouts))
    (when (equal session-key omp-ide-manager--current-session-key)
      (setq omp-ide-manager--current-session-key nil))
    (omp-ide-manager--save-state)
    (omp-ide-manager-refresh-all)))

(defun omp-ide-manager--show-sidebar (&optional scope)
  "Show the manager sidebar for SCOPE.
When Treemacs is visible, collocate the manager beneath it.
Otherwise, use the standalone left side window layout."
  (omp-ide-manager-refresh scope)
  (omp-ide-manager--normalize-visible-manager-windows scope)
  (if-let* ((treemacs-window (omp-ide-manager--treemacs-window)))
      (omp-ide-manager--show-collocated-sidebar treemacs-window scope)
    (progn
      (omp-ide-manager--delete-stale-collocated-sidebar-windows scope)
      (let ((window
             (display-buffer-in-side-window
              (omp-ide-manager--get-buffer scope)
              `((side . left)
                (slot . -1)
                (window-width . ,omp-ide-manager-window-width)
                (window-parameters . ((no-delete-other-windows . t)
                                      (no-other-window . t)
                                      (window-size-fixed . both)))))))
        (set-window-parameter window 'omp-ide-manager-sidebar t)
        (window-preserve-size window t t)
        window))))

(defun omp-ide-manager--hide-sidebar (&optional scope)
  "Hide the manager sidebar for SCOPE."
  (when-let* ((window (or (omp-ide-manager--sidebar-window scope)
                          (omp-ide-manager--stale-collocated-sidebar-window
                           scope))))
    (if (window-parameter window 'omp-ide-manager-collocated)
        (omp-ide-manager--hide-collocated-sidebar window)
      (delete-window window))))

(defun omp-ide-manager-toggle-sidebar-for-scope (scope &optional arg)
  "Toggle the manager sidebar for SCOPE.

With a positive ARG, open and focus the sidebar.
With a negative ARG, hide the sidebar."
  (let ((direction (and arg (prefix-numeric-value arg))))
    (if (or (and (null direction)
                 (or (omp-ide-manager--sidebar-window scope)
                     (omp-ide-manager--stale-collocated-sidebar-window
                      scope)))
            (and direction (< direction 0)))
        (progn
          (omp-ide-manager--hide-sidebar scope)
          nil)
      (let ((window (omp-ide-manager--show-sidebar scope)))
        (select-window window)
        window))))

(defun omp-ide-manager-toggle-sidebar (&optional arg)
  "Toggle the default manager sidebar.

With a positive ARG, open and focus the sidebar.
With a negative ARG, hide the sidebar."
  (interactive "P")
  (omp-ide-manager-toggle-sidebar-for-scope
   (omp-ide-manager--resolve-scope
    (omp-ide-manager--default-target))
   arg))

(defun omp-ide-manager-toggle-global-sidebar (&optional arg)
  "Toggle the global manager sidebar."
  (interactive "P")
  (omp-ide-manager-toggle-sidebar-for-scope '(:type global) arg))

(defun omp-ide-manager-toggle-repo-sidebar (&optional arg)
  "Toggle the repo-local manager sidebar for the current Git root."
  (interactive "P")
  (omp-ide-manager-toggle-sidebar-for-scope
   (omp-ide-manager--resolve-scope 'repo)
   arg))

(defun omp-ide-manager--move-point-to-session-key (session-key)
  "Move point to the row for SESSION-KEY in the manager buffer.
Return the row's position when the buffer holds such a row, else nil."
  (goto-char (point-min))
  (let (found)
    (while (and (not (eobp))
                (not (setq found
                           (equal
                            (get-text-property
                             (point) 'omp-ide-manager-session-key)
                            session-key))))
      (forward-line 1))
    (beginning-of-line)
    (and found (point))))

(defun omp-ide-manager--sync-point-to-session-key (scope session-key)
  "Move manager buffer point for SCOPE to SESSION-KEY when the buffer exists."
  (omp-ide-manager--set-scope-selected-session-key scope session-key)
  (when-let* ((buffer (get-buffer
                       (omp-ide-manager--buffer-name-for-scope scope))))
    (with-current-buffer buffer
      (omp-ide-manager--move-point-to-session-key session-key)
      (let ((position (point)))
        (when-let* ((window (omp-ide-manager--sidebar-window scope)))
          (set-window-point window position))))))

(defun omp-ide-manager--window-collocated-with-treemacs-p
    (window treemacs-window)
  "Return non-nil when WINDOW is the pane beneath TREEMACS-WINDOW."
  (and (window-live-p window)
       (window-live-p treemacs-window)
       (eq (window-parent window) (window-parent treemacs-window))
       (> (nth 1 (window-edges window))
          (nth 1 (window-edges treemacs-window)))))

(defun omp-ide-manager--reassert-standalone-sidebar-state (window)
  "Restore standalone sidebar parameters on WINDOW."
  (set-window-parameter window 'omp-ide-manager-sidebar t)
  (set-window-parameter window 'omp-ide-manager-collocated nil)
  (set-window-parameter window
                        'omp-ide-manager-collocated-treemacs-params
                        nil)
  (set-window-parameter window 'window-side 'left)
  (set-window-parameter window 'window-slot -1)
  (set-window-parameter window 'no-delete-other-windows t)
  (set-window-parameter window 'no-other-window t)
  (set-window-parameter window 'window-size-fixed 'both)
  (window-preserve-size window t t))

(defun omp-ide-manager--reassert-visible-sidebar-state (&optional scope)
  "Restore sidebar parameters for any visible manager window in SCOPE."
  (dolist (buffer (omp-ide-manager--manager-buffers))
    (let ((buffer-scope (omp-ide-manager--scope-from-buffer buffer)))
      (when (or (null scope)
                (equal buffer-scope scope))
        (when-let* ((window (omp-ide-manager--visible-manager-window
                             buffer-scope)))
          (if-let* ((treemacs-window (omp-ide-manager--treemacs-window)))
              (if (omp-ide-manager--valid-collocated-sidebar-window-p
                   window)
                  (let ((treemacs-params
                         (omp-ide-manager--collocated-treemacs-params
                          treemacs-window)))
                    (set-window-parameter window 'omp-ide-manager-sidebar t)
                    (set-window-parameter window 'omp-ide-manager-collocated t)
                    (set-window-parameter
                     window
                     'omp-ide-manager-collocated-treemacs-params
                     treemacs-params)
                    (dolist (managed-window (list treemacs-window window))
                      (set-window-parameter managed-window 'no-delete-other-windows t)
                      (set-window-parameter managed-window 'no-other-window t))
                    (set-window-parameter treemacs-window 'window-size-fixed 'both)
                    (set-window-parameter window 'window-size-fixed nil)
                    (omp-ide-manager--sync-collocated-side-metadata
                     treemacs-window window))
                (omp-ide-manager--show-sidebar buffer-scope))
            (if (omp-ide-manager--valid-standalone-sidebar-window-p
                 window)
                (omp-ide-manager--reassert-standalone-sidebar-state
                 window)
              (omp-ide-manager--show-sidebar buffer-scope))))))))

(defun omp-ide-manager--refresh-sidebar-state (&optional scope reassert)
  "Rerender visible manager sidebars for SCOPE and sync their window point.

When REASSERT is non-nil, first normalize visible manager windows back into
owned sidebar windows."
  (when reassert
    (omp-ide-manager--reassert-visible-sidebar-state scope))
  (dolist (buffer (omp-ide-manager--manager-buffers))
    (let ((buffer-scope (omp-ide-manager--scope-from-buffer buffer)))
      (when (or (null scope)
                (equal buffer-scope scope))
        (with-current-buffer buffer
          (omp-ide-manager--render buffer-scope)
          (let ((position (point)))
            (when-let* ((window (omp-ide-manager--sidebar-window
                                 buffer-scope)))
              (set-window-point window position))))))))

(defun omp-ide-manager--cycle-session-key (scope step)
  "Return the visible session key in SCOPE STEP positions away from point."
  (let* ((keys (omp-ide-manager--visible-session-keys scope))
         (count (length keys))
         (current (or (get-text-property (point) 'omp-ide-manager-session-key)
                      omp-ide-manager--current-session-key))
         (index (cl-position current keys :test #'equal)))
    (when (> count 0)
      (cond
       (index (nth (mod (+ index step) count) keys))
       ((> step 0) (car keys))
       (t (car (last keys)))))))

(defun omp-ide-manager--normalize-target-directory (directory)
  "Return DIRECTORY as a normalized session key."
  (file-name-as-directory (expand-file-name directory)))

(defun omp-ide-manager--project-el-known-project-roots ()
  "Return known `project.el' roots."
  (cond
   ((fboundp 'project-known-project-roots)
    (project-known-project-roots))
   ((boundp 'project-known-project-roots)
    project-known-project-roots)
   (t nil)))

(defun omp-ide-manager--projectile-known-project-roots ()
  "Return known Projectile roots."
  (cond
   ((fboundp 'projectile-known-projects)
    (projectile-known-projects))
   ((boundp 'projectile-known-projects)
    projectile-known-projects)
   (t nil)))

(defun omp-ide-manager--known-project-roots ()
  "Return known project roots for global manager open."
  (pcase omp-ide-manager-global-project-source
    ('projectile
     (omp-ide-manager--projectile-known-project-roots))
    ('project-el
     (omp-ide-manager--project-el-known-project-roots))
    ('merged
     (cl-delete-duplicates
      (append (omp-ide-manager--projectile-known-project-roots)
              (omp-ide-manager--project-el-known-project-roots))
      :test #'equal))
    ('auto
     (or (omp-ide-manager--projectile-known-project-roots)
         (omp-ide-manager--project-el-known-project-roots)))
    (_
     (error "Unknown manager global project source: %S"
            omp-ide-manager-global-project-source))))

(defun omp-ide-manager--project-completion-table (projects)
  "Return a completion table for PROJECTS with project metadata."
  (lambda (string pred action)
    (cond
     ((eq action 'metadata)
      '(metadata . ((category . project-file))))
     (t
      (complete-with-action action projects string pred)))))

(defun omp-ide-manager--select-global-project ()
  "Prompt for a known project and return its root.
Drop local roots whose directory is gone.  Keep remote roots without a
probe: a probe connects to the host and blocks when the host is down."
  (let ((projects (seq-filter (lambda (dir) (or (file-remote-p dir) (file-directory-p dir)))
                              (mapcar #'omp-ide-manager--normalize-target-directory
                                      (omp-ide-manager--known-project-roots)))))
    (unless projects
      (user-error "No known projects"))
    (omp-ide-manager--normalize-target-directory
     (completing-read "Open project: "
                      (omp-ide-manager--project-completion-table projects)
                      nil t))))

(defun omp-ide-manager--repo-worktree-directories (git-root)
  "Return normalized checkout directories of GIT-ROOT's worktrees.
Missing trees and bare gitdirs have no checkout and are skipped."
  (let ((default-directory git-root)
        directories)
    (dolist (line (ignore-errors
                    (process-lines "git" "-C" git-root "worktree" "list" "--porcelain")))
      (when-let* (((string-prefix-p "worktree " line))
                  (checkout (omp-ide-manager--git-dir-checkout
                             (string-remove-prefix "worktree " line))))
        (push (omp-ide-manager--normalize-target-directory checkout)
              directories)))
    (nreverse directories)))

(defun omp-ide-manager--select-worktree-in (worktrees)
  "Prompt among WORKTREES when there are several, else return the only one."
  (if (cdr worktrees)
      (omp-ide-manager--normalize-target-directory
       (completing-read "Open worktree: " worktrees nil t))
    (car worktrees)))

(defun omp-ide-manager--select-repo-worktree (scope)
  "Prompt for an existing worktree in SCOPE and return its normalized root."
  (let* ((git-root (plist-get scope :git-root))
         (worktrees (omp-ide-manager--repo-worktree-directories git-root)))
    (unless git-root
      (user-error "No repo scope for manager open"))
    (unless worktrees
      (user-error "No worktrees for %s" git-root))
    (omp-ide-manager--select-worktree-in worktrees)))

(defun omp-ide-manager--open-target-for-scope (scope)
  "Prompt for an open target within SCOPE.

In the global scope the project comes first.  When that project has more
than one worktree with an existing directory, a second prompt picks one.
A project without worktrees (a plain directory) is the target itself."
  (pcase (plist-get scope :type)
    ('global
     (let* ((project (omp-ide-manager--select-global-project))
            (worktrees (omp-ide-manager--repo-worktree-directories project)))
       (if (cdr worktrees)
           (omp-ide-manager--select-worktree-in worktrees)
         project)))
    ('repo (omp-ide-manager--select-repo-worktree scope))
    (_ (error "Unknown manager scope: %S" scope))))

(defun omp-ide-manager--sidebar-buffer-p ()
  "Return non-nil when the current buffer is the manager buffer."
  (not (null (derived-mode-p 'omp-ide-manager-mode))))

(defun omp-ide-manager--navigate-project-group (step)
  "Select the first Session in the group STEP groups from the current row."
  (let ((scope (omp-ide-manager--scope-for-command)))
    (unless (and (omp-ide-manager--sidebar-buffer-p)
                 (eq (plist-get scope :type) 'global)
                 (eq (omp-ide-manager--view scope) 'grouped))
      (user-error "Grouped global view is required"))
    (let* ((groups (omp-ide-manager--displayed-groups scope))
           (origin (omp-ide-manager--origin-item scope)))
      (unless groups
        (user-error "No Sessions in this manager scope"))
      (when (cdr groups)
        (let* ((index (and origin
                           (cl-position (omp-ide-manager--group-key origin)
                                        groups :key #'car :test #'equal)))
               (target (cdr (nth (if index
                                     (mod (+ index step) (length groups))
                                   (if (> step 0) 0 (1- (length groups))))
                                 groups)))
               (key (omp-ide-manager-item-session-key target)))
          (if (and (omp-ide-manager-item-zmx-name target)
                   (not (buffer-live-p (omp-ide-manager--session-buffer key))))
              (let ((host (omp-ide-manager-item-host target)))
                (omp-ide-manager--sync-point-to-session-key scope key)
                (omp-ide-manager--save-state)
                (message "Session%s is disconnected. Press c to reattach."
                         (if host (format " on %s" host) "")))
            (omp-ide-manager-switch-to-session key t scope)))))))

(defun omp-ide-manager-next-project-group ()
  "Select the first Session in the next displayed project group."
  (interactive)
  (omp-ide-manager--navigate-project-group 1))

(defun omp-ide-manager-previous-project-group ()
  "Select the first Session in the previous displayed project group."
  (interactive)
  (omp-ide-manager--navigate-project-group -1))

(defun omp-ide-manager-next-line ()
  "Move point to the next manager row and switch to it."
  (interactive)
  (let ((scope (omp-ide-manager--scope-for-command)))
    (when-let* ((session-key (omp-ide-manager--cycle-session-key scope 1)))
      (omp-ide-manager--sync-point-to-session-key scope session-key)
      (omp-ide-manager-switch-to-session
       session-key
       (omp-ide-manager--sidebar-buffer-p)))))

(defun omp-ide-manager--live-visible-session-keys (scope)
  "Return SCOPE's visible session keys whose buffers are live."
  (cl-remove-if-not
   (lambda (key)
     (buffer-live-p (omp-ide-manager--session-buffer key)))
   (omp-ide-manager--visible-session-keys scope)))

(defun omp-ide-manager--shown-session-keys (scope)
  "Return SCOPE's candidate current-session keys, most specific first."
  (list (omp-ide-manager--session-key-for-buffer
         (window-buffer (selected-window)))
        (omp-ide-manager--visible-layout-session-key)
        (omp-ide-manager--scope-active-session-key scope)
        omp-ide-manager--current-session-key))

(defun omp-ide-manager--current-pass-session-key (scope eligible)
  "Return the session key in ELIGIBLE that SCOPE currently shows."
  (cl-loop for key in (omp-ide-manager--shown-session-keys scope)
           when (member key eligible) return key))

(defun omp-ide-manager--record-switch-history (scope target)
  "Push the session SCOPE shows now onto both pass history stacks.
TARGET is the session being switched to.  Switches made outside the two
passes -- slot keys, Avy, manager rows, a started session -- feed the same
trail, so the previous-session commands walk back to where the user came
from.  Entries are deduplicated, and stale keys are pruned on pop by
`omp-ide-manager--previous-visited-session'."
  (unless omp-ide-manager--pass-switch
    (when-let* ((current (car (delq nil (omp-ide-manager--shown-session-keys
                                         scope))))
                ((not (equal current target))))
      (let ((scope-key (omp-ide-manager--scope-key scope)))
        (dolist (visits (list omp-ide-manager--priority-visits
                              omp-ide-manager--uncleared-visits))
          (let* ((record (copy-sequence (gethash scope-key visits)))
                 (history (plist-get record :history)))
            (puthash scope-key
                     (plist-put record :history
                                (cons current (remove current history)))
                     visits)))))))

(defun omp-ide-manager--next-priority-session (visits &optional uncleared-only)
  "Focus the next priority session using the per-scope VISITS table.
When UNCLEARED-ONLY is non-nil, exclude cleared and unmarked sessions."
  (let ((scope (omp-ide-manager--scope-for-command)))
    (omp-ide-manager-refresh-items scope)
    (let* ((eligible (omp-ide-manager--live-visible-session-keys scope))
           (scope-key (omp-ide-manager--scope-key scope))
           (record (gethash scope-key visits))
           (visited (plist-get record :visited))
           (resume (plist-get record :resume))
           (current (omp-ide-manager--current-pass-session-key scope eligible))
           (others (remove current eligible))
           (unvisited (if visited
                          (cl-remove-if
                           (lambda (key) (eq (gethash key visited) t)) others)
                        others))
           new-pass target)
      (unless eligible
        (user-error "No live sessions in this manager scope"))
      (unless others
        (user-error "No other live session in this manager scope"))
      (cl-flet ((pick (keys)
                  (let ((best-rank (if uncleared-only 5 most-positive-fixnum))
                        best)
                    (dolist (key keys best)
                      (let ((rank (omp-ide-manager--session-priority key)))
                        (when (< rank best-rank)
                          (setq best key
                                best-rank rank)))))))
        (unless (and (member resume others) (pick (list resume)))
          (setq resume nil))
        (setq target (pick unvisited))
        (unless target
          (setq target resume))
        (unless target
          (setq new-pass t
                target (pick (cl-remove-if-not
                              (lambda (key) (and visited (gethash key visited)))
                              others)))))
      (unless target
        (user-error "No other uncleared session in this manager scope"))
      (cond
       ((or new-pass (equal target resume)) (setq resume nil))
       ((and visited (eq (gethash target visited) 'attention) (not resume))
        (setq resume current)))
      (let ((window (let ((omp-ide-manager--pass-switch t))
                      (omp-ide-manager-switch-to-session target nil scope)))
            (updated (make-hash-table :test 'equal)))
        ;; Saved layouts can restore editor focus.  This command visits the agent.
        (when-let* ((session-window
                     (get-buffer-window
                      (omp-ide-manager--session-buffer target))))
          (select-window session-window))
        (dolist (key eligible)
          (cond
           ((or (equal key target) (equal key current))
            (puthash key t updated))
           ((and (not new-pass) visited (gethash key visited))
            (puthash key (gethash key visited) updated))))
        (puthash scope-key
                 (list :visited updated
                       :resume resume
                       :history (let ((history (plist-get record :history)))
                                  (if current
                                      (cons current (remove current history))
                                    history)))
                 visits)
        window))))

(defun omp-ide-manager-next-priority-session ()
  "Focus the next unvisited session in state-priority order."
  (interactive)
  (omp-ide-manager--next-priority-session
   omp-ide-manager--priority-visits))

(defun omp-ide-manager-next-uncleared-session ()
  "Focus the next unvisited uncleared session in state-priority order.
Skip cleared and unmarked sessions, but include working sessions.
Keep a separate pass from
`omp-ide-manager-next-priority-session'."
  (interactive)
  (omp-ide-manager--next-priority-session
   omp-ide-manager--uncleared-visits t))

(defun omp-ide-manager--previous-visited-session (visits)
  "Focus the session the pass in VISITS left most recently.
Pop the per-scope :history stack, skipping entries whose session is gone
from this scope.  The :visited table is untouched, so the forward command
continues the same pass.

Unlike the forward pass, this command does not force the agent window.
The switch restores the target's saved layout focus, so the user returns to
the buffer they last used in that session.  That is the agent window when
they left it selected, or when the saved buffer is gone.  This matches
`omp-ide-manager-switch-by-slot' and manager row selection."
  (let ((scope (omp-ide-manager--scope-for-command)))
    (omp-ide-manager-refresh-items scope)
    (let* ((scope-key (omp-ide-manager--scope-key scope))
           (record (gethash scope-key visits))
           (eligible (omp-ide-manager--live-visible-session-keys scope))
           (current (omp-ide-manager--current-pass-session-key scope eligible))
           (rest (plist-get record :history))
           target)
      (while (and rest (not target))
        (let ((key (pop rest)))
          (when (and (member key eligible) (not (equal key current)))
            (setq target key))))
      (unless target
        ;; Every entry was stale.  Keep the pruned stack, then signal.
        (when record
          (puthash scope-key (plist-put (copy-sequence record) :history rest) visits))
        (user-error "No earlier session in this manager scope"))
      (let ((window (let ((omp-ide-manager--pass-switch t))
                      (omp-ide-manager-switch-to-session target nil scope))))
        (puthash scope-key
                 (list :visited (plist-get record :visited)
                       :resume (let ((resume (plist-get record :resume)))
                                 (unless (equal resume target) resume))
                       :history rest)
                 visits)
        window))))

(defun omp-ide-manager-previous-priority-session ()
  "Focus the session left most recently in this manager scope.
Repeat to walk further back.  The priority pass keeps its visits, so
`omp-ide-manager-next-priority-session' resumes where it stopped.
Focus follows the target's saved layout, as slot switching does."
  (interactive)
  (omp-ide-manager--previous-visited-session
   omp-ide-manager--priority-visits))

(defun omp-ide-manager-previous-uncleared-session ()
  "Focus the session left most recently in this manager scope.
Repeat to walk further back.  The uncleared pass keeps its visits, so
`omp-ide-manager-next-uncleared-session' resumes where it stopped.
Focus follows the target's saved layout, as slot switching does."
  (interactive)
  (omp-ide-manager--previous-visited-session
   omp-ide-manager--uncleared-visits))

(defun omp-ide-manager-previous-line ()
  "Move point to the previous manager row and switch to it."
  (interactive)
  (let ((scope (omp-ide-manager--scope-for-command)))
    (when-let* ((session-key (omp-ide-manager--cycle-session-key scope -1)))
      (omp-ide-manager--sync-point-to-session-key scope session-key)
      (omp-ide-manager-switch-to-session
       session-key
       (omp-ide-manager--sidebar-buffer-p)))))

(defun omp-ide-manager-focus ()
  "Focus the default manager sidebar."
  (interactive)
  (omp-ide-manager-toggle-sidebar 1))

(defun omp-ide-manager-focus-global ()
  "Focus the global manager sidebar."
  (interactive)
  (omp-ide-manager-toggle-global-sidebar 1))

(defun omp-ide-manager-focus-repo ()
  "Focus the repo-local manager sidebar."
  (interactive)
  (omp-ide-manager-toggle-repo-sidebar 1))

;;; Remote Worktree launch

(defun omp-ide-manager--ensure-remote-worktree ()
  "Load `omp-ide-remote-worktree' on demand, or signal it is missing."
  (or (featurep 'omp-ide-remote-worktree)
      (require 'omp-ide-remote-worktree nil t)
      (user-error "The omp-ide-remote-worktree feature is not available")))

(defun omp-ide-manager--remote-worktree-target (directory)
  "Return DIRECTORY's remote Worktree target plist, or nil when local.
Recognize RPC paths before TRAMP registers its handler.
Reject unsupported or unapproved remote paths without a local fallback."
  (omp-ide-manager--ensure-remote-worktree)
  (omp-ide-remote-worktree-target-for-file directory))

(defun omp-ide-manager--remote-row-context (item)
  "Return (HOST . DIRECTORY) for a remote-hosted manager ITEM, or nil."
  (let* ((session-key (omp-ide-manager-item-session-key item))
         (host (omp-ide-manager--session-host session-key)))
    (when host
      (cons host (omp-ide-manager--session-directory session-key)))))

(defun omp-ide-manager--remote-worktree-context ()
  "Return the explicit row's remote context or a non-Manager buffer's RPC context.
Local rows and Manager scopes never inherit another buffer's remote directory.
Unsupported or unapproved remote routes fail without a local fallback."
  (if-let* ((item (omp-ide-manager--item-at-point)))
      (omp-ide-manager--remote-row-context item)
    (unless (omp-ide-manager--manager-buffer-p)
      (when-let* ((target (omp-ide-manager--remote-worktree-target
                           default-directory)))
        (cons (plist-get target :host) (plist-get target :directory))))))

(defun omp-ide-manager--read-remote-repository (host)
  "Read an absolute repository path on HOST without remote file access."
  (let ((repositories
         (cdr (assoc host omp-ide-manager--remote-repositories)))
        choice)
    (while (not (omp-ide-zmx--valid-directory-p choice))
      (setq choice
            (completing-read
             (format "Repository on %s (absolute path): " host)
             repositories nil nil)))
    choice))

(defun omp-ide-manager--request-remote-open (host directory sibling &optional select)
  "Request a remote open for exact HOST and DIRECTORY, and return its ID.
SIBLING requests an explicit sibling Agent instead of reuse/attach/start.
SELECT lets the request resolve DIRECTORY as a repository that may
still need a Worktree chosen."
  (omp-ide-manager--ensure-remote-worktree)
  (let ((operation-id
         (omp-ide-remote-worktree-request
          'open host directory
          (if select (list :select t :sibling (and sibling t))
            (list :sibling (and sibling t))))))
    (omp-ide-manager--record-remote-repository host directory)
    operation-id))

;;;###autoload
(defun omp-ide-manager-open-directory (directory &optional force-new)
  "Switch to the session for DIRECTORY, or start the default agent there.

With a session and FORCE-NEW nil, switch to it.  Otherwise start a session
in DIRECTORY: a sibling when FORCE-NEW is non-nil, the first one when no
session exists.  This never shows the Start/Continue/Resume menu, so it
is the entry that Magit worktree rows and worktree transients call.

An approved RPC DIRECTORY -- its exact host and absolute remote path --
is requested as a remote open instead, with FORCE-NEW then requesting
an explicit sibling Agent; this returns the new operation ID rather
than a session.  Any other remote DIRECTORY signals its unsupported
route, with no local fallback.

Interactively, DIRECTORY is read and a prefix argument is FORCE-NEW."
  (interactive (list (read-directory-name "Worktree: " nil nil t)
                     current-prefix-arg))
  (if-let* ((target (omp-ide-manager--remote-worktree-target directory)))
      (omp-ide-manager--request-remote-open
       (plist-get target :host) (plist-get target :directory) force-new)
    (let ((directory (omp-ide-manager--normalize-target-directory directory)))
      (unless (file-directory-p directory)
        (user-error "Worktree %s is unavailable" directory))
      (let ((scope (omp-ide-manager--scope-for-command))
            (existing (omp-ide--preferred-session directory)))
        (if (and existing (not force-new))
            (omp-ide-manager-switch-to-session
             (omp-ide-session-id existing) nil scope)
          (let* ((omp-ide--suppress-initial-display t)
                 (session (omp-ide--start-session nil nil directory force-new)))
            (when session
              (omp-ide-manager-switch-to-session
               (omp-ide-session-id session) nil scope))
            session))))))

(defun omp-ide-manager-open (&optional force-new)
  "Open a project or worktree relevant to the current manager scope.

A target with a session switches to it.  With FORCE-NEW (the prefix
argument) a sibling session starts at once.  A target without a session
shows the Start/Continue/Resume menu.

From a remote Session row or remote Magit buffer, use its exact host
and repository instead, selecting a Worktree if needed and reusing,
attaching, or starting its Agent normally.  FORCE-NEW requests an explicit
sibling Agent.  This returns the new operation ID rather than a
session."
  (interactive "P")
  (if-let* ((context (omp-ide-manager--remote-worktree-context)))
      (omp-ide-manager--request-remote-open
       (car context) (cdr context) force-new t)
    (let* ((scope (omp-ide-manager--scope-for-command))
           (target (omp-ide-manager--open-target-for-scope scope)))
      (if (or force-new (omp-ide--preferred-session target))
          (omp-ide-manager-open-directory target force-new)
        (setq omp-ide-manager--open-target target)
        (setq omp-ide-manager--open-scope scope)
        (omp-ide-manager-open-menu)))))

;;;###autoload
(defun omp-ide-manager-open-remote (&optional sibling)
  "Prompt for a remote host and repository, then open a Worktree.

This command never uses the current buffer context.  With a prefix
argument, SIBLING requests an explicit sibling Agent.  Return the new
operation ID."
  (interactive "P")
  (omp-ide-manager--ensure-remote-worktree)
  (let* ((host (omp-ide--read-remote-host))
         (repository
          (omp-ide-manager--read-remote-repository host)))
    (omp-ide-manager--request-remote-open host repository sibling t)))

;;; Worktree creation

(declare-function magit-lane-core-new "magit-lane-core")
(declare-function magit-lane-core-init "magit-lane-core")
(declare-function magit-lane-core-initialized-p "magit-lane-core")
(declare-function magit-lane-core-entry-for-name "magit-lane-core")
(declare-function magit-lane-core-available-p "magit-lane-core")
(declare-function magit-worktrunk-core-switch "magit-worktrunk-core")
(declare-function magit-worktrunk-core-wt-available-p "magit-worktrunk-core")
(declare-function magit-worktrunk-core-list "magit-worktrunk-core")
(declare-function magit-status "magit-status")

(defun omp-ide-manager--worktree-backend (root)
  "Return the worktree backend symbol for the repository at ROOT.

A `.lane/' store wins.  Then a directory-local value of
`omp-ide-worktree-backend', then the git config key
`omp-ide.worktree-backend', then the global default.  Values
other than `lane' and `wt' are ignored."
  (let ((valid (lambda (value) (and (memq value '(lane wt)) value))))
    (or (and (file-directory-p (expand-file-name ".lane" root)) 'lane)
        (funcall valid
                 (cdr (assq 'omp-ide-worktree-backend
                            (with-temp-buffer
                              (setq default-directory (file-name-as-directory root))
                              (cdr (ignore-errors (hack-dir-local--get-variables)))))))
        (funcall valid
                 (intern-soft
                  (or (car (ignore-errors
                             (process-lines "git" "-C" root "config" "--get"
                                            "omp-ide.worktree-backend")))
                      "")))
        omp-ide-worktree-backend)))

(defconst omp-ide-manager--worktree-backend-functions
  '((lane magit-lane-core-available-p magit-lane-core-new magit-lane-core-init
          magit-lane-core-initialized-p magit-lane-core-entry-for-name)
    (wt magit-worktrunk-core-wt-available-p magit-worktrunk-core-switch
        magit-worktrunk-core-list))
  "Functions each backend's package must define before the manager calls it.")

(defun omp-ide-manager--ensure-worktree-backend (backend)
  "Signal unless BACKEND's package is loaded and its binary is found."
  (let ((functions (alist-get backend omp-ide-manager--worktree-backend-functions)))
    (unless functions
      (user-error "Unknown worktree backend: %S" backend))
    (unless (cl-every #'fboundp functions)
      (user-error "Backend %s needs %s, which is not loaded"
                  backend (if (eq backend 'lane) "magit-lane" "magit-worktrunk")))
    (unless (funcall (car functions))
      (user-error "No %s executable found; set %s" backend
                  (if (eq backend 'lane) "magit-lane-executable" "magit-worktrunk-wt-executable"))))
  backend)

(defun omp-ide-manager--check-worktree-name (root backend name)
  "Signal unless NAME is a usable branch and tree name in ROOT for BACKEND.

The shape rule is the one both tools apply: not empty, not absolute, no
`.' or `..' component.  A local branch called NAME is a conflict for both
backends.  For `lane', a listed lane called NAME is one too."
  (when (or (string-empty-p (string-trim name))
            (file-name-absolute-p name)
            (cl-some (lambda (part) (member part '("" "." "..")))
                     (split-string name "/")))
    (user-error "%S is not a usable worktree name" name))
  (when (zerop (call-process "git" nil nil nil "-C" root "rev-parse" "--verify"
                             "--quiet" (concat "refs/heads/" name)))
    (user-error "%s already exists as a branch" name))
  (when (and (eq backend 'lane)
             (magit-lane-core-initialized-p root)
             (magit-lane-core-entry-for-name root name))
    (user-error "%s already exists as a lane" name))
  (when (and (eq backend 'wt)
             (cl-find name (magit-worktrunk-core-list root)
                      :key (lambda (entry) (alist-get 'branch entry)) :test #'equal))
    (user-error "%s already exists as a wt worktree" name))
  name)

(defun omp-ide-manager--create-worktree (root backend name)
  "Create the tree NAME in ROOT with BACKEND and return its directory.

With `lane' and no `.lane/' store yet, ask before `lane init', which
writes AGENTS.md into the repository, unless
`omp-ide-lane-init-protocol' is nil, in which case the bare
store directory is created silently.  A refusal creates nothing."
  (omp-ide-manager--normalize-target-directory
   (pcase backend
     ('lane
      (unless (magit-lane-core-initialized-p root)
        (if omp-ide-lane-init-protocol
            (progn
              (unless (y-or-n-p (format "Initialize lane in %s? This writes AGENTS.md. " root))
                (user-error "Lane not initialized; nothing created"))
              (magit-lane-core-init root))
          (make-directory (expand-file-name ".lane" root))))
      (magit-lane-core-new root name))
     ('wt (magit-worktrunk-core-switch root name nil t)))))

(defun omp-ide-manager--worktree-root-for-command ()
  "Return the repository root the new-worktree command acts on.

In the repo-scoped view that is the scope's root.  In the global view the
project of the local row at point is used, and the user is asked only when
point is on no such row, because the backend depends on the project.  A
remote root is refused before any backend work."
  (let* ((scope (omp-ide-manager--scope-for-command))
         (item (omp-ide-manager--item-at-point))
         (root (or (plist-get scope :git-root)
                   (and item
                        (or (not (omp-ide-manager-item-host item))
                            (user-error "Remote worktrees are not supported"))
                        (file-name-as-directory
                         (omp-ide-manager--group-path item)))
                   (omp-ide-manager--select-global-project))))
    (when (file-remote-p root)
      (user-error "Remote worktrees are not supported"))
    root))

(defun omp-ide-manager--request-remote-create (host repository create-only)
  "Request a remote Worktree creation in exact HOST/REPOSITORY.
Ask for one new name and return the new operation ID.  CREATE-ONLY
skips the Agent and opens remote Magit instead."
  (omp-ide-manager--ensure-remote-worktree)
  (let ((name (read-string (format "New worktree on %s (branch) name: " host))))
    (omp-ide-remote-worktree-request
     'create host repository
     (list :name name :create-only (and create-only t)))))

;;;###autoload
(defun omp-ide-manager-new-worktree (&optional arg)
  "Create a worktree and start the default Agent in it.

The name is asked once, with no default, and names both the branch and
the tree.  The backend comes from `omp-ide-worktree-backend'
resolution and its binary is checked before the name prompt.  With a
prefix ARG the tree is created and shown in Magit, and no Agent starts.

On a remote Session row or in remote Magit, use that exact host and
repository.  Ask one name and start the selected Agent.  With ARG,
create only and open remote Magit.  Return the operation ID."
  (interactive "P")
  (if-let* ((context (omp-ide-manager--remote-worktree-context)))
      (omp-ide-manager--request-remote-create
       (car context) (cdr context) arg)
    (let* ((root (omp-ide-manager--worktree-root-for-command))
           (backend (omp-ide-manager--ensure-worktree-backend
                     (omp-ide-manager--worktree-backend root)))
           (name (omp-ide-manager--check-worktree-name
                  root backend (read-string "New worktree (branch) name: ")))
           (path (omp-ide-manager--create-worktree root backend name)))
      (if arg
          (magit-status path)
        (omp-ide-manager-open-directory path))
      path)))

;;;###autoload
(defun omp-ide-manager-new-remote-worktree (&optional create-only)
  "Create a remote Worktree chosen by exact host and repository.

Choose a Configured host from `omp-ide-remote-hosts', then
enter its absolute repository path as plain host-labeled text.  A
known context already set by `default-directory' skips both prompts.
Ask one new Worktree name and create it, starting the selected Agent.
With a prefix argument, CREATE-ONLY creates the Worktree only, then
opens it in remote Magit.  Return the new operation ID."
  (interactive "P")
  (omp-ide-manager--ensure-remote-worktree)
  (let* ((context (omp-ide-manager--remote-worktree-context))
         (host (or (car context) (omp-ide--read-remote-host)))
         (repository (or (cdr context)
                         (omp-ide-manager--read-remote-repository host))))
    (omp-ide-manager--request-remote-create host repository create-only)))

(defun omp-ide-manager-rename-session (session-key name)
  "Rename SESSION-KEY to NAME, or clear its name when NAME is empty."
  (let* ((name (unless (string-empty-p name) name))
         (items (omp-ide-manager--all-items))
         (target (or (omp-ide-manager--item-by-session-key session-key)
                     (cl-find session-key items
                              :key #'omp-ide-manager-item-session-key
                              :test #'equal))))
    (unless target
      (user-error "No manager session %s" session-key))
    (when name
      (let ((directory (omp-ide--project-key
                        (omp-ide-manager-item-directory target)
                        (omp-ide-manager-item-host target))))
        (when (cl-find-if
               (lambda (item)
                 (and (not (equal session-key
                                  (omp-ide-manager-item-session-key item)))
                      (equal name
                             (omp-ide-manager-item-custom-name item))
                      (when-let* ((other-directory
                                   (omp-ide-manager-item-directory item)))
                        (equal directory
                               (omp-ide--project-key
                                other-directory (omp-ide-manager-item-host item))))))
               items)
          (user-error "Session name already used in %s" directory))))
    (when-let* ((session (omp-ide--get-session session-key)))
      (omp-ide--set-session-custom-name session name))
    (let ((session-items
           (cl-remove-if-not
            (lambda (item)
              (equal session-key
                     (omp-ide-manager-item-session-key item)))
            items)))
      (cl-pushnew target session-items :test #'eq)
      (dolist (item session-items)
        (let ((old-suffix (or (omp-ide-manager-item-custom-name item)
                              (omp-ide-manager-item-order item)))
              (new-suffix (or name
                              (omp-ide-manager-item-order item))))
          (setf (omp-ide-manager-item-custom-name item) name
                (omp-ide-manager-item-display-name item)
                (omp-ide-manager--replace-display-suffix
                 (omp-ide-manager-item-display-name item)
                 old-suffix new-suffix)))))
    (omp-ide-manager--save-state)
    (omp-ide-manager-refresh-all)))

(defun omp-ide-manager-rename-at-point ()
  "Prompt for a custom name for the manager item at point."
  (interactive)
  (if-let* ((item (omp-ide-manager--item-at-point)))
      (omp-ide-manager-rename-session
       (omp-ide-manager-item-session-key item)
       (read-string "Session name (empty to clear): "
                    (omp-ide-manager-item-custom-name item)))
    (user-error "No manager session at point")))

(defun omp-ide-manager--toggle-pin-for-session-key (scope session-key)
  "Toggle pin state for SESSION-KEY within SCOPE."
  (when-let* ((item (omp-ide-manager--item-by-session-key scope session-key)))
    (setf (omp-ide-manager-item-pinned item)
          (not (omp-ide-manager-item-pinned item)))
    (omp-ide-manager--set-scope-items
     scope
     (mapcar (lambda (current)
               (if (equal (omp-ide-manager-item-session-key current)
                          session-key)
                   item
                 current))
             (omp-ide-manager--scope-items scope)))
    (omp-ide-manager--save-state)
    (omp-ide-manager--render scope)))

(defun omp-ide-manager-toggle-pin ()
  "Toggle pin state for the item at point."
  (interactive)
  (let ((scope (omp-ide-manager--scope-for-command)))
    (when-let* ((item (omp-ide-manager--item-at-point))
                (session-key (omp-ide-manager-item-session-key item)))
      (omp-ide-manager--toggle-pin-for-session-key scope session-key))))

(defun omp-ide-manager-toggle-current-session-pin ()
  "Toggle pin state for the current active manager session."
  (interactive)
  (let* ((scope (omp-ide-manager--scope-for-command))
         (session-key (or (omp-ide-manager--scope-active-session-key scope)
                          omp-ide-manager--current-session-key)))
    (when session-key
      (omp-ide-manager--toggle-pin-for-session-key scope session-key))))

(defun omp-ide-manager--move-group (scope group-key direction)
  "Move GROUP-KEY by DIRECTION among SCOPE's displayed groups."
  (let* ((groups (mapcar #'car (omp-ide-manager--displayed-groups scope)))
         (index (cl-position group-key groups :test #'equal))
         (target (and index (+ index direction))))
    (when (and index (>= target 0) (< target (length groups)))
      (let ((ordered (copy-sequence groups)))
        (cl-rotatef (nth index ordered) (nth target ordered))
        (omp-ide-manager--store-group-order scope ordered)
        (omp-ide-manager--save-state)
        (omp-ide-manager--render scope)
        t))))

(defun omp-ide-manager--move-group-at-point (direction)
  "Move the project group of the current row by DIRECTION."
  (let ((scope (omp-ide-manager--scope-for-command)))
    (unless (and (eq (plist-get scope :type) 'global)
                 (eq (omp-ide-manager--view scope) 'grouped))
      (user-error "Grouped global view is required"))
    (when-let* ((item (omp-ide-manager--origin-item scope)))
      (omp-ide-manager--move-group
       scope (omp-ide-manager--group-key item) direction))))

(defun omp-ide-manager-move-group-up ()
  "Move the current row's project group up."
  (interactive)
  (omp-ide-manager--move-group-at-point -1))

(defun omp-ide-manager-move-group-down ()
  "Move the current row's project group down."
  (interactive)
  (omp-ide-manager--move-group-at-point 1))

(defun omp-ide-manager--lone-grouped-row-p (scope item)
  "Return non-nil when ITEM is the only displayed row of its group in SCOPE."
  (and (eq (plist-get scope :type) 'global)
       (eq (omp-ide-manager--view scope) 'grouped)
       (let ((key (omp-ide-manager--group-key item)))
         (= 1 (cl-count-if
               (lambda (other) (equal key (omp-ide-manager--group-key other)))
               (omp-ide-manager--scope-items scope))))))

(defun omp-ide-manager--move-row-at-point (direction)
  "Move the current row by DIRECTION, or its group when the row is its only member."
  (let* ((scope (omp-ide-manager--scope-for-command))
         (item (omp-ide-manager--item-at-point))
         (session-key (and item (omp-ide-manager-item-session-key item))))
    (when item
      (if (omp-ide-manager--lone-grouped-row-p scope item)
          (omp-ide-manager--move-group
           scope (omp-ide-manager--group-key item) direction)
        (when-let* ((neighbor (omp-ide-manager--neighbor-in-bucket
                               scope session-key direction)))
          (omp-ide-manager--swap-order scope item neighbor))))))

(defun omp-ide-manager-move-up ()
  "Move the current row up within its pinned bucket, or its lone group."
  (interactive)
  (omp-ide-manager--move-row-at-point -1))

(defun omp-ide-manager-move-down ()
  "Move the current row down within its pinned bucket, or its lone group."
  (interactive)
  (omp-ide-manager--move-row-at-point 1))

(defun omp-ide-manager--capture-layout (session-key)
  "Capture current frame layout for SESSION-KEY.
The frame snapshot includes the manager sidebars, so park their cursors
on the Sessions the frame shows first.  Otherwise the snapshot stores
whichever row the switch left behind, and the next restore lands the
cursor there."
  (omp-ide-manager--park-sidebar-cursors)
  (let* ((previous (gethash session-key omp-ide-manager--layouts))
         (shell (gethash (omp-ide-manager--shell-owner-key session-key)
                         omp-ide-manager--companion-shells))
         (layout
          (list :session-key session-key
                :preset (plist-get previous :preset)
                :companion-kind (plist-get previous :companion-kind)
                :captured-at (float-time)
                :window-state
                (let ((window-persistent-parameters
                       omp-ide-manager--layout-persistent-parameters))
                  (window-state-get (frame-root-window) t))
                :selected-buffer-name (buffer-name (window-buffer (selected-window)))))
         (session-buffer (omp-ide-manager--session-buffer session-key)))
    (when (or (and (buffer-live-p shell) (get-buffer-window shell (selected-frame)))
              (and (not (buffer-live-p shell)) (plist-get previous :shell-buffer-name)))
      (setq layout (plist-put layout :shell-buffer shell)
            layout (plist-put layout :shell-buffer-name
                              (if (buffer-live-p shell)
                                  (buffer-name shell)
                                (plist-get previous :shell-buffer-name)))))
    (when (omp-ide-manager--session-host session-key)
      (setq layout
            (plist-put layout :terminal-buffer-name
                       (and (buffer-live-p session-buffer) (buffer-name session-buffer))))
      (when (featurep 'omp-ide-remote-project)
        (let ((current-view (omp-ide-remote-project-surviving-view
                             session-key session-buffer)))
          (when-let* ((view
                       (or current-view
                           (let ((intent (frame-parameter
                                          nil 'omp-ide-manager-remote-project-display)))
                             (and (equal session-key (plist-get intent :session-key))
                                  (eq session-buffer (plist-get intent :attachment))
                                  (plist-get intent :view)))))
                      ((not (eq view shell)))
                      ((get-buffer-window view (selected-frame))))
            ;; Persist no window snapshot that contains an obsolete Project view.
            (unless (eq view current-view)
              (setq layout (plist-put layout :window-state nil)))
            (setq layout (plist-put layout :project-view-buffer view)
                  layout (plist-put layout :project-view-name (buffer-name view)))))))
    layout))

(defun omp-ide-manager-magit-status-buffer (directory)
  "Return the magit status buffer for DIRECTORY, or a Dired buffer without magit."
  (if (fboundp 'magit-status-setup-buffer)
      (magit-status-setup-buffer directory)
    (dired-noselect directory)))

(defun omp-ide-manager--open-status-buffer (directory)
  "Return the status buffer for DIRECTORY.
Call `omp-ide-manager-status-buffer-function' and fall back to
Dired when it fails or returns a non-buffer."
  (let ((buffer (condition-case nil
                    (save-window-excursion
                      (funcall omp-ide-manager-status-buffer-function
                               directory))
                  (error nil))))
    (if (buffer-live-p buffer)
        buffer
      (dired-noselect directory))))

(defun omp-ide-manager--shell-owner-key (session-key)
  "Resolve SESSION-KEY's legacy local directory before shell ownership lookup."
  (if-let* ((session
             (or (omp-ide--get-session session-key)
                 (and (stringp session-key)
                      (file-name-absolute-p session-key)
                      (not (file-remote-p session-key))
                      (omp-ide--preferred-session session-key)))))
      (omp-ide-session-id session)
    session-key))

(defun omp-ide-manager--owned-companion-shell (session-key)
  "Return SESSION-KEY's exact live companion shell, or nil."
  (let ((buffer (gethash (omp-ide-manager--shell-owner-key session-key)
                         omp-ide-manager--companion-shells)))
    (and (omp-ide-session--companion-shell-live-p buffer) buffer)))

(defun omp-ide-manager--companion-shell (session-key request)
  "Return SESSION-KEY's shell, creating only when REQUEST permits it."
  (let* ((owner (omp-ide-manager--shell-owner-key session-key))
         (session (omp-ide--get-session owner))
         (owned (gethash owner omp-ide-manager--companion-shells)))
    (unless session
      (user-error "Session %s is no longer available" session-key))
    (cond
     ((omp-ide-session--companion-shell-live-p owned) owned)
     ((not (plist-get request :allow-create))
      (user-error "Companion shell is missing or exited. Press R with a shell preset to replace it"))
     (t
      (let* ((frame (selected-frame))
             (attachment (omp-ide-manager--session-buffer owner))
             (directory (omp-ide-session-directory session))
             (host (omp-ide-session-host session))
             (created
              (omp-ide-session--create-companion-shell
               (plist-get request :directory) (format "*oi-shell:%s*" owner))))
        (unless (and (eq session (omp-ide--get-session owner))
                     (eq attachment (omp-ide-manager--session-buffer owner))
                     (equal directory (omp-ide-session-directory session))
                     (equal host (omp-ide-session-host session))
                     (frame-live-p frame)
                     (equal (plist-get request :epoch)
                            (or (frame-parameter
                                 frame 'omp-ide-manager-remote-project-epoch)
                                0)))
          (user-error "Layout changed during startup. The ordinary shell remains in %s"
                      (buffer-name created)))
        (puthash owner created omp-ide-manager--companion-shells))))))

(defun omp-ide-manager--layout-companion-buffer (session-key request)
  "Return SESSION-KEY's companion using the captured REQUEST."
  (let ((directory (plist-get request :directory)))
    (pcase (plist-get request :companion-kind)
      ('git
       (let ((omp-ide-manager-status-buffer-function
              (plist-get request :provider)))
         (omp-ide-manager--open-status-buffer directory)))
      ('dired
       (unless (file-accessible-directory-p directory)
         (user-error "Session directory is not accessible: %s" directory))
       (dired-noselect directory))
      ('shell
       (omp-ide-manager--companion-shell session-key request)))))

(defun omp-ide-manager--restore-layout (session-key)
  "Restore SESSION-KEY's layout with exact current owned buffers."
  (let* ((layout (gethash session-key omp-ide-manager--layouts))
         (window-state (plist-get layout :window-state))
         (remote (omp-ide-manager--session-host session-key))
         (session-buffer (omp-ide-manager--session-buffer session-key))
         (saved-view (plist-get layout :project-view-buffer))
         (current-view (and (featurep 'omp-ide-remote-project)
                            (omp-ide-remote-project-surviving-view
                             session-key session-buffer)))
         (enabled (and remote
                       (omp-ide-manager--remote-project-enabled-p session-key)))
         (shell (gethash (omp-ide-manager--shell-owner-key session-key)
                         omp-ide-manager--companion-shells))
         (shell-name (plist-get layout :shell-buffer-name))
         (selected-name (plist-get layout :selected-buffer-name))
         replacements)
    (when (and window-state
               (or (not remote) (buffer-live-p session-buffer))
               (or (null saved-view)
                   (and enabled (buffer-live-p saved-view) (eq saved-view current-view))))
      (when-let* ((remote) (old-name (plist-get layout :terminal-buffer-name)))
        (push (cons old-name (buffer-name session-buffer)) replacements))
      (when-let* ((saved-view) (old-name (plist-get layout :project-view-name)))
        (push (cons old-name (buffer-name saved-view)) replacements))
      (when shell-name
        (push (cons shell-name
                    (if (buffer-live-p shell)
                        (buffer-name shell)
                      (unless (buffer-live-p session-buffer)
                        (user-error "The saved shell is missing and its Agent is unavailable"))
                      (buffer-name session-buffer)))
              replacements))
      (when replacements
        (setq window-state (cl-sublis replacements window-state :test #'equal)
              selected-name (or (cdr (assoc selected-name replacements)) selected-name)))
      (omp-ide-manager--advance-layout-epoch)
      (window-state-put window-state (frame-root-window) 'safe)
      (setq omp-ide-manager--current-session-key session-key)
      ;; A layout captured while the manager sidebar was selected (slot
      ;; keys, Avy switch) must not hand focus back to the sidebar.
      (let* ((selected-buffer (and selected-name (get-buffer selected-name)))
             (target-window
              (or (and selected-buffer
                       (not (with-current-buffer selected-buffer
                              (derived-mode-p 'omp-ide-manager-mode)))
                       (get-buffer-window selected-buffer))
                  (and session-buffer (get-buffer-window session-buffer))
                  (and remote (omp-ide--show-session-buffer session-buffer)))))
        (when target-window (select-window target-window))
        (when enabled
          (omp-ide-manager--set-remote-project-frame-intent
           session-key session-buffer
           (and current-view (get-buffer-window current-view) current-view)
           (and current-view (get-buffer-window current-view))))
        (when (and (or shell-name (eq (plist-get layout :companion-kind) 'shell))
                   (not (omp-ide-session--companion-shell-live-p shell)))
          (message "Companion shell is missing or exited. Press R with a shell preset to replace it"))
        target-window))))

(defun omp-ide-manager--session-active-file (session-key)
  "Return the selected active file for a local SESSION-KEY."
  (unless (omp-ide-manager--session-host session-key)
    (let* ((project-root
            (file-name-as-directory
             (expand-file-name
              (omp-ide-manager--session-directory session-key))))
           (buffer (window-buffer (selected-window)))
           (file (buffer-local-value 'buffer-file-name buffer)))
      (when (and (stringp file)
                 (ignore-errors
                   (file-in-directory-p (expand-file-name file) project-root)))
        (expand-file-name file)))))

(defun omp-ide-manager--sync-treemacs-to-session (session-key)
  "Sync visible Treemacs state to a local SESSION-KEY."
  (unless (omp-ide-manager--session-host session-key)
    (let ((project-root
           (file-name-as-directory
            (expand-file-name
             (omp-ide-manager--session-directory session-key))))
          (active-file (omp-ide-manager--session-active-file session-key)))
      (let ((default-directory project-root))
        (cond
         ((fboundp 'treemacs-add-and-display-current-project-exclusively)
          (ignore-errors
            (treemacs-add-and-display-current-project-exclusively)))
         ((fboundp 'treemacs-display-current-project-exclusively)
          (ignore-errors
            (treemacs-display-current-project-exclusively)))
         ((fboundp 'treemacs-add-and-display-current-project)
          (ignore-errors
            (treemacs-add-and-display-current-project)))))
      (when (and active-file
                 (fboundp 'treemacs-find-file))
        (condition-case nil
            (treemacs-find-file active-file)
          (wrong-number-of-arguments
           (ignore-errors
             (with-current-buffer (or (get-file-buffer active-file)
                                      (find-file-noselect active-file))
               (treemacs-find-file))))
          (error nil))))))

(defun omp-ide-manager--record-remote-project-display
    (session-key attachment frame view-buffer view-window)
  "Record SESSION-KEY's displayed companion without reusing the old request."
  (let* ((request
          (copy-sequence
           (plist-get (frame-parameter frame 'omp-ide-manager-remote-project-display)
                      :layout-request)))
         (shell-p (eq (plist-get request :companion-kind) 'shell)))
    (omp-ide-manager--advance-layout-epoch frame)
    (setq request (plist-put request :epoch
                             (frame-parameter frame 'omp-ide-manager-remote-project-epoch)))
    (setq request (plist-put request :allow-create nil))
    (omp-ide-manager--set-remote-project-frame-intent
     session-key attachment view-buffer view-window frame request)
    (if shell-p
        (puthash (omp-ide-manager--shell-owner-key session-key)
                 view-buffer omp-ide-manager--companion-shells)
      (omp-ide-remote-project-record-display
       session-key attachment view-buffer))
    (let ((layout (copy-sequence (gethash session-key omp-ide-manager--layouts))))
      (setq layout (plist-put layout :preset (plist-get request :preset))
            layout (plist-put layout :companion-kind (plist-get request :companion-kind))
            layout (plist-put layout :captured-at (float-time)))
      (when shell-p
        (setq layout (plist-put layout :shell-buffer view-buffer)
              layout (plist-put layout :shell-buffer-name (buffer-name view-buffer))))
      (puthash session-key layout omp-ide-manager--layouts))))

(defun omp-ide-manager--remote-layout-request-current-p
    (session-key attachment frame request)
  "Return non-nil when REQUEST still owns SESSION-KEY's layout on FRAME.
Check the exact SESSION-KEY, its ATTACHMENT, the admitted host, a live
FRAME, and REQUEST's identity against FRAME's current layout epoch.  A
Session directory move does not invalidate REQUEST; only a layout
reset replaces it.  A remote worker calls this before adopting or
displaying any remote result, including before starting a companion
shell."
  (and
   request
   (frame-live-p frame)
   (omp-ide-manager--remote-project-enabled-p session-key)
   (eq attachment (omp-ide-manager--session-buffer session-key))
   (omp-ide-remote-project-display-allowed-p session-key attachment)
   (let ((intent (frame-parameter
                  frame 'omp-ide-manager-remote-project-display)))
     (and (equal session-key (plist-get intent :session-key))
          (eq attachment (plist-get intent :attachment))
          (eq request (plist-get intent :layout-request))
          (equal (plist-get request :epoch) (plist-get intent :epoch))
          (equal (plist-get request :epoch)
                 (or (frame-parameter frame 'omp-ide-manager-remote-project-epoch) 0))))))

(defun omp-ide-manager--display-remote-project-view
    (session-key attachment frame view-buffer &optional request)
  "Display the captured companion VIEW-BUFFER without changing keyboard focus.
REQUEST identifies SESSION-KEY's exact ATTACHMENT and layout on FRAME.
A replay uses FRAME's current request.  Adopt a shell only after display.
Return t once displayed, or `skipped' when the Agent window is narrower
than `omp-ide-manager-companion-min-width'.  A skip is final:
preparing the view again would meet the same width."
  (when (frame-live-p frame)
    (let* ((request
            (or request
                (plist-get (frame-parameter frame 'omp-ide-manager-remote-project-display)
                           :layout-request)))
           (shell-p (eq (plist-get request :companion-kind) 'shell))
           (selected (selected-window))
           created-window displayed)
      (when (and (buffer-live-p view-buffer)
                 (or (not shell-p)
                     (and (omp-ide-session--companion-shell-live-p view-buffer)
                          (or (plist-get request :allow-create)
                              (eq view-buffer
                                  (omp-ide-manager--owned-companion-shell session-key)))))
                 (omp-ide-manager--remote-layout-request-current-p
                  session-key attachment frame request))
        (if-let* (((not (get-buffer-window view-buffer frame)))
                  (terminal-window (get-buffer-window attachment frame))
                  ((not (omp-ide-manager--companion-fits-p terminal-window))))
            (progn
              ;; Every switch to the Session replays a surviving view or
              ;; shell, so a skipped view stays silent.  A skipped shell is
              ;; otherwise hidden, so name it once per shell buffer.
              (when (and shell-p
                         (not (buffer-local-value
                               'omp-ide-manager--narrow-shell-noted view-buffer)))
                (with-current-buffer view-buffer
                  (setq omp-ide-manager--narrow-shell-noted t))
                (message "Agent window narrower than %d columns. The ordinary shell remains in %s"
                         omp-ide-manager-companion-min-width
                         (buffer-name view-buffer)))
              (setq displayed 'skipped))
          (condition-case err
              (let ((view-window
                     (or (get-buffer-window view-buffer frame)
                         (let ((terminal-window (get-buffer-window attachment frame)))
                           (unless (and (window-live-p terminal-window)
                                        (not (window-parameter terminal-window 'window-side)))
                             (user-error "The Agent has no ordinary window for its companion"))
                           (setq created-window
                                 (split-window terminal-window nil
                                               (plist-get request :companion-side)))))))
                (unless (omp-ide-manager--remote-layout-request-current-p
                         session-key attachment frame request)
                  (user-error "The layout changed before companion display"))
                (when created-window
                  (set-window-buffer view-window view-buffer))
                (unless (omp-ide-manager--remote-layout-request-current-p
                         session-key attachment frame request)
                  (user-error "The layout changed before companion adoption"))
                (omp-ide-manager--record-remote-project-display
                 session-key attachment frame view-buffer view-window)
                (setq displayed t))
            (error
             (when (window-live-p created-window)
               (delete-window created-window))
             (message "Cannot display companion: %s. Press R to retry%s"
                      (error-message-string err)
                      (if (and shell-p (buffer-live-p view-buffer))
                          (format ". The ordinary shell remains in %s" (buffer-name view-buffer))
                        ""))))))
      (when (window-live-p selected) (select-window selected))
      displayed)))

(defun omp-ide-manager--build-default-layout
    (session-key &optional scope request)
  "Apply SESSION-KEY's REQUEST in SCOPE and return the Agent window."
  (let* ((scope (or scope '(:type global)))
         (session-buffer (omp-ide-manager--session-buffer session-key))
         (request (or request
                      (omp-ide-manager--make-layout-request session-key nil t)))
         (remote (omp-ide-manager--session-host session-key))
         (project-enabled (omp-ide-manager--remote-project-enabled-p session-key))
         window)
    (unless (buffer-live-p session-buffer)
      (omp-ide-manager-refresh)
      (user-error "No live session buffer for %s" session-key))
    (omp-ide-manager--advance-layout-epoch)
    (setq request
          (plist-put request :epoch
                     (frame-parameter nil 'omp-ide-manager-remote-project-epoch)))
    (if (and remote (not project-enabled))
        (setq window (omp-ide--show-session-buffer session-buffer))
      (when-let* ((old-window (get-buffer-window session-buffer))
                  ((window-parameter old-window 'window-side)))
        (delete-window old-window))
      (select-window (omp-ide-manager--content-window))
      (delete-other-windows)
      (setq window (selected-window))
      (set-window-buffer window session-buffer)
      (cond
       (remote
        (omp-ide-manager--set-remote-project-frame-intent
         session-key session-buffer nil nil nil request))
       ((not (omp-ide-manager--companion-fits-p window))
        (message "Window narrower than %d columns: no companion opened"
                 omp-ide-manager-companion-min-width))
       (t
        (let (companion-window)
          (condition-case err
              (progn
                (setq companion-window
                      (split-window window nil (plist-get request :companion-side)))
                (set-window-buffer
                 companion-window
                 (omp-ide-manager--layout-companion-buffer session-key request)))
            (error
             (when (window-live-p companion-window)
               (delete-window companion-window))
             (message "Cannot open companion: %s. Press R to retry"
                      (error-message-string err))))))))
    (let ((layout (list :preset (plist-get request :preset)
                        :companion-kind (plist-get request :companion-kind)
                        :captured-at (float-time)))
          (shell (gethash (omp-ide-manager--shell-owner-key session-key)
                          omp-ide-manager--companion-shells)))
      (when (and (buffer-live-p shell) (get-buffer-window shell (selected-frame)))
        (setq layout (plist-put layout :shell-buffer shell)
              layout (plist-put layout :shell-buffer-name (buffer-name shell))))
      (puthash session-key layout omp-ide-manager--layouts))
    (setq omp-ide-manager--current-session-key session-key)
    (omp-ide-manager--set-scope-active-session-key scope session-key)
    (omp-ide-manager--save-state)
    (omp-ide-manager--show-sidebar scope)
    (select-window window)
    window))

(defun omp-ide-manager--ensure-live-target (session-key &optional _scope)
  "Return non-nil for a live SESSION-KEY, with guidance for disconnected targets."
  (if (or (member session-key (omp-ide-manager--live-session-keys))
          (buffer-live-p (omp-ide-manager--session-buffer session-key)))
      t
    (let* ((item (omp-ide-manager--item-by-session-key session-key))
           (host (and item (omp-ide-manager-item-host item))))
      (cond
       ((not (and item (omp-ide-manager-item-zmx-name item)))
        (omp-ide-manager-refresh)
        nil)
       ((and host (not (member host omp-ide-remote-hosts)))
        (user-error "Host %s is disconnected. Restore it in `omp-ide-remote-hosts' before reattach" host))
       (omp-ide-manager-auto-reattach
        (and (omp-ide--reattach-target session-key) t))
       (host
        (user-error "Remote target on %s is disconnected. Press c to reattach" host))
       (t
        (user-error "Session is disconnected. Press c to reattach"))))))

(defun omp-ide-manager--reset-session-idle-state (session-key)
  "Clear idle state and acknowledge results for SESSION-KEY.
Explicit manager actions apply even when output-idle monitoring is disabled."
  (when-let* ((session-buffer (omp-ide-manager--session-buffer session-key)))
    (with-current-buffer session-buffer
      (omp-ide-session-idle-clear-state t)
      t)))

(defun omp-ide-manager-clear-all-idle-state ()
  "Clear idle state and acknowledge results for every live session.
Return the number of sessions cleared."
  (interactive)
  (let ((count 0))
    (dolist (session-key (omp-ide-manager--live-session-keys) count)
      (when (omp-ide-manager--reset-session-idle-state session-key)
        (cl-incf count)))))

(defun omp-ide-manager-switch-to-session (session-key &optional keep-manager-focus scope)
  "Switch the current frame to SESSION-KEY.

When KEEP-MANAGER-FOCUS is non-nil, reselect the manager window after the
session layout is updated."
  (interactive)
  (when (omp-ide-manager--session-host session-key)
    (setq scope '(:type global))
    (omp-ide-manager--set-scope-selected-session-key scope session-key)
    (omp-ide-manager--save-state))
  (unless (omp-ide-manager--ensure-live-target session-key scope)
    (user-error "No live session buffer for %s" session-key))
  (omp-ide-manager--note-focus-activation session-key)
  (omp-ide--touch-session session-key)
  (let* ((layout (gethash session-key omp-ide-manager--layouts))
         (scope (or scope (omp-ide-manager--scope-for-command)))
         (visible-sidebar-scopes
          (omp-ide-manager--visible-sidebar-scopes))
         (new-attachment (not (omp-ide-manager--session-managed-p session-key)))
         (first-managed-switch
          (and (not layout) new-attachment))
         (omp-ide-manager--command-scope
          (or scope (omp-ide-manager--scope-for-command))))
    (omp-ide-manager--record-switch-history scope session-key)
    (when omp-ide-manager--current-session-key
      (puthash omp-ide-manager--current-session-key
               (omp-ide-manager--capture-layout
                omp-ide-manager--current-session-key)
               omp-ide-manager--layouts)
      (omp-ide-manager--save-state))
    (let ((target-window
           (if first-managed-switch
               (omp-ide-manager--build-default-layout session-key scope)
             (or (condition-case err
                     (omp-ide-manager--restore-layout session-key)
                   (error
                    (message "Cannot restore saved layout: %s. Press R to reset"
                             (error-message-string err))
                    nil))
                 (and (not (or (eq (plist-get layout :companion-kind) 'shell)
                               (plist-get layout :shell-buffer-name)))
                      (omp-ide-manager--build-default-layout session-key scope))
                 (let ((window (omp-ide-manager--content-window)))
                   (omp-ide-manager--advance-layout-epoch)
                   (setq omp-ide-manager--current-session-key session-key)
                   (set-window-buffer window (omp-ide-manager--session-buffer session-key))
                   (when (omp-ide-manager--session-host session-key)
                     (omp-ide-manager--set-remote-project-frame-intent
                      session-key (omp-ide-manager--session-buffer session-key) nil nil))
                   window)))))
      (let* ((preferred-window (if (window-live-p target-window)
                                   target-window
                                 (selected-window)))
             (preferred-buffer (window-buffer preferred-window)))
        (omp-ide-manager--set-scope-active-session-key scope session-key)
        (omp-ide-manager--save-state)
        (omp-ide-manager--mark-session-managed session-key)
        (omp-ide-manager--reset-session-idle-state session-key)
        (omp-ide-manager--adopt-visible-sidebars visible-sidebar-scopes)
        (omp-ide-manager--restore-visible-sidebars visible-sidebar-scopes)
        (when (omp-ide-manager--treemacs-window)
          (omp-ide-manager--sync-treemacs-to-session session-key))
        (omp-ide-manager--refresh-sidebar-state scope nil)
        (unless (window-live-p preferred-window)
          (setq preferred-window
                (or (get-buffer-window preferred-buffer (selected-frame))
                    (get-buffer-window
                     (omp-ide-manager--session-buffer session-key) (selected-frame)))
                target-window preferred-window))
        (if keep-manager-focus
            (when-let* ((window (omp-ide-manager--sidebar-window scope)))
              (select-window window)
              (omp-ide-manager--sync-point-to-session-key scope session-key))
          (when (window-live-p preferred-window)
            (select-window preferred-window))))
      (let ((displayed
             (when-let* (((featurep 'omp-ide-remote-project))
                         ((omp-ide-manager--remote-project-enabled-p session-key))
                         (attachment (omp-ide-manager--session-buffer session-key))
                         (view (omp-ide-remote-project-surviving-view
                                session-key attachment))
                         ((omp-ide-remote-project-display-allowed-p
                           session-key attachment)))
               (omp-ide-manager--display-remote-project-view
                session-key attachment (selected-frame) view))))
        (cond
         (first-managed-switch
          (omp-ide-manager--maybe-prepare-remote-project
           session-key
           (omp-ide-manager--session-buffer session-key)
           (selected-frame)
           'first-display))
         ;; A displayed surviving view already satisfies the reattach.  A
         ;; second worker would redisplay it later over whatever buffer the
         ;; user put in that window meanwhile.
         ((and new-attachment (not displayed)
               (omp-ide-manager--session-host session-key))
          (omp-ide-manager--maybe-prepare-remote-project
           session-key (omp-ide-manager--session-buffer session-key)
           (selected-frame) 'reattach))
         ((and
           (omp-ide-manager--remote-project-enabled-p
            session-key)
           (featurep 'omp-ide-remote-project)
           (omp-ide-remote-project-needs-replacement-p
            session-key
            (omp-ide-manager--session-buffer session-key)))
          (omp-ide-manager--maybe-prepare-remote-project
           session-key
           (omp-ide-manager--session-buffer session-key)
           (selected-frame)
           'replacement))))
      target-window)))

(defun omp-ide-manager-reset-layout (session-key &optional keep-manager-focus scope)
  "Reset SESSION-KEY to the default manager layout.

When KEEP-MANAGER-FOCUS is non-nil, reselect the manager window after the
default layout is rebuilt."
  (interactive)
  (when (omp-ide-manager--session-host session-key)
    (setq scope '(:type global)))
  (unless (omp-ide-manager--ensure-live-target session-key scope)
    (user-error "No live session buffer for %s" session-key))
  (omp-ide-manager--note-focus-activation session-key)
  (let* ((request (omp-ide-manager--make-layout-request session-key nil t))
         (scope (or scope (omp-ide-manager--scope-for-command)))
         (visible-sidebar-scopes
          (omp-ide-manager--visible-sidebar-scopes))
         (omp-ide-manager--command-scope
          (or scope (omp-ide-manager--scope-for-command))))
    (omp-ide--touch-session session-key)
    (when (and omp-ide-manager--current-session-key
               (not (equal omp-ide-manager--current-session-key session-key)))
      (puthash omp-ide-manager--current-session-key
               (omp-ide-manager--capture-layout
                omp-ide-manager--current-session-key)
               omp-ide-manager--layouts))
    (remhash session-key omp-ide-manager--layouts)
    (omp-ide-manager--save-state)
    (let ((target-window
           (omp-ide-manager--build-default-layout session-key scope request)))
      (let ((preferred-window (if (window-live-p target-window)
                                  target-window
                                (selected-window))))
        (omp-ide-manager--set-scope-active-session-key scope session-key)
        (omp-ide-manager--save-state)
        (omp-ide-manager--mark-session-managed session-key)
        (omp-ide-manager--reset-session-idle-state session-key)
        (omp-ide-manager--adopt-visible-sidebars visible-sidebar-scopes)
        (omp-ide-manager--refresh-sidebar-state scope nil)
        (when (omp-ide-manager--treemacs-window)
          (omp-ide-manager--sync-treemacs-to-session session-key))
        (if keep-manager-focus
            (omp-ide-manager-focus)
          (when (window-live-p preferred-window)
            (select-window preferred-window))))
      (omp-ide-manager--maybe-prepare-remote-project
       session-key
       (omp-ide-manager--session-buffer session-key)
       (selected-frame)
       'reset)
      (when-let* ((host (omp-ide-manager--session-host session-key)))
        (omp-ide-manager--cancel-remote-metadata host)
        (omp-ide-manager-refresh-remote-metadata host))
      target-window)))

(defun omp-ide-manager-switch-at-point ()
  "Switch to the session on the current row."
  (interactive)
  (when-let* ((item (omp-ide-manager--item-at-point)))
    (omp-ide-manager-switch-to-session
     (omp-ide-manager-item-session-key item))))

(defun omp-ide-manager-avy-switch ()
  "Select a visible manager row with Avy and focus its session."
  (interactive)
  (unless (derived-mode-p 'omp-ide-manager-mode)
    (user-error "Select a OI Manager window first"))
  (let ((avy-action nil))
    (avy-with omp-ide-manager-avy-switch
              (let ((avy-all-windows nil)
                    (current-prefix-arg nil)
                    (avy-dispatch-alist nil))
                (avy-jump "."
                          :pred
                          (lambda ()
                            (get-text-property
                             (match-beginning 0)
                             'omp-ide-manager-session-name-start))
                          :action
                          (lambda (position)
                            (goto-char position)
                            (omp-ide-manager-switch-at-point)))))))

(defun omp-ide-manager-avy-switch-all-or-refresh ()
  "In the focused view, pick any Session with Avy, then go back to it.
The sidebar shows every Session for the pick, and the focused view
returns after the switch or a quit.  With the focused view off, run
`omp-ide-manager-refresh'."
  (interactive)
  (if (not omp-ide-manager-focused-view)
      (call-interactively #'omp-ide-manager-refresh)
    (unwind-protect
        (let ((omp-ide-manager-focused-view nil))
          (omp-ide-manager--refresh-sidebar-state)
          (omp-ide-manager-avy-switch))
      (omp-ide-manager--refresh-sidebar-state))))

(defun omp-ide-manager-switch-at-mouse (event)
  "Switch to the session clicked by mouse EVENT."
  (interactive "e")
  (mouse-set-point event)
  (omp-ide-manager-switch-at-point))

(defun omp-ide-manager-switch-at-point-preserve-focus ()
  "Switch to the session on the current row and keep focus in the manager."
  (interactive)
  (when-let* ((item (omp-ide-manager--item-at-point)))
    (omp-ide-manager-switch-to-session
     (omp-ide-manager-item-session-key item)
     t)))

(defun omp-ide-manager-reattach-at-point ()
  "Explicitly reattach the selected remembered zmx target."
  (interactive)
  (let ((item (or (omp-ide-manager--item-at-point)
                  (user-error "No manager session at point"))))
    (unless (omp-ide-manager-item-zmx-name item)
      (user-error "Session is not zmx-backed"))
    (omp-ide--reattach-session
     (omp-ide-manager-item-session-key item))))

(defun omp-ide-manager-stop-at-point ()
  "Request confirmed Stop for the exact selected Session ID."
  (interactive)
  (let ((item (or (omp-ide-manager--item-at-point)
                  (user-error "No manager session at point"))))
    (omp-ide-stop (omp-ide-manager-item-session-key item))))

(defun omp-ide-manager-cancel-project-view-at-point ()
  "Cancel the pending remote Project-view attempt at point."
  (interactive)
  (let* ((item
          (or
           (omp-ide-manager--item-at-point)
           (user-error "No manager session at point")))
         (session-key
          (omp-ide-manager-item-session-key item))
         (attachment
          (omp-ide-manager--session-buffer session-key)))
    (unless
        (and
         (featurep 'omp-ide-remote-project)
         (buffer-live-p attachment)
         (omp-ide-remote-project-cancel
          session-key attachment))
      (user-error
       "No pending Project view for %s" session-key))
    (message
     "Canceled the pending Project view for %s" session-key)))

(defun omp-ide-manager--remote-project-cleanup-siblings
    (session-key)
  "Return known local sharing evidence except for SESSION-KEY."
  (let (siblings seen)
    (dolist (item omp-ide-manager--items)
      (let ((other
             (omp-ide-manager-item-session-key item)))
        (when
            (and
             (not (equal other session-key))
             (not (member other seen))
             (omp-ide-manager-item-live-p item)
             (omp-ide-manager-item-host item))
          (push other seen)
          (push
           (list
            :session-id other
            :host
            (omp-ide-manager-item-host item)
            :worktree-path
            (plist-get
             (omp-ide-manager-item-group-metadata item)
             :worktree-path)
            :live-p t)
           siblings))))
    siblings))

(defun omp-ide-manager-disconnect-at-point ()
  "Disconnect the zmx-backed Session at point and keep its row.
The Agent keeps running, and \\`c' reattaches the row.  See
`omp-ide-disconnect'."
  (interactive)
  (let* ((item (or (omp-ide-manager--item-at-point)
                   (user-error "No manager session at point")))
         (session-key (omp-ide-manager-item-session-key item))
         (scope (omp-ide-manager--scope-for-command)))
    (omp-ide-disconnect session-key)
    (omp-ide-manager--sync-point-to-session-key scope session-key)))

(defun omp-ide-manager-detach-at-point ()
  "Detach the zmx-backed session at point and remove its manager row.
Remove disconnected rows without contacting zmx or the host.
Leave the zmx session and its agent process unchanged."
  (interactive)
  (let* ((item
          (or
           (omp-ide-manager--item-at-point)
           (user-error "No manager session at point")))
         (session-key
          (omp-ide-manager-item-session-key item))
         (session
          (omp-ide--get-session session-key))
         (host
          (or
           (and session
                (omp-ide-session-host session))
           (omp-ide-manager-item-host item)))
         (buffer
          (omp-ide-manager--session-buffer session-key))
         (zmx-name
          (if session
              (omp-ide-session-zmx-name session)
            (omp-ide-manager-item-zmx-name item)))
         (scope
          (omp-ide-manager--scope-for-command))
         (keys
          (omp-ide-manager--visible-session-keys scope))
         (index
          (cl-position session-key keys :test #'equal))
         (survivor
          (and
           index
           (or
            (nth (1+ index) keys)
            (nth (1- index) keys))))
         cleanup-snapshot)
    (unless (or session (omp-ide-manager-item-zmx-name item))
      (user-error "Session no longer exists"))
    (when-let* ((pending
                 (and
                  host
                  (omp-ide--remote-target-pending-reason
                   session-key))))
      (user-error
       "Cannot detach %s on %s. %s is already in progress"
       zmx-name host pending))
    (unless zmx-name
      (user-error "Session is not zmx-backed"))
    (when
        (and
         host
         (featurep 'omp-ide-remote-project))
      (setq
       cleanup-snapshot
       (omp-ide-remote-project-cleanup-snapshot
        session-key buffer host
        (omp-ide-manager--remote-project-cleanup-siblings
         session-key))))
    (cond
     ((buffer-live-p buffer)
      (kill-buffer buffer))
     (session
      (omp-ide--cleanup-on-exit session-key)))
    (when (buffer-live-p buffer)
      (user-error "Detach did not close the Session buffer"))
    (when cleanup-snapshot
      (omp-ide-remote-project-cleanup
       cleanup-snapshot))
    (omp-ide-manager-session-ended session-key t)
    (when
        (member
         survivor
         (omp-ide-manager--visible-session-keys scope))
      (omp-ide-manager--sync-point-to-session-key
       scope survivor))
    (if host
        (message
         "Detached zmx session %s on %s" zmx-name host)
      (message "Detached zmx session %s" zmx-name))))

(defun omp-ide-manager-start-session-at-point (&optional arg)
  "Start and switch to a sibling session for the row or repo scope at point.
With prefix ARG, select the CLI for a local launch.
A plain launch on a remote row starts a sibling Agent in that exact Worktree."
  (interactive (list current-prefix-arg))
  (let* ((item (omp-ide-manager--item-at-point))
         (scope (omp-ide-manager--scope-for-command))
         (directory (or (and item
                             (omp-ide-manager-item-directory item))
                        (and (eq (plist-get scope :type) 'repo)
                             (plist-get scope :git-root))
                        (user-error "No manager session at point")))
         (host (and item
                    (omp-ide-manager--session-host
                     (omp-ide-manager-item-session-key item)))))
    (if host
        (if arg
            (user-error "Remote sibling launch does not use local CLI options")
          (let* ((omp-ide--suppress-initial-display t)
                 (session
                  (omp-ide--start-remote-sibling-session host directory)))
            (omp-ide-manager-switch-to-session
             (omp-ide-session-id session) nil scope)))
      (let* ((directory (file-name-as-directory (expand-file-name directory)))
             (omp-ide--suppress-initial-display t)
             (omp-ide--session-cli-type
              (unless arg omp-ide--session-cli-type))
             (omp-ide-cli-path
              (omp-ide--transient-cli-path arg))
             (omp-ide-cli-extra-flags
              (omp-ide--transient-launch-flags nil)))
        (when-let* ((session (omp-ide--start-session
                              nil nil directory t)))
          (omp-ide-manager-switch-to-session
           (omp-ide-session-id session) nil scope))))))

(defun omp-ide-manager-fork-at-point ()
  "Fork the Oh My Pi session at point, like `/fork spawn' typed in it.
Send a `pi:action;fork-spawn' packet to the row's terminal.  The
draft in that terminal stays unchanged.  The new session B arrives
through the spawn announcement, the same as a typed `/fork spawn'.
Local and remote rows use the same path."
  (interactive)
  (let* ((item (or (omp-ide-manager--item-at-point)
                   (user-error "No manager session at point")))
         (buffer (omp-ide-manager--session-buffer
                  (omp-ide-manager-item-session-key item))))
    ;; The helper returns a local Session's buffer even when its process is dead.
    (unless (and (buffer-live-p buffer)
                 (process-live-p (get-buffer-process buffer)))
      (user-error "Session is disconnected. Press c to reconnect first"))
    (with-current-buffer buffer
      (unless (eq omp-ide--session-cli-type 'omp)
        (user-error "Only Oh My Pi sessions can fork"))
      (omp-ide-session-send-omp-packet "action" "fork-spawn"))
    (message "Fork request sent to %s"
             (omp-ide-manager-item-display-name item))))

(defun omp-ide-manager-reset-layout-at-point ()
  "Reset the selected session to the default manager layout."
  (interactive)
  (when-let* ((item (omp-ide-manager--item-at-point)))
    (omp-ide-manager-reset-layout
     (omp-ide-manager-item-session-key item))))

(defun omp-ide-manager-switch-by-slot-preserve-focus (slot)
  "Switch to visible SLOT and keep focus in the manager."
  (let ((scope (omp-ide-manager--scope-for-command)))
    (when-let* ((item (nth (1- slot)
                           (seq-take (omp-ide-manager--displayed-items scope) 10)))
                (session-key (omp-ide-manager-item-session-key item)))
      (omp-ide-manager--sync-point-to-session-key scope session-key)
      (omp-ide-manager-switch-to-session session-key t scope))))

(defun omp-ide-manager-switch-by-slot (slot)
  "Switch to visible SLOT."
  (interactive "nSlot: ")
  (let ((scope (omp-ide-manager--scope-for-command)))
    (when-let* ((item (nth (1- slot)
                           (seq-take (omp-ide-manager--displayed-items scope) 10)))
                (session-key (omp-ide-manager-item-session-key item)))
      (omp-ide-manager--sync-point-to-session-key scope session-key)
      (omp-ide-manager-switch-to-session session-key nil scope))))

;;; Remote grouping metadata

(cl-defstruct (omp-ide-manager--remote-metadata-operation
               (:constructor omp-ide-manager--remote-metadata-operation-create))
  "In-flight remote Git metadata operation state for one host."
  process pending known)

(defvar omp-ide-manager--remote-metadata-operations (make-hash-table :test 'equal)
  "Per-host `omp-ide-manager--remote-metadata-operation', keyed by host.")

(defun omp-ide-manager--remote-metadata-live-snapshot (session)
  "Capture a live-target metadata snapshot plist for SESSION.
HOST is carried by the enclosing operation, not this snapshot: every
snapshot queued together always shares that one host."
  (list :session-key (omp-ide-session-id session)
        :directory (omp-ide-session-directory session)
        :zmx-name (omp-ide-session-zmx-name session)
        :session session
        :process (omp-ide-session-process session)))

(defun omp-ide-manager--remote-metadata-item-snapshot (item)
  "Capture a metadata snapshot plist for manager ITEM, live or remembered."
  (if-let* ((session (omp-ide--get-session
                      (omp-ide-manager-item-session-key item))))
      (omp-ide-manager--remote-metadata-live-snapshot session)
    (list :session-key (omp-ide-manager-item-session-key item)
          :directory (omp-ide-manager-item-directory item)
          :zmx-name (omp-ide-manager-item-zmx-name item)
          :session nil :process nil)))

(defun omp-ide-manager--apply-remote-metadata-record (host record snapshot)
  "Apply RECORD to the live-or-remembered target in SNAPSHOT on HOST.
Return non-nil if the update was applied. Refuse a stale SNAPSHOT: one
whose session was removed, replaced, or whose process changed, or one
whose target moved to a different host, directory, or zmx name, or one
with a remote request currently in flight for its own session."
  (let* ((session-key (plist-get snapshot :session-key))
         (directory (plist-get snapshot :directory))
         (zmx-name (plist-get snapshot :zmx-name))
         (captured-session (plist-get snapshot :session))
         (captured-process (plist-get snapshot :process))
         (item (omp-ide-manager--item-by-session-key '(:type global) session-key))
         (current-session (omp-ide--get-session session-key))
         (valid (omp-ide-manager--valid-group-metadata record host directory)))
    (when (and valid item
               (equal (omp-ide-manager-item-host item) host)
               (equal (omp-ide-manager-item-directory item) directory)
               (equal (omp-ide-manager-item-zmx-name item) zmx-name)
               (not (omp-ide--remote-target-pending-reason session-key))
               (if captured-session
                   (and (eq current-session captured-session)
                        (eq (omp-ide-session-process current-session) captured-process)
                        (process-live-p captured-process)
                        (buffer-live-p (omp-ide-session-buffer current-session))
                        (equal (omp-ide-session-host current-session) host)
                        (equal (omp-ide-session-directory current-session) directory)
                        (equal (omp-ide-session-zmx-name current-session) zmx-name))
                 (not current-session)))
      (setf (omp-ide-manager-item-group-metadata item) valid)
      (when current-session
        (omp-ide--set-session-group-metadata current-session valid))
      t)))

(defun omp-ide-manager--remote-metadata-callback (host operation batch)
  "Return a callback for BATCH while HOST still owns OPERATION."
  (lambda (outcome)
    (when (and (eq operation (gethash host omp-ide-manager--remote-metadata-operations))
               (eq (omp-ide-manager--remote-metadata-operation-process operation)
                   (plist-get outcome :process)))
      (setf (omp-ide-manager--remote-metadata-operation-process operation) nil)
      (if (not (member host omp-ide-remote-hosts))
          (remhash host omp-ide-manager--remote-metadata-operations)
        (unwind-protect
            (let (applied)
              (if-let* ((failure (plist-get outcome :error)))
                  (omp-ide-log
                   "Remote metadata for %S on %s failed: %s"
                   (mapcar #'car batch) host failure)
                (cl-loop for (directory . snapshots) in batch
                         for record in (plist-get outcome :records)
                         do (if (eq (plist-get record :kind) 'error)
                                (omp-ide-log
                                 "Remote metadata for %s on %s failed: %s"
                                 directory host (plist-get record :diagnostic))
                              (dolist (snapshot snapshots)
                                (when (omp-ide-manager--apply-remote-metadata-record
                                       host record snapshot)
                                  (setq applied t))))))
              (when applied
                (omp-ide-manager--save-state)
                (when-let* ((buffer (get-buffer omp-ide-manager--buffer-name)))
                  (omp-ide-manager--render '(:type global))
                  (dolist (window (get-buffer-window-list buffer nil t))
                    (set-window-point window (with-current-buffer buffer (point)))))))
          (omp-ide-manager--dispatch-remote-metadata-batch host))))))

(defun omp-ide-manager--dispatch-remote-metadata-batch (host)
  "Dispatch HOST's next bounded batch and return its owned process.
An SSH startup failure consumes that batch without blocking later targets."
  (let ((operation (gethash host omp-ide-manager--remote-metadata-operations)))
    (while (and operation
                (eq operation (gethash host omp-ide-manager--remote-metadata-operations))
                (not (omp-ide-manager--remote-metadata-operation-process operation)))
      (if (or (not (member host omp-ide-remote-hosts))
              (not (omp-ide-manager--remote-metadata-operation-pending operation)))
          (progn
            (remhash host omp-ide-manager--remote-metadata-operations)
            (setq operation nil))
        (let* ((remaining
                (nreverse (omp-ide-manager--remote-metadata-operation-pending operation)))
               (batch (list (pop remaining))))
          (while (and remaining
                      (< (length batch) omp-ide-zmx--metadata-max-directories)
                      (<= (omp-ide-zmx--metadata-command-size
                           (mapcar #'car (cons (car remaining) batch)))
                          omp-ide-zmx--metadata-max-command-bytes))
            (push (pop remaining) batch))
          (setq batch (nreverse batch))
          (setf (omp-ide-manager--remote-metadata-operation-pending operation)
                (nreverse remaining))
          (condition-case err
              (setf (omp-ide-manager--remote-metadata-operation-process operation)
                    (omp-ide-zmx--query-remote-metadata
                     host (mapcar #'car batch)
                     (omp-ide-manager--remote-metadata-callback host operation batch)))
            (error
             (omp-ide-log "Remote metadata for %s could not start: %s"
                          host (error-message-string err)))))))
    (and operation (omp-ide-manager--remote-metadata-operation-process operation))))

(defun omp-ide-manager--enqueue-remote-metadata-snapshots (host snapshots)
  "Queue new SNAPSHOTS for HOST and dispatch while no request is active.
Deduplicate exact directories while retaining distinct owners.
A new owner can reuse a Session ID.
Skip invalid or oversized directories without blocking valid targets.
Never retry a target snapshot during the same operation."
  (let* ((operation
          (or (gethash host omp-ide-manager--remote-metadata-operations)
              (puthash host
                       (omp-ide-manager--remote-metadata-operation-create
                        :known (make-hash-table :test 'equal))
                       omp-ide-manager--remote-metadata-operations)))
         (known (omp-ide-manager--remote-metadata-operation-known operation)))
    (dolist (snapshot snapshots)
      (let* ((directory (plist-get snapshot :directory))
             (seen (gethash directory known))
             (entry (assoc directory
                           (omp-ide-manager--remote-metadata-operation-pending
                            operation))))
        (unless (cl-find-if
                 (lambda (old)
                   (and (eq (plist-get old :session) (plist-get snapshot :session))
                        (equal old snapshot)))
                 seen)
          (puthash directory (cons snapshot seen) known)
          (cond
           ((not (omp-ide-zmx--valid-directory-p directory))
            (omp-ide-log
             "Skipped invalid remote metadata directory %S on %s" directory host))
           (entry (setcdr entry (cons snapshot (cdr entry))))
           ((> (omp-ide-zmx--metadata-command-size (list directory))
               omp-ide-zmx--metadata-max-command-bytes)
            (omp-ide-log
             "Skipped oversized remote metadata target %s on %s" directory host))
           (t (push (cons directory (list snapshot))
                    (omp-ide-manager--remote-metadata-operation-pending
                     operation)))))))
    (unless (omp-ide-manager--remote-metadata-operation-process operation)
      (omp-ide-manager--dispatch-remote-metadata-batch host))))

(defun omp-ide-manager--enqueue-remote-metadata (session)
  "Queue a post-attach remote Git metadata request for SESSION."
  (when (omp-ide-session-host session)
    (omp-ide-zmx--validate-host (omp-ide-session-host session))
    (omp-ide-manager--enqueue-remote-metadata-snapshots
     (omp-ide-session-host session)
     (list (omp-ide-manager--remote-metadata-live-snapshot session)))))

(defun omp-ide-manager--note-remote-move (session)
  "Record remote SESSION's new directory and queue its Git metadata.
Forget the directory in the host's running operation, so a return to a
directory probed earlier in that operation is probed again.  Rebuild
the global rows first, because a result applies only when its row has
the probed directory.  Save before the probe, so a restart and a
reattach use the new directory.  Never cancel another probe."
  (when-let* ((operation (gethash (omp-ide-session-host session)
                                  omp-ide-manager--remote-metadata-operations)))
    (remhash (omp-ide-session-directory session)
             (omp-ide-manager--remote-metadata-operation-known operation)))
  (omp-ide-manager-refresh-items '(:type global) t)
  (omp-ide-manager--save-state)
  (omp-ide-manager--enqueue-remote-metadata session))

(defun omp-ide-manager--cancel-remote-metadata (host)
  "Cancel HOST's in-flight remote metadata operation, if any.
Kill only the control process this operation itself owns. Clear
HOST's pending queue. Any callback already dispatched is stale by
construction once the operation record is gone."
  (when-let* ((operation (gethash host omp-ide-manager--remote-metadata-operations)))
    (remhash host omp-ide-manager--remote-metadata-operations)
    (let ((process (omp-ide-manager--remote-metadata-operation-process operation)))
      (when (process-live-p process)
        (delete-process process)))))

;;;###autoload
(defun omp-ide-manager-refresh-remote-metadata (&optional host)
  "Refresh remote Git metadata for every known target on HOST.
Prompt for one configured host when HOST is omitted. Snapshot HOST's
current live and remembered global targets once, then queue them:
later attaches or Stops are unaffected by this snapshot."
  (interactive)
  (let ((host (or host (omp-ide--read-remote-host))))
    (omp-ide-zmx--validate-host host)
    (when (gethash host omp-ide-manager--remote-metadata-operations)
      (user-error "A metadata refresh for %s is already in progress" host))
    (unless (omp-ide-manager--scope-state-entry '(:type global))
      (omp-ide-manager--load-state))
    (let ((snapshots
           (mapcar #'omp-ide-manager--remote-metadata-item-snapshot
                   (cl-remove-if-not
                    (lambda (item) (equal (omp-ide-manager-item-host item) host))
                    (omp-ide-manager--scope-items '(:type global))))))
      (if snapshots
          (omp-ide-manager--enqueue-remote-metadata-snapshots host snapshots)
        (message "No known remote targets for %s" host)
        nil))))


(provide 'omp-ide-manager)
;;; omp-ide-manager.el ends here
