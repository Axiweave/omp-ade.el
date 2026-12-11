;;; omp-ide-transient.el --- Transient menus for OMP IDE  -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Yoav Orot
;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yoav Orot
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, transient, menu

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; This file provides transient menus for OMP IDE, offering
;; a convenient interface for all Claude Code operations.

;;; Code:

(require 'files-x)
(require 'transient)
(require 'omp-ide-debug)

;; Declare functions from other files to avoid circular dependencies
(declare-function omp-ide "omp-ide" ())
(declare-function omp-ide-new-session "omp-ide" ())
(declare-function omp-ide-current-directory "omp-ide" ())
(declare-function omp-ide-resume "omp-ide" ())
(declare-function omp-ide-continue "omp-ide" ())
(declare-function omp-ide-stop "omp-ide" ())
(declare-function omp-ide-list-sessions "omp-ide" ())
(declare-function omp-ide-list-related-sessions "omp-ide" ())
(declare-function omp-ide-switch-to-buffer "omp-ide" ())
(declare-function omp-ide-insert-at-mentioned "omp-ide" ())
(declare-function omp-ide-send-escape "omp-ide" ())
(declare-function omp-ide-toggle "omp-ide" ())
(declare-function omp-ide-check-status "omp-ide" ())
(declare-function omp-ide--ensure-cli "omp-ide" ())
(declare-function omp-ide--get-project-root "omp-ide" ())
(declare-function omp-ide--start-session "omp-ide" (&optional continue resume directory force-new))
(declare-function omp-ide-session-id "omp-ide" (session))
(declare-function omp-ide-session-for-buffer "omp-ide" (&optional buffer))
(declare-function omp-ide-session-host "omp-ide" (session))
(declare-function omp-ide-manager-switch-to-session "omp-ide-manager" (session-key &optional keep-manager-focus scope))
(declare-function omp-ide-manager--visible-sidebar-scope-for-frame "omp-ide-manager" (&optional frame))
(declare-function omp-ide-manager--refresh-sidebar-state "omp-ide-manager" (&optional scope reassert))
(declare-function omp-ide-manager-toggle-sidebar "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-global-sidebar "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-repo-sidebar "omp-ide-manager" ())
(declare-function omp-ide-manager-open "omp-ide-manager" ())
(declare-function omp-ide-manager-rename-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-next-line "omp-ide-manager" ())
(declare-function omp-ide-manager-previous-line "omp-ide-manager" ())
(declare-function omp-ide-manager-switch-by-slot "omp-ide-manager" (slot))
(declare-function omp-ide-manager-focus "omp-ide-manager" ())
(declare-function omp-ide-manager-refresh "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-grouped-view "omp-ide-manager" ())
(declare-function omp-ide-manager-refresh-remote-metadata
                  "omp-ide-manager" (&optional host))
(declare-function omp-ide-manager--view "omp-ide-manager" (scope))
(declare-function omp-ide-manager-next-project-group "omp-ide-manager" ())
(declare-function omp-ide-manager-previous-project-group "omp-ide-manager" ())
(declare-function omp-ide-manager-edit-pin-order "omp-ide-manager" ())
(declare-function omp-ide-manager--pin-order-resync "omp-ide-manager" ())
(declare-function omp-ide-manager--clear-manual-order "omp-ide-manager" ())
(declare-function omp-ide-manager-switch-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-avy-switch "omp-ide-manager" ())
(declare-function omp-ide-manager-switch-at-point-preserve-focus "omp-ide-manager" ())
(declare-function omp-ide-manager-start-session-at-point "omp-ide-manager" (&optional arg))
(declare-function omp-ide-manager-fork-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-pin "omp-ide-manager" ())
(declare-function omp-ide-manager-reset-layout-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-detach-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-disconnect-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-copy-path-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-copy-zmx-name-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-cancel-project-view-at-point
                  "omp-ide-manager" ())
(declare-function omp-ide-manager-reattach-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-stop-at-point "omp-ide-manager" ())
(declare-function omp-ide-manager-move-up "omp-ide-manager" ())
(declare-function omp-ide-manager-move-down "omp-ide-manager" ())
(declare-function omp-ide-manager-move-group-up "omp-ide-manager" ())
(declare-function omp-ide-manager-move-group-down "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-session-titles "omp-ide-manager" ())
(declare-function omp-ide-manager-toggle-focused-view "omp-ide-manager" ())
(declare-function omp-ide-manager-open-remote "omp-ide-manager" (&optional sibling))
(declare-function omp-ide-manager-new-remote-worktree "omp-ide-manager" (&optional create-only))
(declare-function omp-ide-remote-worktree-show "omp-ide-remote-worktree" (&optional operation-id))
(autoload 'omp-ide-remote-worktree-show
  "omp-ide-remote-worktree"
  "Display a retained remote Worktree operation."
  t)
(declare-function omp-ide-mcp--active-sessions "omp-ide-mcp" ())
(declare-function omp-ide-mcp-session-project-dir "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-port "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-client "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-buffer "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-last-buffer "omp-ide-mcp" (session))
(declare-function omp-ide-mcp--get-current-session "omp-ide-mcp" ())
(declare-function omp-ide-mcp--get-session-for-project "omp-ide-mcp" (project-dir))
(declare-function omp-ide--get-current-directory "omp-ide" ())
(declare-function omp-ide--get-working-directory "omp-ide" ())
(declare-function omp-ide--current-cli-type "omp-ide" ())
(declare-function omp-ide-send-current-file "omp-ide" ())
(declare-function omp-ide-send-current-file-line-reference "omp-ide" ())
(declare-function omp-ide-send-file "omp-ide" (arg))
(declare-function omp-ide-send-file-from-root "omp-ide" ())
(declare-function omp-ide-send-file-from-home "omp-ide" ())
(declare-function omp-ide-send-project "omp-ide" ())

;; Declare variables
(defvar omp-ide-cli-path)
(defvar omp-ide--session-cli-type)
(defvar omp-ide-debug)
(defvar omp-ide-window-side)
(defvar omp-ide-window-width)
(defvar omp-ide--suppress-initial-display)
(defvar omp-ide-window-height)
(defvar omp-ide-focus-on-open)
(defvar omp-ide-focus-claude-after-ediff)
(defvar omp-ide-show-claude-window-in-ediff)
(defvar omp-ide-use-ide-diff)
(defvar omp-ide-switch-tab-on-ediff)
(defvar omp-ide-use-side-window)
(defvar omp-ide-cli-debug)
(defvar omp-ide-cli-extra-flags)
(defvar omp-ide-bypass-permissions-by-default)
(defvar omp-ide-system-prompt)
(defvar omp-ide-manager--command-scope)
(defvar omp-ide-manager--open-target)
(defvar omp-ide-manager--open-scope)
(defvar omp-ide-manager-sort-by)
(defvar omp-ide-manager-sort-reverse)
(defvar omp-ide-manager-show-session-titles)
(defvar omp-ide-manager-focused-view)

;;; Helper Functions

(defun omp-ide--has-active-session-p ()
  "Check if there's an attached Claude Code session for the current buffer."
  (when (omp-ide-mcp--get-current-session) t))

(defun omp-ide--has-project-session-p ()
  "Check whether the project-root launch target already has an active session."
  (when (omp-ide-mcp--get-session-for-project
         (omp-ide--get-working-directory))
    t))

(defun omp-ide--dangerous-permissions-flag ()
  "Return the dangerous permissions flag for the current CLI type."
  (pcase (omp-ide--current-cli-type)
    ('claude "--dangerously-skip-permissions")
    ('codex "--dangerously-bypass-approvals-and-sandbox")
    ('opencode "--auto")
    ('omp "--auto-approve")
    (_ "")))

(defun omp-ide--permissions-bypass-available-p ()
  "Return non-nil when the current CLI has a permissions bypass flag."
  (not (string-empty-p (omp-ide--dangerous-permissions-flag))))

(defun omp-ide--transient-launch-flags (&optional bypass)
  "Return launch flags with permissions bypass when BYPASS or the default is set."
  (if (or bypass omp-ide-bypass-permissions-by-default)
      (string-trim (concat omp-ide-cli-extra-flags
                           " " (omp-ide--dangerous-permissions-flag)))
    omp-ide-cli-extra-flags))

(defun omp-ide--transient-cli-path (arg)
  "Return the one-shot CLI selected by prefix ARG, or the configured CLI."
  (if arg
      (omp-ide--read-agent "Agent: " omp-ide-cli-path)
    omp-ide-cli-path))

(defun omp-ide--has-current-directory-session-p ()
  "Check whether the current directory already has an active session."
  (when (omp-ide-mcp--get-session-for-project
         (omp-ide--get-current-directory))
    t))

(defun omp-ide--start-description ()
  "Dynamic description for starting another session."
  (if (and omp-ide-bypass-permissions-by-default
           (omp-ide--permissions-bypass-available-p))
      "Start new Claude Code session (skip permissions)"
    "Start new Claude Code session"))

(defun omp-ide--start-if-no-session (&optional bypass arg)
  "Start another Claude Code session for the current project.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ide--session-cli-type
          (unless arg omp-ide--session-cli-type))
         (omp-ide-cli-path
          (omp-ide--transient-cli-path arg))
         (omp-ide-cli-extra-flags
          (omp-ide--transient-launch-flags bypass)))
    (omp-ide--start-session nil nil nil t)))

(defun omp-ide--continue-description ()
  "Dynamic description for continuing in another session."
  (if (and omp-ide-bypass-permissions-by-default
           (omp-ide--permissions-bypass-available-p))
      "Continue most recent conversation (skip permissions)"
    "Continue most recent conversation"))

(defun omp-ide--current-directory-description ()
  "Dynamic description for current-directory start command."
  (if (and omp-ide-bypass-permissions-by-default
           (omp-ide--permissions-bypass-available-p))
      "Start in current dir (skip permissions)"
    "Start in current dir"))

(defun omp-ide--current-directory-if-no-session (&optional bypass arg)
  "Start another Claude Code session in the current directory.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ide--session-cli-type
          (unless arg omp-ide--session-cli-type))
         (omp-ide-cli-path
          (omp-ide--transient-cli-path arg))
         (omp-ide-cli-extra-flags
          (omp-ide--transient-launch-flags bypass)))
    (omp-ide--start-session
     nil nil (omp-ide--get-current-directory) t)))

(defun omp-ide--current-directory-skip-description ()
  "Dynamic description for current-directory start with permissions bypass."
  (if (omp-ide--permissions-bypass-available-p)
      "Start in current dir (skip permissions)"
    "Start in current dir"))

(defun omp-ide--current-directory-skip-permissions (&optional arg)
  "Start Claude Code in the current directory with permissions bypass."
  (interactive "P")
  (omp-ide--current-directory-if-no-session t arg))

(defun omp-ide--continue-if-no-session (&optional bypass arg)
  "Continue Claude Code in another session.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ide--session-cli-type
          (unless arg omp-ide--session-cli-type))
         (omp-ide-cli-path
          (omp-ide--transient-cli-path arg))
         (omp-ide-cli-extra-flags
          (omp-ide--transient-launch-flags bypass)))
    (omp-ide--start-session t nil nil t)))

