;;; omp-ade-transient.el --- Transient menus for OMP ADE  -*- lexical-binding: t; -*-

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

;; This file provides transient menus for OMP ADE, offering
;; a convenient interface for all OMP ADE operations.

;;; Code:

(require 'files-x)
(require 'transient)
(require 'omp-ade-debug)

;; Declare functions from other files to avoid circular dependencies
(declare-function omp-ade "omp-ade" ())
(declare-function omp-ade-new-session "omp-ade" ())
(declare-function omp-ade-current-directory "omp-ade" ())
(declare-function omp-ade-resume "omp-ade" ())
(declare-function omp-ade-continue "omp-ade" ())
(declare-function omp-ade-stop "omp-ade" ())
(declare-function omp-ade-list-sessions "omp-ade" ())
(declare-function omp-ade-list-related-sessions "omp-ade" ())
(declare-function omp-ade-switch-to-buffer "omp-ade" ())
(declare-function omp-ade-insert-at-mentioned "omp-ade" ())
(declare-function omp-ade-send-escape "omp-ade" ())
(declare-function omp-ade-toggle "omp-ade" ())
(declare-function omp-ade-check-status "omp-ade" ())
(declare-function omp-ade--ensure-cli "omp-ade" ())
(declare-function omp-ade--get-project-root "omp-ade" ())
(declare-function omp-ade--start-session "omp-ade" (&optional continue resume directory force-new))
(declare-function omp-ade-session-id "omp-ade" (session))
(declare-function omp-ade-session-for-buffer "omp-ade" (&optional buffer))
(declare-function omp-ade-session-host "omp-ade" (session))
(declare-function omp-ade-manager-switch-to-session "omp-ade-manager" (session-key &optional keep-manager-focus scope))
(declare-function omp-ade-manager--visible-sidebar-scope-for-frame "omp-ade-manager" (&optional frame))
(declare-function omp-ade-manager--refresh-sidebar-state "omp-ade-manager" (&optional scope reassert))
(declare-function omp-ade-manager-toggle-sidebar "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-global-sidebar "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-repo-sidebar "omp-ade-manager" ())
(declare-function omp-ade-manager-open "omp-ade-manager" ())
(declare-function omp-ade-manager-rename-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-next-line "omp-ade-manager" ())
(declare-function omp-ade-manager-previous-line "omp-ade-manager" ())
(declare-function omp-ade-manager-switch-by-slot "omp-ade-manager" (slot))
(declare-function omp-ade-manager-focus "omp-ade-manager" ())
(declare-function omp-ade-manager-refresh "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-grouped-view "omp-ade-manager" ())
(declare-function omp-ade-manager-refresh-remote-metadata
                  "omp-ade-manager" (&optional host))
(declare-function omp-ade-manager--view "omp-ade-manager" (scope))
(declare-function omp-ade-manager-next-project-group "omp-ade-manager" ())
(declare-function omp-ade-manager-previous-project-group "omp-ade-manager" ())
(declare-function omp-ade-manager-edit-pin-order "omp-ade-manager" ())
(declare-function omp-ade-manager--pin-order-resync "omp-ade-manager" ())
(declare-function omp-ade-manager--clear-manual-order "omp-ade-manager" ())
(declare-function omp-ade-manager-switch-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-avy-switch "omp-ade-manager" ())
(declare-function omp-ade-manager-switch-at-point-preserve-focus "omp-ade-manager" ())
(declare-function omp-ade-manager-start-session-at-point "omp-ade-manager" (&optional arg))
(declare-function omp-ade-manager-fork-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-pin "omp-ade-manager" ())
(declare-function omp-ade-manager-reset-layout-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-detach-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-disconnect-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-copy-path-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-copy-zmx-name-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-cancel-project-view-at-point
                  "omp-ade-manager" ())
(declare-function omp-ade-manager-reattach-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-stop-at-point "omp-ade-manager" ())
(declare-function omp-ade-manager-move-up "omp-ade-manager" ())
(declare-function omp-ade-manager-move-down "omp-ade-manager" ())
(declare-function omp-ade-manager-move-group-up "omp-ade-manager" ())
(declare-function omp-ade-manager-move-group-down "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-session-titles "omp-ade-manager" ())
(declare-function omp-ade-manager-toggle-focused-view "omp-ade-manager" ())
(declare-function omp-ade-manager-open-remote "omp-ade-manager" (&optional sibling))
(declare-function omp-ade-manager-new-remote-worktree "omp-ade-manager" (&optional create-only))
(declare-function omp-ade-remote-worktree-show "omp-ade-remote-worktree" (&optional operation-id))
(autoload 'omp-ade-remote-worktree-show
  "omp-ade-remote-worktree"
  "Display a retained remote Worktree operation."
  t)
(declare-function omp-ade-mcp--active-sessions "omp-ade-mcp" ())
(declare-function omp-ade-mcp-session-project-dir "omp-ade-mcp" (session))
(declare-function omp-ade-mcp-session-port "omp-ade-mcp" (session))
(declare-function omp-ade-mcp-session-client "omp-ade-mcp" (session))
(declare-function omp-ade-mcp-session-buffer "omp-ade-mcp" (session))
(declare-function omp-ade-mcp-session-last-buffer "omp-ade-mcp" (session))
(declare-function omp-ade-mcp--get-current-session "omp-ade-mcp" ())
(declare-function omp-ade-mcp--get-session-for-project "omp-ade-mcp" (project-dir))
(declare-function omp-ade--get-current-directory "omp-ade" ())
(declare-function omp-ade--get-working-directory "omp-ade" ())
(declare-function omp-ade--current-cli-type "omp-ade" ())
(declare-function omp-ade-send-current-file "omp-ade" ())
(declare-function omp-ade-send-current-file-line-reference "omp-ade" ())
(declare-function omp-ade-send-file "omp-ade" (arg))
(declare-function omp-ade-send-file-from-root "omp-ade" ())
(declare-function omp-ade-send-file-from-home "omp-ade" ())
(declare-function omp-ade-send-project "omp-ade" ())

;; Declare variables
(defvar omp-ade-cli-path)
(defvar omp-ade--session-cli-type)
(defvar omp-ade-debug)
(defvar omp-ade-window-side)
(defvar omp-ade-window-width)
(defvar omp-ade--suppress-initial-display)
(defvar omp-ade-window-height)
(defvar omp-ade-focus-on-open)
(defvar omp-ade-focus-claude-after-ediff)
(defvar omp-ade-show-claude-window-in-ediff)
(defvar omp-ade-use-ide-diff)
(defvar omp-ade-switch-tab-on-ediff)
(defvar omp-ade-use-side-window)
(defvar omp-ade-cli-debug)
(defvar omp-ade-cli-extra-flags)
(defvar omp-ade-bypass-permissions-by-default)
(defvar omp-ade-system-prompt)
(defvar omp-ade-manager--command-scope)
(defvar omp-ade-manager--open-target)
(defvar omp-ade-manager--open-scope)
(defvar omp-ade-manager-sort-by)
(defvar omp-ade-manager-sort-reverse)
(defvar omp-ade-manager-show-session-titles)
(defvar omp-ade-manager-focused-view)

;;; Helper Functions

(defun omp-ade--has-active-session-p ()
  "Check if there's an attached Session for the current buffer."
  (when (omp-ade-mcp--get-current-session) t))

(defun omp-ade--has-project-session-p ()
  "Check whether the project-root launch target already has an active session."
  (when (omp-ade-mcp--get-session-for-project
         (omp-ade--get-working-directory))
    t))

(defun omp-ade--dangerous-permissions-flag ()
  "Return the dangerous permissions flag for the current CLI type."
  (pcase (omp-ade--current-cli-type)
    ('claude "--dangerously-skip-permissions")
    ('codex "--dangerously-bypass-approvals-and-sandbox")
    ('opencode "--auto")
    ('omp "--auto-approve")
    (_ "")))

(defun omp-ade--permissions-bypass-available-p ()
  "Return non-nil when the current CLI has a permissions bypass flag."
  (not (string-empty-p (omp-ade--dangerous-permissions-flag))))

(defun omp-ade--transient-launch-flags (&optional bypass)
  "Return launch flags with permissions bypass when BYPASS or the default is set."
  (if (or bypass omp-ade-bypass-permissions-by-default)
      (string-trim (concat omp-ade-cli-extra-flags
                           " " (omp-ade--dangerous-permissions-flag)))
    omp-ade-cli-extra-flags))

(defun omp-ade--transient-cli-path (arg)
  "Return the one-shot CLI selected by prefix ARG, or the configured CLI."
  (if arg
      (omp-ade--read-agent "Agent: " omp-ade-cli-path)
    omp-ade-cli-path))

(defun omp-ade--has-current-directory-session-p ()
  "Check whether the current directory already has an active session."
  (when (omp-ade-mcp--get-session-for-project
         (omp-ade--get-current-directory))
    t))

(defun omp-ade--start-description ()
  "Dynamic description for starting another session."
  (if (and omp-ade-bypass-permissions-by-default
           (omp-ade--permissions-bypass-available-p))
      "Start new Session (skip permissions)"
    "Start new Session"))

(defun omp-ade--start-if-no-session (&optional bypass arg)
  "Start another Session for the current project.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ade--session-cli-type
          (unless arg omp-ade--session-cli-type))
         (omp-ade-cli-path
          (omp-ade--transient-cli-path arg))
         (omp-ade-cli-extra-flags
          (omp-ade--transient-launch-flags bypass)))
    (omp-ade--start-session nil nil nil t)))

(defun omp-ade--continue-description ()
  "Dynamic description for continuing in another session."
  (if (and omp-ade-bypass-permissions-by-default
           (omp-ade--permissions-bypass-available-p))
      "Continue most recent conversation (skip permissions)"
    "Continue most recent conversation"))

(defun omp-ade--current-directory-description ()
  "Dynamic description for current-directory start command."
  (if (and omp-ade-bypass-permissions-by-default
           (omp-ade--permissions-bypass-available-p))
      "Start in current dir (skip permissions)"
    "Start in current dir"))

(defun omp-ade--current-directory-if-no-session (&optional bypass arg)
  "Start another Session in the current directory.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ade--session-cli-type
          (unless arg omp-ade--session-cli-type))
         (omp-ade-cli-path
          (omp-ade--transient-cli-path arg))
         (omp-ade-cli-extra-flags
          (omp-ade--transient-launch-flags bypass)))
    (omp-ade--start-session
     nil nil (omp-ade--get-current-directory) t)))

(defun omp-ade--current-directory-skip-description ()
  "Dynamic description for current-directory start with permissions bypass."
  (if (omp-ade--permissions-bypass-available-p)
      "Start in current dir (skip permissions)"
    "Start in current dir"))

(defun omp-ade--current-directory-skip-permissions (&optional arg)
  "Start the Agent in the current directory with permissions bypass."
  (interactive "P")
  (omp-ade--current-directory-if-no-session t arg))

(defun omp-ade--continue-if-no-session (&optional bypass arg)
  "Continue the Agent in another session.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ade--session-cli-type
          (unless arg omp-ade--session-cli-type))
         (omp-ade-cli-path
          (omp-ade--transient-cli-path arg))
         (omp-ade-cli-extra-flags
          (omp-ade--transient-launch-flags bypass)))
    (omp-ade--start-session t nil nil t)))