(defun omp-ide--resume-description ()
  "Dynamic description for resuming in another session."
  (if (and omp-ide-bypass-permissions-by-default
           (omp-ide--permissions-bypass-available-p))
      "Resume session (skip permissions)"
    "Resume session (from previous conversation)"))

(defun omp-ide--resume-if-no-session (&optional bypass arg)
  "Resume Claude Code in another session.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ide--session-cli-type
          (unless arg omp-ide--session-cli-type))
         (omp-ide-cli-path
          (omp-ide--transient-cli-path arg))
         (omp-ide-cli-extra-flags
          (omp-ide--transient-launch-flags bypass)))
    (omp-ide--start-session nil t nil t)))

(defun omp-ide--start-skip-description ()
  "Dynamic description for start with --dangerously-skip-permissions."
  (if (omp-ide--permissions-bypass-available-p) "Start (skip permissions)" "Start"))

(defun omp-ide--start-skip-permissions (&optional arg)
  "Start Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ide--start-if-no-session t arg))

(defun omp-ide--continue-skip-description ()
  "Dynamic description for continue with --dangerously-skip-permissions."
  (if (omp-ide--permissions-bypass-available-p) "Continue (skip permissions)" "Continue"))

(defun omp-ide--continue-skip-permissions (&optional arg)
  "Continue Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ide--continue-if-no-session t arg))

(defun omp-ide--resume-skip-description ()
  "Dynamic description for resume with --dangerously-skip-permissions."
  (if (omp-ide--permissions-bypass-available-p) "Resume (skip permissions)" "Resume"))

(defun omp-ide--resume-skip-permissions (&optional arg)
  "Resume Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ide--resume-if-no-session t arg))

(defun omp-ide-manager--open-target-label ()
  "Return a readable label for the selected manager-open target."
  (if omp-ide-manager--open-target
      (abbreviate-file-name omp-ide-manager--open-target)
    "<no target>"))

(defun omp-ide-manager--open-action-description (action &optional bypass)
  "Return manager ACTION label, disclosing an available BYPASS."
  (format "%s %s%s" action
          (omp-ide-manager--open-target-label)
          (if (and (or bypass omp-ide-bypass-permissions-by-default)
                   (omp-ide--permissions-bypass-available-p))
              " (skip permissions)"
            "")))

(defun omp-ide-transient-manager-open ()
  "Open against the currently visible manager sidebar scope.
This transient entry does not require point to be in a manager buffer."
  (interactive)
  (let ((scope (omp-ide-manager--visible-sidebar-scope-for-frame)))
    (unless scope
      (user-error "No manager sidebar is visible"))
    (let ((omp-ide-manager--command-scope scope))
      (omp-ide-manager-open))))

(defun omp-ide-manager--run-open-action (continue resume &optional dangerous)
  "Run a manager-open action against the selected target.
When CONTINUE is non-nil, continue the selected target.
When RESUME is non-nil, resume the selected target.
When DANGEROUS is non-nil, append the agent-specific dangerous flag."
  (let ((target omp-ide-manager--open-target)
        (scope omp-ide-manager--open-scope)
        (omp-ide--suppress-initial-display t)
        (omp-ide-cli-extra-flags
         (omp-ide--transient-launch-flags dangerous)))
    (unwind-protect
        (let ((session (omp-ide--start-session continue resume target)))
          (when (and scope session)
            (omp-ide-manager-switch-to-session
             (omp-ide-session-id session) nil scope)))
      (setq omp-ide-manager--open-target nil)
      (setq omp-ide-manager--open-scope nil))))

(defun omp-ide-manager-open-start ()
  "Start a new session in the manager-selected target."
  (interactive)
  (omp-ide-manager--run-open-action nil nil))

(defun omp-ide-manager-open-start-skip-permissions ()
  "Start a new session in the manager-selected target, bypassing permissions."
  (interactive)
  (omp-ide-manager--run-open-action nil nil t))

(defun omp-ide-manager-open-continue ()
  "Continue in the manager-selected target."
  (interactive)
  (omp-ide-manager--run-open-action t nil))

(defun omp-ide-manager-open-continue-skip-permissions ()
  "Continue in the manager-selected target with dangerous permissions bypass."
  (interactive)
  (omp-ide-manager--run-open-action t nil t))

(defun omp-ide-manager-open-resume ()
  "Resume in the manager-selected target."
  (interactive)
  (omp-ide-manager--run-open-action nil t))

(defun omp-ide-manager-open-resume-skip-permissions ()
  "Resume in the manager-selected target with dangerous permissions bypass."
  (interactive)
  (omp-ide-manager--run-open-action nil t t))

(transient-define-prefix omp-ide-manager-open-menu ()
  "Transient for starting or resuming a manager-selected target."
  [["Manager Open"
    ("s" omp-ide-manager-open-start
     :description (lambda () (omp-ide-manager--open-action-description "Start")))
    ("S" omp-ide-manager-open-start-skip-permissions
     :description (lambda () (omp-ide-manager--open-action-description "Start" t)))
    ("c" omp-ide-manager-open-continue
     :description (lambda () (omp-ide-manager--open-action-description "Continue")))
    ("C" omp-ide-manager-open-continue-skip-permissions
     :description (lambda () (omp-ide-manager--open-action-description "Continue" t)))
    ("r" omp-ide-manager-open-resume
     :description (lambda () (omp-ide-manager--open-action-description "Resume")))
    ("R" omp-ide-manager-open-resume-skip-permissions
     :description (lambda () (omp-ide-manager--open-action-description "Resume" t)))]] )

(defun omp-ide--session-status ()
  "Return a string describing the current session status."
  (let ((cli-path (or omp-ide-cli-path "unknown")))
    (if-let* ((session (omp-ide-mcp--get-current-session)))
        (let* ((project-dir (omp-ide-mcp-session-project-dir session))
               (project-name (file-name-nondirectory (directory-file-name project-dir))))
          (propertize (format "Active session in [%s] (%s)" project-name cli-path)
                      'face 'success))
      (propertize (format "No active session (%s)" cli-path)
                  'face 'transient-inactive-value))))

(defun omp-ide--project-dir-locals-file (&optional project-root)
  "Return the dir-locals file for PROJECT-ROOT."
  (expand-file-name dir-locals-file
                    (file-name-as-directory
                     (or project-root (omp-ide--get-project-root)))))

(defun omp-ide--refuse-remote-project-cli-path ()
  "Refuse the project-local CLI path when the Session owning the current
buffer has a host: a project-local CLI path names a local filesystem
location, which has no meaning for a remote Agent (FR-013)."
  (when-let* ((session (omp-ide-session-for-buffer))
              (host (omp-ide-session-host session)))
    (user-error "Project-local CLI path is a local-only setting; refusing for remote host %s" host)))

(defun omp-ide--save-project-dir-local-cli-path (operation &optional cli-path project-root)
  "Persist a project-local CLI path using OPERATION at PROJECT-ROOT.
OPERATION is either `set' or `clear'.  CLI-PATH is used when OPERATION is `set'.
Refuse when the Session owning the current buffer has a host: a
project-local CLI path names a local filesystem location, which has
no meaning for a remote Agent (FR-013)."
  (omp-ide--refuse-remote-project-cli-path)
  (let* ((root (file-name-as-directory
                (or project-root (omp-ide--get-project-root))))
         (file (omp-ide--project-dir-locals-file root))
         (existing-buffer (find-buffer-visiting file)))
    (when (or (eq operation 'set)
              (file-exists-p file))
      (save-window-excursion
        (save-current-buffer
          (pcase operation
            ('set
             (add-dir-local-variable nil 'omp-ide-cli-path cli-path file))
            ('clear
             (delete-dir-local-variable nil 'omp-ide-cli-path file)))
          (when-let* ((buffer (get-file-buffer file)))
            (with-current-buffer buffer
              (save-buffer))
            (unless existing-buffer
              (kill-buffer buffer))))))))

(defun omp-ide-toggle-window ()
  "Toggle visibility of Claude Code window.
If called from a Claude terminal buffer, toggle that window.
Otherwise, if multiple sessions exist, prompt for selection."
  (interactive)
  (omp-ide-toggle))

(defun omp-ide-show-version-info ()
  "Show detailed version information for Claude Code CLI."
  (interactive)
  (if (omp-ide--ensure-cli)
      (let ((version-output
             (with-temp-buffer
               (call-process omp-ide-cli-path nil t nil "--version")
               (buffer-string))))
        (with-output-to-temp-buffer "*Claude Code Version*"
          (princ "Claude Code CLI Version Information\n")
          (princ "===================================\n\n")
          (princ version-output)
          (princ "\n\nExecutable path: ")
          (princ (executable-find omp-ide-cli-path))))
    (user-error "Claude Code CLI not available")))

(defun omp-ide-show-mcp-sessions ()
  "Show information about active MCP sessions."
  (interactive)
  (let ((sessions (omp-ide-mcp--active-sessions)))
    (if sessions
        (with-output-to-temp-buffer "*Claude Code MCP Sessions*"
          (princ "Active MCP Sessions\n")
          (princ "==================\n\n")
          (dolist (session sessions)
            (princ (format "Project: %s\n" (omp-ide-mcp-session-project-dir session)))
            (princ (format "  Port: %d\n" (omp-ide-mcp-session-port session)))
            (princ (format "  Connected: %s\n"
                           (if (omp-ide-mcp-session-client session) "Yes" "No")))
            (princ (format "  Buffer: %s\n"
                           (if (omp-ide-mcp-session-last-buffer session)
                               (buffer-name (omp-ide-mcp-session-last-buffer session))
                             "None")))
            (princ "\n")))
      (omp-ide-log "No active MCP sessions"))))

(defun omp-ide-show-active-ports ()
  "Show active ports used by MCP servers."
  (interactive)
  (let ((sessions (omp-ide-mcp--active-sessions)))
    (if sessions
        (with-output-to-temp-buffer "*Claude Code Active Ports*"
          (princ "Active MCP Server Ports\n")
          (princ "======================\n\n")
          (dolist (session sessions)
            (princ (format "Port %d: %s\n"
                           (omp-ide-mcp-session-port session)
                           (abbreviate-file-name (omp-ide-mcp-session-project-dir session))))))
      (omp-ide-log "No active MCP servers"))))

(defun omp-ide-toggle-debug-mode ()
  "Toggle Claude Code debug mode."
  (interactive)
  (setq omp-ide-debug (not omp-ide-debug))
  (omp-ide-log "Debug mode %s" (if omp-ide-debug "enabled" "disabled")))

;;; Transient Infix Classes

(transient-define-suffix omp-ide--set-window-side (side)
  "Set window side."
  :description "Set window side"
  (interactive (list (intern (completing-read "Window side: "
                                              '("left" "right" "top" "bottom")
                                              nil t nil nil
                                              (symbol-name omp-ide-window-side)))))
  (setq omp-ide-window-side side)
  (omp-ide-log "Window side set to %s" side))

(transient-define-suffix omp-ide--set-window-width (width)
  "Set window width."
  :description "Set window width"
  (interactive (list (read-number "Window width: " omp-ide-window-width)))
  (setq omp-ide-window-width width)
  (omp-ide-log "Window width set to %d" width))

(transient-define-suffix omp-ide--set-window-height (height)
  "Set window height."
  :description "Set window height"
  (interactive (list (read-number "Window height: " omp-ide-window-height)))
  (setq omp-ide-window-height height)
  (omp-ide-log "Window height set to %d" height))

(transient-define-suffix omp-ide--set-cli-path (path)
  "Set CLI path."
  :description "Set CLI path"
  (interactive (list (read-file-name "Claude CLI path: " nil omp-ide-cli-path t)))
  (setq omp-ide-cli-path path)
  (omp-ide-log "CLI path set to %s" path))

(transient-define-suffix omp-ide--set-project-agent (agent)
  "Set a project-local agent in .dir-locals.el."
  :description "Set project agent"
  (interactive
   (list (omp-ide--read-agent
          "Project agent: "
          (and (member omp-ide-cli-path
                       (mapcar #'cdr omp-ide-agent-definitions))
               omp-ide-cli-path))))
  (omp-ide--refuse-remote-project-cli-path)
  (let ((project-root (omp-ide--get-project-root)))
    (omp-ide--save-project-dir-local-cli-path 'set agent project-root)
    (setq-local omp-ide-cli-path agent)
    (omp-ide-log "Project agent set to %s in %s" agent project-root)))

(transient-define-suffix omp-ide--clear-project-agent ()
  "Clear the project-local agent override from .dir-locals.el."
  :description "Clear project agent"
  (interactive)
  (omp-ide--refuse-remote-project-cli-path)
  (let ((project-root (omp-ide--get-project-root)))
    (omp-ide--save-project-dir-local-cli-path 'clear nil project-root)
    (kill-local-variable 'omp-ide-cli-path)
    (omp-ide-log "Project agent cleared in %s" project-root)))

(transient-define-suffix omp-ide--set-cli-extra-flags (flags)
  "Set additional CLI flags."
  :description "Set additional CLI flags"
  (interactive (list (read-string "Additional CLI flags: " omp-ide-cli-extra-flags)))
  (setq omp-ide-cli-extra-flags flags)
  (omp-ide-log "CLI extra flags set to %s" flags))

(transient-define-suffix omp-ide--set-system-prompt (prompt)
  "Set the system prompt to append."
  :description "Set system prompt"
  (interactive (list (if omp-ide-system-prompt
                         (read-string "System prompt (leave empty to disable): "
                                      omp-ide-system-prompt)
                       (read-string "System prompt: "))))
  (setq omp-ide-system-prompt (if (string-empty-p prompt) nil prompt))
  (omp-ide-log "System prompt %s"
               (if omp-ide-system-prompt
                   (format "set to: %s" omp-ide-system-prompt)
                 "disabled")))

;;; Transient Suffix Functions

(transient-define-suffix omp-ide--toggle-focus-on-open ()
  "Toggle focus on open setting."
  (interactive)
  (setq omp-ide-focus-on-open (not omp-ide-focus-on-open))
  (omp-ide-log "Focus on open %s" (if omp-ide-focus-on-open "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-focus-after-ediff ()
  "Toggle focus after ediff setting."
  (interactive)
  (setq omp-ide-focus-claude-after-ediff (not omp-ide-focus-claude-after-ediff))
  (omp-ide-log "Focus after ediff %s" (if omp-ide-focus-claude-after-ediff "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-show-claude-in-ediff ()
  "Toggle showing Claude window during ediff."
  (interactive)
  (setq omp-ide-show-claude-window-in-ediff (not omp-ide-show-claude-window-in-ediff))
  (omp-ide-log "Show Claude window in ediff %s" (if omp-ide-show-claude-window-in-ediff "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-use-side-window ()
  "Toggle use side window setting."
  (interactive)
  (setq omp-ide-use-side-window (not omp-ide-use-side-window))
  (omp-ide-log "Use side window %s" (if omp-ide-use-side-window "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-use-ide-diff ()
  "Toggle IDE diff viewer setting."
  (interactive)
  (setq omp-ide-use-ide-diff (not omp-ide-use-ide-diff))
  (omp-ide-log "IDE diff viewer %s" (if omp-ide-use-ide-diff "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-switch-tab-on-ediff ()
  "Toggle tab switching on ediff setting."
  (interactive)
  (setq omp-ide-switch-tab-on-ediff (not omp-ide-switch-tab-on-ediff))
  (omp-ide-log "Switch tab on ediff %s" (if omp-ide-switch-tab-on-ediff "enabled" "disabled")))

(transient-define-suffix omp-ide--toggle-cli-debug ()
  "Toggle CLI debug mode."
  (interactive)
  (setq omp-ide-cli-debug (not omp-ide-cli-debug))
  (omp-ide-log "CLI debug mode %s" (if omp-ide-cli-debug "enabled" "disabled")))

(defun omp-ide--save-config ()
  "Save current configuration to custom file."
  (interactive)
  (customize-save-variable 'omp-ide-window-side omp-ide-window-side)
  (customize-save-variable 'omp-ide-window-width omp-ide-window-width)
  (customize-save-variable 'omp-ide-window-height omp-ide-window-height)
  (customize-save-variable 'omp-ide-focus-on-open omp-ide-focus-on-open)
  (customize-save-variable 'omp-ide-focus-claude-after-ediff omp-ide-focus-claude-after-ediff)
  (customize-save-variable 'omp-ide-show-claude-window-in-ediff omp-ide-show-claude-window-in-ediff)
  (customize-save-variable 'omp-ide-use-ide-diff omp-ide-use-ide-diff)
  (customize-save-variable 'omp-ide-switch-tab-on-ediff omp-ide-switch-tab-on-ediff)
  (customize-save-variable 'omp-ide-use-side-window omp-ide-use-side-window)
  (customize-save-variable 'omp-ide-cli-path omp-ide-cli-path)
  (customize-save-variable 'omp-ide-cli-extra-flags omp-ide-cli-extra-flags)
  (customize-save-variable 'omp-ide-system-prompt omp-ide-system-prompt)
  (omp-ide-log "Configuration saved to custom file"))

;;; Transient Menus

(transient-define-suffix omp-ide-manager-set-sort-by (sort-by)
  "Set the manager session sort key."
  (interactive
   (list (intern
          (completing-read
           "Sort manager sessions by: "
           '("name" "created-at")
           nil t nil nil
           (symbol-name omp-ide-manager-sort-by)))))
  (setq omp-ide-manager-sort-by sort-by)
  (unless (derived-mode-p 'omp-ide-manager-pin-order-mode)
    (when (omp-ide-manager--clear-manual-order)
      (message "Sort changed; manual session order cleared")))
  (omp-ide-manager--refresh-sidebar-state)
  (when (derived-mode-p 'omp-ide-manager-pin-order-mode)
    (omp-ide-manager--pin-order-resync)))

(transient-define-suffix omp-ide-manager-toggle-sort-reverse ()
  "Toggle reverse manager session sorting."
  (interactive)
  (setq omp-ide-manager-sort-reverse
        (not omp-ide-manager-sort-reverse))
  (unless (derived-mode-p 'omp-ide-manager-pin-order-mode)
    (when (omp-ide-manager--clear-manual-order)
      (message "Sort changed; manual session order cleared")))
  (omp-ide-manager--refresh-sidebar-state)
  (when (derived-mode-p 'omp-ide-manager-pin-order-mode)
    (omp-ide-manager--pin-order-resync)))

(transient-define-prefix omp-ide-manager-sort-menu ()
  "Configure manager session sorting."
  [["Manager Session Sorting"
    ("s" omp-ide-manager-set-sort-by
     :description
     (lambda ()
       (format "Sort by (%s)" omp-ide-manager-sort-by))
     :transient t)
    ("r" omp-ide-manager-toggle-sort-reverse
     :description
     (lambda ()
       (format "Reverse order (%s)"
               (if omp-ide-manager-sort-reverse "ON" "OFF")))
     :transient t)]])

;;;###autoload (autoload 'omp-ide-manager-copy-menu "omp-ide-transient" "Copy a detail of the manager row at point." t)
(transient-define-prefix omp-ide-manager-copy-menu ()
  "Copy a detail of the manager row at point."
  [["Copy Row Detail"
    ("y" "Path" omp-ide-manager-copy-path-at-point)
    ("b" "Branch" omp-ide-manager-copy-branch-at-point)
    ("z" "Zmx name" omp-ide-manager-copy-zmx-name-at-point)]])

;;;###autoload (autoload 'omp-ide-manager-remote-worktree-menu "omp-ide-transient" "Open, create, or show results for a remote Worktree." t)
(transient-define-prefix omp-ide-manager-remote-worktree-menu ()
  "Open, create, or show results for a remote Worktree.
This never contacts a host while the menu itself is displayed."
  [["Remote Worktree"
    ("o" "Open remote worktree" omp-ide-manager-open-remote)
    ("w" "New remote worktree" omp-ide-manager-new-remote-worktree)
    ("r" "Remote operation results" omp-ide-remote-worktree-show)]])

;;;###autoload (autoload 'omp-ide-manager-dispatch "omp-ide-transient" "Dispatch a manager sidebar command." t)
(transient-define-prefix omp-ide-manager-dispatch ()
  "Dispatch a manager sidebar command."
  [["Switch"
    ("RET" "Switch to session" omp-ide-manager-switch-at-point)
    ("g" "Select row with Avy" omp-ide-manager-avy-switch)
    ("SPC" "Switch (keep focus)" omp-ide-manager-switch-at-point-preserve-focus)
    ("n" "Next session" omp-ide-manager-next-line)
    ("p" "Previous session" omp-ide-manager-previous-line)
    ("C-j" "Next project group" omp-ide-manager-next-project-group)
    ("C-k" "Previous project group" omp-ide-manager-previous-project-group)]
   ["Sessions"
    ("s" "Start session at point" omp-ide-manager-start-session-at-point)
    ("S" "Fork session" omp-ide-manager-fork-at-point)
    ("a" "Attach to zmx session" omp-ide-attach)
    ("A" "Attach zmx sessions (select)" omp-ide-attach-select)
    ("c" "Reattach remote session" omp-ide-manager-reattach-at-point)
    ("K" "Stop session (confirm)" omp-ide-manager-stop-at-point)
    ("d" "Disconnect (keep row)" omp-ide-manager-disconnect-at-point)
    ("D" "Detach zmx session" omp-ide-manager-detach-at-point)
    ("X" "Detach zmx session" omp-ide-manager-detach-at-point)
    ("C" "Cancel pending Project view"
     omp-ide-manager-cancel-project-view-at-point)
    ("o" "Open project/worktree" omp-ide-manager-open)
    ("w" "New worktree" omp-ide-manager-new-worktree)
    ("W" "Remote worktrees" omp-ide-manager-remote-worktree-menu)
    ("r" "Rename session" omp-ide-manager-rename-at-point)
    ("R" "Reset layout" omp-ide-manager-reset-layout-at-point)]
   ["Arrange"
    ("v" omp-ide-manager-toggle-grouped-view
     :description (lambda ()
                    (format "Global view (%s)"
                            (omp-ide-manager--view '(:type global)))))
    ("V" omp-ide-manager-toggle-session-titles
     :description (lambda ()
                    (format "Session titles (%s)"
                            (if omp-ide-manager-show-session-titles
                                "on" "off"))))
    ("f" omp-ide-manager-toggle-focused-view
     :description (lambda ()
                    (format "Focused view (%s)"
                            (if omp-ide-manager-focused-view
                                "on" "off"))))
    ("P" "Toggle pin" omp-ide-manager-toggle-pin)
    ("E" "Edit session order" omp-ide-manager-edit-pin-order)
    ("M-p" "Move row up (lone group)" omp-ide-manager-move-up)
    ("M-n" "Move row down (lone group)" omp-ide-manager-move-down)
    ("M-P" "Move group up" omp-ide-manager-move-group-up)
    ("M-N" "Move group down" omp-ide-manager-move-group-down)
    ("C-s" "Sort menu" omp-ide-manager-sort-menu)
    ("m" "Refresh remote metadata" omp-ide-manager-refresh-remote-metadata)
    ("y" "Copy row detail" omp-ide-manager-copy-menu)
    ("G" "Refresh" omp-ide-manager-refresh)]])

;;;###autoload (autoload 'omp-ide-menu "omp-ide-transient" "OMP IDE main menu." t)
(transient-define-prefix omp-ide-menu ()
  "OMP IDE main menu."
  [:description omp-ide--session-status]
  ["OMP IDE" :description omp-ide--session-status
   ["Session Management"
    ("s" omp-ide--start-if-no-session :description omp-ide--start-description)
    ("S" omp-ide--start-skip-permissions :description omp-ide--start-skip-description)
    ("d" omp-ide--current-directory-if-no-session :description omp-ide--current-directory-description)
    ("D" omp-ide--current-directory-skip-permissions :description omp-ide--current-directory-skip-description)
    ("c" omp-ide--continue-if-no-session :description omp-ide--continue-description)
    ("C" omp-ide--continue-skip-permissions :description omp-ide--continue-skip-description)
    ("r" omp-ide--resume-if-no-session :description omp-ide--resume-description)
    ("R" omp-ide--resume-skip-permissions :description omp-ide--resume-skip-description)
    ("N" "New session" omp-ide-new-session)
    ("a" "Attach to zmx session" omp-ide-attach)
    ("A" "Attach zmx sessions (select)" omp-ide-attach-select)
    ("y" "Copy zmx session name" omp-ide-copy-zmx-name)
    ("q" "Stop current session" omp-ide-stop)
    ("l" "List related sessions" omp-ide-list-related-sessions)
    ("L" "List all sessions" omp-ide-list-sessions)]
   ["Manager"
    ("t" "Toggle default manager" omp-ide-manager-toggle-sidebar)
    ("T" "Toggle global manager" omp-ide-manager-toggle-global-sidebar)
    ("o" "Open from visible manager" omp-ide-transient-manager-open)
    ("w" "Toggle repo manager" omp-ide-manager-toggle-repo-sidebar)
    ("n" "Next manager session" omp-ide-manager-next-line)
    ("p" "Previous manager session" omp-ide-manager-previous-line)
    ("v" "Rename manager session" omp-ide-manager-rename-at-point)
    ("P" "Pin current manager session" omp-ide-manager-toggle-current-session-pin)
    ("E" "Edit manager session order" omp-ide-manager-edit-pin-order)
    ("1" "Manager slot 1" (lambda () (interactive) (omp-ide-manager-switch-by-slot 1)))
    ("2" "Manager slot 2" (lambda () (interactive) (omp-ide-manager-switch-by-slot 2)))
    ("3" "Manager slot 3" (lambda () (interactive) (omp-ide-manager-switch-by-slot 3)))
    ("4" "Manager slot 4" (lambda () (interactive) (omp-ide-manager-switch-by-slot 4)))
    ("5" "Manager slot 5" (lambda () (interactive) (omp-ide-manager-switch-by-slot 5)))
    ("6" "Manager slot 6" (lambda () (interactive) (omp-ide-manager-switch-by-slot 6)))
    ("7" "Manager slot 7" (lambda () (interactive) (omp-ide-manager-switch-by-slot 7)))
    ("8" "Manager slot 8" (lambda () (interactive) (omp-ide-manager-switch-by-slot 8)))
    ("9" "Manager slot 9" (lambda () (interactive) (omp-ide-manager-switch-by-slot 9)))
    ("0" "Manager slot 10" (lambda () (interactive) (omp-ide-manager-switch-by-slot 10)))
    ("M" "Focus manager" omp-ide-manager-focus)
    ("z" "Sort manager sessions" omp-ide-manager-sort-menu)
    ("G" "Refresh manager" omp-ide-manager-refresh)]
   ["Navigation"
    ("b" "Switch to Claude buffer" omp-ide-switch-to-buffer)
    ;; ("w" "Toggle window visibility" omp-ide-toggle-window)
    ;; ("W" "Toggle recent window" omp-ide-toggle-recent)
    ]
   ["Interaction"
    ("i" "Insert" omp-ide-insert-menu)
    ("@" "Send current file @path" omp-ide-send-current-file)
    ("#" "Send current file path[:range]" omp-ide-send-current-file-line-reference)
    ("f" "Send file @path" omp-ide-send-file)
    ("F" "Send file @path (from root)" omp-ide-send-file-from-root)
    ("h" "Send file @path (from home, full path)" omp-ide-send-file-from-home)
    ("e" "Send escape key" omp-ide-send-escape)
    ("x" "Clear (double escape)" omp-ide-send-double-escape)]
   ["Submenus"
    ("<f12>" "Configuration" omp-ide-config-menu)
    ("<f11>" "Debugging" omp-ide-debug-menu)]])

(transient-define-prefix omp-ide-insert-menu ()
  "Claude Code insert menu."
  ["Insert"
   ("p" "Send project @path" omp-ide-send-project)])

(transient-define-prefix omp-ide-config-menu ()
  "Claude Code configuration menu."
  ["Claude Code Configuration"
   ["Window Settings"
    ("s" "Set window side" omp-ide--set-window-side)
    ("w" "Set window width" omp-ide--set-window-width)
    ("h" "Set window height" omp-ide--set-window-height)
    ("f" "Toggle focus on open" omp-ide--toggle-focus-on-open
     :description (lambda () (format "Focus on open (%s)"
                                     (if omp-ide-focus-on-open "ON" "OFF"))))
    ("e" "Toggle focus after ediff" omp-ide--toggle-focus-after-ediff
     :description (lambda () (format "Focus after ediff (%s)"
                                     (if omp-ide-focus-claude-after-ediff "ON" "OFF"))))
    ("E" "Toggle show Claude in ediff" omp-ide--toggle-show-claude-in-ediff
     :description (lambda () (format "Show Claude in ediff (%s)"
                                     (if omp-ide-show-claude-window-in-ediff "ON" "OFF"))))
    ("i" "Toggle IDE diff viewer" omp-ide--toggle-use-ide-diff
     :description (lambda () (format "IDE diff viewer (%s)"
                                     (if omp-ide-use-ide-diff "ON" "OFF"))))
    ("t" "Toggle tab switching on ediff" omp-ide--toggle-switch-tab-on-ediff
     :description (lambda () (format "Tab switch on ediff (%s)"
                                     (if omp-ide-switch-tab-on-ediff "ON" "OFF"))))
    ("u" "Toggle side window" omp-ide--toggle-use-side-window
     :description (lambda () (format "Use side window (%s)"
                                     (if omp-ide-use-side-window "ON" "OFF"))))]
   ["CLI Settings"
    ("p" "Set CLI path" omp-ide--set-cli-path)
    ("P" "Set project agent" omp-ide--set-project-agent)
    ("c" "Clear project agent" omp-ide--clear-project-agent)
    ("x" "Set extra CLI flags" omp-ide--set-cli-extra-flags)
    ("a" "Set system prompt" omp-ide--set-system-prompt)]]
  ["Save"
   ("S" "Save configuration" omp-ide--save-config)])

(transient-define-prefix omp-ide-debug-menu ()
  "Claude Code debug menu."
  ["Claude Code Debug"
   ["Status"
    ("S" "Check CLI status" omp-ide-check-status)
    ("v" "Show version info" omp-ide-show-version-info)]
   ["Debug Settings"
    ("d" "Toggle debug mode" omp-ide-toggle-debug-mode
     :description (lambda () (format "Debug mode (%s)"
                                     (if omp-ide-debug "ON" "OFF"))))
    ("D" "Toggle CLI debug mode" omp-ide--toggle-cli-debug
     :description (lambda () (format "CLI debug mode (%s)"
                                     (if omp-ide-cli-debug "ON" "OFF"))))]
   ["Debug Logs"
    ("l" "Show debug log" omp-ide-show-debug)
    ("c" "Clear debug log" omp-ide-clear-debug)]
   ["MCP Server"
    ("m" "Show MCP sessions" omp-ide-show-mcp-sessions)
    ("p" "Show active ports" omp-ide-show-active-ports)]])

(provide 'omp-ide-transient)

;;; omp-ide-transient.el ends here