(defun omp-ade--resume-description ()
  "Dynamic description for resuming in another session."
  (if (and omp-ade-bypass-permissions-by-default
           (omp-ade--permissions-bypass-available-p))
      "Resume session (skip permissions)"
    "Resume session (from previous conversation)"))

(defun omp-ade--resume-if-no-session (&optional bypass arg)
  "Resume the Agent in another session.
When BYPASS is non-nil, bypass permissions.
With prefix ARG, select the CLI for this launch."
  (interactive (list nil current-prefix-arg))
  (let* ((omp-ade--session-cli-type
          (unless arg omp-ade--session-cli-type))
         (omp-ade-cli-path
          (omp-ade--transient-cli-path arg))
         (omp-ade-cli-extra-flags
          (omp-ade--transient-launch-flags bypass)))
    (omp-ade--start-session nil t nil t)))

(defun omp-ade--start-skip-description ()
  "Dynamic description for start with --dangerously-skip-permissions."
  (if (omp-ade--permissions-bypass-available-p) "Start (skip permissions)" "Start"))

(defun omp-ade--start-skip-permissions (&optional arg)
  "Start Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ade--start-if-no-session t arg))

(defun omp-ade--continue-skip-description ()
  "Dynamic description for continue with --dangerously-skip-permissions."
  (if (omp-ade--permissions-bypass-available-p) "Continue (skip permissions)" "Continue"))

(defun omp-ade--continue-skip-permissions (&optional arg)
  "Continue Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ade--continue-if-no-session t arg))

(defun omp-ade--resume-skip-description ()
  "Dynamic description for resume with --dangerously-skip-permissions."
  (if (omp-ade--permissions-bypass-available-p) "Resume (skip permissions)" "Resume"))

(defun omp-ade--resume-skip-permissions (&optional arg)
  "Resume Claude Code with --dangerously-skip-permissions."
  (interactive "P")
  (omp-ade--resume-if-no-session t arg))

(defun omp-ade-manager--open-target-label ()
  "Return a readable label for the selected manager-open target."
  (if omp-ade-manager--open-target
      (abbreviate-file-name omp-ade-manager--open-target)
    "<no target>"))

(defun omp-ade-manager--open-action-description (action &optional bypass)
  "Return manager ACTION label, disclosing an available BYPASS."
  (format "%s %s%s" action
          (omp-ade-manager--open-target-label)
          (if (and (or bypass omp-ade-bypass-permissions-by-default)
                   (omp-ade--permissions-bypass-available-p))
              " (skip permissions)"
            "")))

(defun omp-ade-transient-manager-open ()
  "Open against the currently visible manager sidebar scope.
This transient entry does not require point to be in a manager buffer."
  (interactive)
  (let ((scope (omp-ade-manager--visible-sidebar-scope-for-frame)))
    (unless scope
      (user-error "No manager sidebar is visible"))
    (let ((omp-ade-manager--command-scope scope))
      (omp-ade-manager-open))))

(defun omp-ade-manager--run-open-action (continue resume &optional dangerous)
  "Run a manager-open action against the selected target.
When CONTINUE is non-nil, continue the selected target.
When RESUME is non-nil, resume the selected target.
When DANGEROUS is non-nil, append the agent-specific dangerous flag."
  (let ((target omp-ade-manager--open-target)
        (scope omp-ade-manager--open-scope)
        (omp-ade--suppress-initial-display t)
        (omp-ade-cli-extra-flags
         (omp-ade--transient-launch-flags dangerous)))
    (unwind-protect
        (let ((session (omp-ade--start-session continue resume target)))
          (when (and scope session)
            (omp-ade-manager-switch-to-session
             (omp-ade-session-id session) nil scope)))
      (setq omp-ade-manager--open-target nil)
      (setq omp-ade-manager--open-scope nil))))

(defun omp-ade-manager-open-start ()
  "Start a new session in the manager-selected target."
  (interactive)
  (omp-ade-manager--run-open-action nil nil))

(defun omp-ade-manager-open-start-skip-permissions ()
  "Start a new session in the manager-selected target, bypassing permissions."
  (interactive)
  (omp-ade-manager--run-open-action nil nil t))

(defun omp-ade-manager-open-continue ()
  "Continue in the manager-selected target."
  (interactive)
  (omp-ade-manager--run-open-action t nil))

(defun omp-ade-manager-open-continue-skip-permissions ()
  "Continue in the manager-selected target with dangerous permissions bypass."
  (interactive)
  (omp-ade-manager--run-open-action t nil t))

(defun omp-ade-manager-open-resume ()
  "Resume in the manager-selected target."
  (interactive)
  (omp-ade-manager--run-open-action nil t))

(defun omp-ade-manager-open-resume-skip-permissions ()
  "Resume in the manager-selected target with dangerous permissions bypass."
  (interactive)
  (omp-ade-manager--run-open-action nil t t))

(transient-define-prefix omp-ade-manager-open-menu ()
  "Transient for starting or resuming a manager-selected target."
  [["Manager Open"
    ("s" omp-ade-manager-open-start
     :description (lambda () (omp-ade-manager--open-action-description "Start")))
    ("S" omp-ade-manager-open-start-skip-permissions
     :description (lambda () (omp-ade-manager--open-action-description "Start" t)))
    ("c" omp-ade-manager-open-continue
     :description (lambda () (omp-ade-manager--open-action-description "Continue")))
    ("C" omp-ade-manager-open-continue-skip-permissions
     :description (lambda () (omp-ade-manager--open-action-description "Continue" t)))
    ("r" omp-ade-manager-open-resume
     :description (lambda () (omp-ade-manager--open-action-description "Resume")))
    ("R" omp-ade-manager-open-resume-skip-permissions
     :description (lambda () (omp-ade-manager--open-action-description "Resume" t)))]] )

(defun omp-ade--session-status ()
  "Return a string describing the current session status."
  (let ((cli-path (or omp-ade-cli-path "unknown")))
    (if-let* ((session (omp-ade-mcp--get-current-session)))
        (let* ((project-dir (omp-ade-mcp-session-project-dir session))
               (project-name (file-name-nondirectory (directory-file-name project-dir))))
          (propertize (format "Active session in [%s] (%s)" project-name cli-path)
                      'face 'success))
      (propertize (format "No active session (%s)" cli-path)
                  'face 'transient-inactive-value))))

(defun omp-ade--project-dir-locals-file (&optional project-root)
  "Return the dir-locals file for PROJECT-ROOT."
  (expand-file-name dir-locals-file
                    (file-name-as-directory
                     (or project-root (omp-ade--get-project-root)))))

(defun omp-ade--refuse-remote-project-cli-path ()
  "Refuse the project-local CLI path when the Session owning the current
buffer has a host: a project-local CLI path names a local filesystem
location, which has no meaning for a remote Agent (FR-013)."
  (when-let* ((session (omp-ade-session-for-buffer))
              (host (omp-ade-session-host session)))
    (user-error "Project-local CLI path is a local-only setting; refusing for remote host %s" host)))

(defun omp-ade--save-project-dir-local-cli-path (operation &optional cli-path project-root)
  "Persist a project-local CLI path using OPERATION at PROJECT-ROOT.
OPERATION is either `set' or `clear'.  CLI-PATH is used when OPERATION is `set'.
Refuse when the Session owning the current buffer has a host: a
project-local CLI path names a local filesystem location, which has
no meaning for a remote Agent (FR-013)."
  (omp-ade--refuse-remote-project-cli-path)
  (let* ((root (file-name-as-directory
                (or project-root (omp-ade--get-project-root))))
         (file (omp-ade--project-dir-locals-file root))
         (existing-buffer (find-buffer-visiting file)))
    (when (or (eq operation 'set)
              (file-exists-p file))
      (save-window-excursion
        (save-current-buffer
          (pcase operation
            ('set
             (add-dir-local-variable nil 'omp-ade-cli-path cli-path file))
            ('clear
             (delete-dir-local-variable nil 'omp-ade-cli-path file)))
          (when-let* ((buffer (get-file-buffer file)))
            (with-current-buffer buffer
              (save-buffer))
            (unless existing-buffer
              (kill-buffer buffer))))))))

(defun omp-ade-toggle-window ()
  "Toggle visibility of Session window.
If called from a Claude terminal buffer, toggle that window.
Otherwise, if multiple sessions exist, prompt for selection."
  (interactive)
  (omp-ade-toggle))

(defun omp-ade-show-version-info ()
  "Show detailed version information for Agent CLI."
  (interactive)
  (if (omp-ade--ensure-cli)
      (let ((version-output
             (with-temp-buffer
               (call-process omp-ade-cli-path nil t nil "--version")
               (buffer-string))))
        (with-output-to-temp-buffer "*OMP ADE CLI Version*"
          (princ "Agent CLI Version Information\n")
          (princ "===================================\n\n")
          (princ version-output)
          (princ "\n\nExecutable path: ")
          (princ (executable-find omp-ade-cli-path))))
    (user-error "Agent CLI not available")))

(defun omp-ade-show-mcp-sessions ()
  "Show information about active MCP sessions."
  (interactive)
  (let ((sessions (omp-ade-mcp--active-sessions)))
    (if sessions
        (with-output-to-temp-buffer "*OMP ADE MCP Sessions*"
          (princ "Active MCP Sessions\n")
          (princ "==================\n\n")
          (dolist (session sessions)
            (princ (format "Project: %s\n" (omp-ade-mcp-session-project-dir session)))
            (princ (format "  Port: %d\n" (omp-ade-mcp-session-port session)))
            (princ (format "  Connected: %s\n"
                           (if (omp-ade-mcp-session-client session) "Yes" "No")))
            (princ (format "  Buffer: %s\n"
                           (if (omp-ade-mcp-session-last-buffer session)
                               (buffer-name (omp-ade-mcp-session-last-buffer session))
                             "None")))
            (princ "\n")))
      (omp-ade-log "No active MCP sessions"))))

(defun omp-ade-show-active-ports ()
  "Show active ports used by MCP servers."
  (interactive)
  (let ((sessions (omp-ade-mcp--active-sessions)))
    (if sessions
        (with-output-to-temp-buffer "*OMP ADE Active Ports*"
          (princ "Active MCP Server Ports\n")
          (princ "======================\n\n")
          (dolist (session sessions)
            (princ (format "Port %d: %s\n"
                           (omp-ade-mcp-session-port session)
                           (abbreviate-file-name (omp-ade-mcp-session-project-dir session))))))
      (omp-ade-log "No active MCP servers"))))

(defun omp-ade-toggle-debug-mode ()
  "Toggle OMP ADE debug mode."
  (interactive)
  (setq omp-ade-debug (not omp-ade-debug))
  (omp-ade-log "Debug mode %s" (if omp-ade-debug "enabled" "disabled")))

;;; Transient Infix Classes

(transient-define-suffix omp-ade--set-window-side (side)
  "Set window side."
  :description "Set window side"
  (interactive (list (intern (completing-read "Window side: "
                                              '("left" "right" "top" "bottom")
                                              nil t nil nil
                                              (symbol-name omp-ade-window-side)))))
  (setq omp-ade-window-side side)
  (omp-ade-log "Window side set to %s" side))

(transient-define-suffix omp-ade--set-window-width (width)
  "Set window width."
  :description "Set window width"
  (interactive (list (read-number "Window width: " omp-ade-window-width)))
  (setq omp-ade-window-width width)
  (omp-ade-log "Window width set to %d" width))

(transient-define-suffix omp-ade--set-window-height (height)
  "Set window height."
  :description "Set window height"
  (interactive (list (read-number "Window height: " omp-ade-window-height)))
  (setq omp-ade-window-height height)
  (omp-ade-log "Window height set to %d" height))

(transient-define-suffix omp-ade--set-cli-path (path)
  "Set CLI path."
  :description "Set CLI path"
  (interactive (list (read-file-name "Claude CLI path: " nil omp-ade-cli-path t)))
  (setq omp-ade-cli-path path)
  (omp-ade-log "CLI path set to %s" path))

(transient-define-suffix omp-ade--set-project-agent (agent)
  "Set a project-local agent in .dir-locals.el."
  :description "Set project agent"
  (interactive
   (list (omp-ade--read-agent
          "Project agent: "
          (and (member omp-ade-cli-path
                       (mapcar #'cdr omp-ade-agent-definitions))
               omp-ade-cli-path))))
  (omp-ade--refuse-remote-project-cli-path)
  (let ((project-root (omp-ade--get-project-root)))
    (omp-ade--save-project-dir-local-cli-path 'set agent project-root)
    (setq-local omp-ade-cli-path agent)
    (omp-ade-log "Project agent set to %s in %s" agent project-root)))

(transient-define-suffix omp-ade--clear-project-agent ()
  "Clear the project-local agent override from .dir-locals.el."
  :description "Clear project agent"
  (interactive)
  (omp-ade--refuse-remote-project-cli-path)
  (let ((project-root (omp-ade--get-project-root)))
    (omp-ade--save-project-dir-local-cli-path 'clear nil project-root)
    (kill-local-variable 'omp-ade-cli-path)
    (omp-ade-log "Project agent cleared in %s" project-root)))

(transient-define-suffix omp-ade--set-cli-extra-flags (flags)
  "Set additional CLI flags."
  :description "Set additional CLI flags"
  (interactive (list (read-string "Additional CLI flags: " omp-ade-cli-extra-flags)))
  (setq omp-ade-cli-extra-flags flags)
  (omp-ade-log "CLI extra flags set to %s" flags))

(transient-define-suffix omp-ade--set-system-prompt (prompt)
  "Set the system prompt to append."
  :description "Set system prompt"
  (interactive (list (if omp-ade-system-prompt
                         (read-string "System prompt (leave empty to disable): "
                                      omp-ade-system-prompt)
                       (read-string "System prompt: "))))
  (setq omp-ade-system-prompt (if (string-empty-p prompt) nil prompt))
  (omp-ade-log "System prompt %s"
               (if omp-ade-system-prompt
                   (format "set to: %s" omp-ade-system-prompt)
                 "disabled")))

;;; Transient Suffix Functions

(transient-define-suffix omp-ade--toggle-focus-on-open ()
  "Toggle focus on open setting."
  (interactive)
  (setq omp-ade-focus-on-open (not omp-ade-focus-on-open))
  (omp-ade-log "Focus on open %s" (if omp-ade-focus-on-open "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-focus-after-ediff ()
  "Toggle focus after ediff setting."
  (interactive)
  (setq omp-ade-focus-claude-after-ediff (not omp-ade-focus-claude-after-ediff))
  (omp-ade-log "Focus after ediff %s" (if omp-ade-focus-claude-after-ediff "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-show-claude-in-ediff ()
  "Toggle showing Claude window during ediff."
  (interactive)
  (setq omp-ade-show-claude-window-in-ediff (not omp-ade-show-claude-window-in-ediff))
  (omp-ade-log "Show Claude window in ediff %s" (if omp-ade-show-claude-window-in-ediff "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-use-side-window ()
  "Toggle use side window setting."
  (interactive)
  (setq omp-ade-use-side-window (not omp-ade-use-side-window))
  (omp-ade-log "Use side window %s" (if omp-ade-use-side-window "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-use-ide-diff ()
  "Toggle IDE diff viewer setting."
  (interactive)
  (setq omp-ade-use-ide-diff (not omp-ade-use-ide-diff))
  (omp-ade-log "IDE diff viewer %s" (if omp-ade-use-ide-diff "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-switch-tab-on-ediff ()
  "Toggle tab switching on ediff setting."
  (interactive)
  (setq omp-ade-switch-tab-on-ediff (not omp-ade-switch-tab-on-ediff))
  (omp-ade-log "Switch tab on ediff %s" (if omp-ade-switch-tab-on-ediff "enabled" "disabled")))

(transient-define-suffix omp-ade--toggle-cli-debug ()
  "Toggle CLI debug mode."
  (interactive)
  (setq omp-ade-cli-debug (not omp-ade-cli-debug))
  (omp-ade-log "CLI debug mode %s" (if omp-ade-cli-debug "enabled" "disabled")))

(defun omp-ade--save-config ()
  "Save current configuration to custom file."
  (interactive)
  (customize-save-variable 'omp-ade-window-side omp-ade-window-side)
  (customize-save-variable 'omp-ade-window-width omp-ade-window-width)
  (customize-save-variable 'omp-ade-window-height omp-ade-window-height)
  (customize-save-variable 'omp-ade-focus-on-open omp-ade-focus-on-open)
  (customize-save-variable 'omp-ade-focus-claude-after-ediff omp-ade-focus-claude-after-ediff)
  (customize-save-variable 'omp-ade-show-claude-window-in-ediff omp-ade-show-claude-window-in-ediff)
  (customize-save-variable 'omp-ade-use-ide-diff omp-ade-use-ide-diff)
  (customize-save-variable 'omp-ade-switch-tab-on-ediff omp-ade-switch-tab-on-ediff)
  (customize-save-variable 'omp-ade-use-side-window omp-ade-use-side-window)
  (customize-save-variable 'omp-ade-cli-path omp-ade-cli-path)
  (customize-save-variable 'omp-ade-cli-extra-flags omp-ade-cli-extra-flags)
  (customize-save-variable 'omp-ade-system-prompt omp-ade-system-prompt)
  (omp-ade-log "Configuration saved to custom file"))

;;; Transient Menus

(transient-define-suffix omp-ade-manager-set-sort-by (sort-by)
  "Set the manager session sort key."
  (interactive
   (list (intern
          (completing-read
           "Sort manager sessions by: "
           '("name" "created-at")
           nil t nil nil
           (symbol-name omp-ade-manager-sort-by)))))
  (setq omp-ade-manager-sort-by sort-by)
  (unless (derived-mode-p 'omp-ade-manager-pin-order-mode)
    (when (omp-ade-manager--clear-manual-order)
      (message "Sort changed; manual session order cleared")))
  (omp-ade-manager--refresh-sidebar-state)
  (when (derived-mode-p 'omp-ade-manager-pin-order-mode)
    (omp-ade-manager--pin-order-resync)))

(transient-define-suffix omp-ade-manager-toggle-sort-reverse ()
  "Toggle reverse manager session sorting."
  (interactive)
  (setq omp-ade-manager-sort-reverse
        (not omp-ade-manager-sort-reverse))
  (unless (derived-mode-p 'omp-ade-manager-pin-order-mode)
    (when (omp-ade-manager--clear-manual-order)
      (message "Sort changed; manual session order cleared")))
  (omp-ade-manager--refresh-sidebar-state)
  (when (derived-mode-p 'omp-ade-manager-pin-order-mode)
    (omp-ade-manager--pin-order-resync)))

(transient-define-prefix omp-ade-manager-sort-menu ()
  "Configure manager session sorting."
  [["Manager Session Sorting"
    ("s" omp-ade-manager-set-sort-by
     :description
     (lambda ()
       (format "Sort by (%s)" omp-ade-manager-sort-by))
     :transient t)
    ("r" omp-ade-manager-toggle-sort-reverse
     :description
     (lambda ()
       (format "Reverse order (%s)"
               (if omp-ade-manager-sort-reverse "ON" "OFF")))
     :transient t)]])

;;;###autoload (autoload 'omp-ade-manager-copy-menu "omp-ade-transient" "Copy a detail of the manager row at point." t)
(transient-define-prefix omp-ade-manager-copy-menu ()
  "Copy a detail of the manager row at point."
  [["Copy Row Detail"
    ("y" "Path" omp-ade-manager-copy-path-at-point)
    ("b" "Branch" omp-ade-manager-copy-branch-at-point)
    ("z" "Zmx name" omp-ade-manager-copy-zmx-name-at-point)]])

;;;###autoload (autoload 'omp-ade-manager-remote-worktree-menu "omp-ade-transient" "Open, create, or show results for a remote Worktree." t)
(transient-define-prefix omp-ade-manager-remote-worktree-menu ()
  "Open, create, or show results for a remote Worktree.
This never contacts a host while the menu itself is displayed."
  [["Remote Worktree"
    ("o" "Open remote worktree" omp-ade-manager-open-remote)
    ("w" "New remote worktree" omp-ade-manager-new-remote-worktree)
    ("r" "Remote operation results" omp-ade-remote-worktree-show)]])

;;;###autoload (autoload 'omp-ade-manager-dispatch "omp-ade-transient" "Dispatch a manager sidebar command." t)
(transient-define-prefix omp-ade-manager-dispatch ()
  "Dispatch a manager sidebar command."
  [["Switch"
    ("RET" "Switch to session" omp-ade-manager-switch-at-point)
    ("g" "Select row with Avy" omp-ade-manager-avy-switch)
    ("SPC" "Switch (keep focus)" omp-ade-manager-switch-at-point-preserve-focus)
    ("n" "Next session" omp-ade-manager-next-line)
    ("p" "Previous session" omp-ade-manager-previous-line)
    ("C-j" "Next project group" omp-ade-manager-next-project-group)
    ("C-k" "Previous project group" omp-ade-manager-previous-project-group)]
   ["Sessions"
    ("s" "Start session at point" omp-ade-manager-start-session-at-point)
    ("S" "Fork session" omp-ade-manager-fork-at-point)
    ("a" "Attach to zmx session" omp-ade-attach)
    ("A" "Attach zmx sessions (select)" omp-ade-attach-select)
    ("c" "Reattach remote session" omp-ade-manager-reattach-at-point)
    ("K" "Stop session (confirm)" omp-ade-manager-stop-at-point)
    ("d" "Disconnect (keep row)" omp-ade-manager-disconnect-at-point)
    ("D" "Detach zmx session" omp-ade-manager-detach-at-point)
    ("X" "Detach zmx session" omp-ade-manager-detach-at-point)
    ("C" "Cancel pending Project view"
     omp-ade-manager-cancel-project-view-at-point)
    ("o" "Open project/worktree" omp-ade-manager-open)
    ("w" "New worktree" omp-ade-manager-new-worktree)
    ("W" "Remote worktrees" omp-ade-manager-remote-worktree-menu)
    ("r" "Rename session" omp-ade-manager-rename-at-point)
    ("R" "Reset layout" omp-ade-manager-reset-layout-at-point)]
   ["Arrange"
    ("v" omp-ade-manager-toggle-grouped-view
     :description (lambda ()
                    (format "Global view (%s)"
                            (omp-ade-manager--view '(:type global)))))
    ("V" omp-ade-manager-toggle-session-titles
     :description (lambda ()
                    (format "Session titles (%s)"
                            (if omp-ade-manager-show-session-titles
                                "on" "off"))))
    ("f" omp-ade-manager-toggle-focused-view
     :description (lambda ()
                    (format "Focused view (%s)"
                            (if omp-ade-manager-focused-view
                                "on" "off"))))
    ("P" "Toggle pin" omp-ade-manager-toggle-pin)
    ("E" "Edit session order" omp-ade-manager-edit-pin-order)
    ("M-p" "Move row up (lone group)" omp-ade-manager-move-up)
    ("M-n" "Move row down (lone group)" omp-ade-manager-move-down)
    ("M-P" "Move group up" omp-ade-manager-move-group-up)
    ("M-N" "Move group down" omp-ade-manager-move-group-down)
    ("C-s" "Sort menu" omp-ade-manager-sort-menu)
    ("m" "Refresh remote metadata" omp-ade-manager-refresh-remote-metadata)
    ("y" "Copy row detail" omp-ade-manager-copy-menu)
    ("G" "Refresh" omp-ade-manager-refresh)]])

;;;###autoload (autoload 'omp-ade-menu "omp-ade-transient" "OMP ADE main menu." t)
(transient-define-prefix omp-ade-menu ()
  "OMP ADE main menu."
  [:description omp-ade--session-status]
  ["OMP ADE" :description omp-ade--session-status
   ["Session Management"
    ("s" omp-ade--start-if-no-session :description omp-ade--start-description)
    ("S" omp-ade--start-skip-permissions :description omp-ade--start-skip-description)
    ("d" omp-ade--current-directory-if-no-session :description omp-ade--current-directory-description)
    ("D" omp-ade--current-directory-skip-permissions :description omp-ade--current-directory-skip-description)
    ("c" omp-ade--continue-if-no-session :description omp-ade--continue-description)
    ("C" omp-ade--continue-skip-permissions :description omp-ade--continue-skip-description)
    ("r" omp-ade--resume-if-no-session :description omp-ade--resume-description)
    ("R" omp-ade--resume-skip-permissions :description omp-ade--resume-skip-description)
    ("N" "New session" omp-ade-new-session)
    ("a" "Attach to zmx session" omp-ade-attach)
    ("A" "Attach zmx sessions (select)" omp-ade-attach-select)
    ("y" "Copy zmx session name" omp-ade-copy-zmx-name)
    ("q" "Stop current session" omp-ade-stop)
    ("l" "List related sessions" omp-ade-list-related-sessions)
    ("L" "List all sessions" omp-ade-list-sessions)]
   ["Manager"
    ("t" "Toggle default manager" omp-ade-manager-toggle-sidebar)
    ("T" "Toggle global manager" omp-ade-manager-toggle-global-sidebar)
    ("o" "Open from visible manager" omp-ade-transient-manager-open)
    ("w" "Toggle repo manager" omp-ade-manager-toggle-repo-sidebar)
    ("n" "Next manager session" omp-ade-manager-next-line)
    ("p" "Previous manager session" omp-ade-manager-previous-line)
    ("v" "Rename manager session" omp-ade-manager-rename-at-point)
    ("P" "Pin current manager session" omp-ade-manager-toggle-current-session-pin)
    ("E" "Edit manager session order" omp-ade-manager-edit-pin-order)
    ("1" "Manager slot 1" (lambda () (interactive) (omp-ade-manager-switch-by-slot 1)))
    ("2" "Manager slot 2" (lambda () (interactive) (omp-ade-manager-switch-by-slot 2)))
    ("3" "Manager slot 3" (lambda () (interactive) (omp-ade-manager-switch-by-slot 3)))
    ("4" "Manager slot 4" (lambda () (interactive) (omp-ade-manager-switch-by-slot 4)))
    ("5" "Manager slot 5" (lambda () (interactive) (omp-ade-manager-switch-by-slot 5)))
    ("6" "Manager slot 6" (lambda () (interactive) (omp-ade-manager-switch-by-slot 6)))
    ("7" "Manager slot 7" (lambda () (interactive) (omp-ade-manager-switch-by-slot 7)))
    ("8" "Manager slot 8" (lambda () (interactive) (omp-ade-manager-switch-by-slot 8)))
    ("9" "Manager slot 9" (lambda () (interactive) (omp-ade-manager-switch-by-slot 9)))
    ("0" "Manager slot 10" (lambda () (interactive) (omp-ade-manager-switch-by-slot 10)))
    ("M" "Focus manager" omp-ade-manager-focus)
    ("z" "Sort manager sessions" omp-ade-manager-sort-menu)
    ("G" "Refresh manager" omp-ade-manager-refresh)]
   ["Navigation"
    ("b" "Switch to Claude buffer" omp-ade-switch-to-buffer)
    ;; ("w" "Toggle window visibility" omp-ade-toggle-window)
    ;; ("W" "Toggle recent window" omp-ade-toggle-recent)
    ]
   ["Interaction"
    ("i" "Insert" omp-ade-insert-menu)
    ("@" "Send current file @path" omp-ade-send-current-file)
    ("#" "Send current file path[:range]" omp-ade-send-current-file-line-reference)
    ("f" "Send file @path" omp-ade-send-file)
    ("F" "Send file @path (from root)" omp-ade-send-file-from-root)
    ("h" "Send file @path (from home, full path)" omp-ade-send-file-from-home)
    ("e" "Send escape key" omp-ade-send-escape)
    ("x" "Clear (double escape)" omp-ade-send-double-escape)]
   ["Submenus"
    ("<f12>" "Configuration" omp-ade-config-menu)
    ("<f11>" "Debugging" omp-ade-debug-menu)]])

(transient-define-prefix omp-ade-insert-menu ()
  "OMP ADE insert menu."
  ["Insert"
   ("p" "Send project @path" omp-ade-send-project)])

(transient-define-prefix omp-ade-config-menu ()
  "OMP ADE configuration menu."
  ["OMP ADE Configuration"
   ["Window Settings"
    ("s" "Set window side" omp-ade--set-window-side)
    ("w" "Set window width" omp-ade--set-window-width)
    ("h" "Set window height" omp-ade--set-window-height)
    ("f" "Toggle focus on open" omp-ade--toggle-focus-on-open
     :description (lambda () (format "Focus on open (%s)"
                                     (if omp-ade-focus-on-open "ON" "OFF"))))
    ("e" "Toggle focus after ediff" omp-ade--toggle-focus-after-ediff
     :description (lambda () (format "Focus after ediff (%s)"
                                     (if omp-ade-focus-claude-after-ediff "ON" "OFF"))))
    ("E" "Toggle show Claude in ediff" omp-ade--toggle-show-claude-in-ediff
     :description (lambda () (format "Show Claude in ediff (%s)"
                                     (if omp-ade-show-claude-window-in-ediff "ON" "OFF"))))
    ("i" "Toggle IDE diff viewer" omp-ade--toggle-use-ide-diff
     :description (lambda () (format "IDE diff viewer (%s)"
                                     (if omp-ade-use-ide-diff "ON" "OFF"))))
    ("t" "Toggle tab switching on ediff" omp-ade--toggle-switch-tab-on-ediff
     :description (lambda () (format "Tab switch on ediff (%s)"
                                     (if omp-ade-switch-tab-on-ediff "ON" "OFF"))))
    ("u" "Toggle side window" omp-ade--toggle-use-side-window
     :description (lambda () (format "Use side window (%s)"
                                     (if omp-ade-use-side-window "ON" "OFF"))))]
   ["CLI Settings"
    ("p" "Set CLI path" omp-ade--set-cli-path)
    ("P" "Set project agent" omp-ade--set-project-agent)
    ("c" "Clear project agent" omp-ade--clear-project-agent)
    ("x" "Set extra CLI flags" omp-ade--set-cli-extra-flags)
    ("a" "Set system prompt" omp-ade--set-system-prompt)]]
  ["Save"
   ("S" "Save configuration" omp-ade--save-config)])

(transient-define-prefix omp-ade-debug-menu ()
  "OMP ADE debug menu."
  ["OMP ADE Debug"
   ["Status"
    ("S" "Check CLI status" omp-ade-check-status)
    ("v" "Show version info" omp-ade-show-version-info)]
   ["Debug Settings"
    ("d" "Toggle debug mode" omp-ade-toggle-debug-mode
     :description (lambda () (format "Debug mode (%s)"
                                     (if omp-ade-debug "ON" "OFF"))))
    ("D" "Toggle CLI debug mode" omp-ade--toggle-cli-debug
     :description (lambda () (format "CLI debug mode (%s)"
                                     (if omp-ade-cli-debug "ON" "OFF"))))]
   ["Debug Logs"
    ("l" "Show debug log" omp-ade-show-debug)
    ("c" "Clear debug log" omp-ade-clear-debug)]
   ["MCP Server"
    ("m" "Show MCP sessions" omp-ade-show-mcp-sessions)
    ("p" "Show active ports" omp-ade-show-active-ports)]])

(provide 'omp-ade-transient)

;;; omp-ade-transient.el ends here
