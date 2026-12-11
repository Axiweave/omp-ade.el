;;; omp-ade.el --- Agentic development environment for Oh My Pi and other coding Agents  -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Yoav Orot
;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yoav Orot
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Version: 0.2.6
;; Package-Requires: ((emacs "28.1") (websocket "1.12") (transient "0.9.0") (web-server "0.1.2") (persist "0.6.1") (with-editor "3.4.2") (avy "0.5.0"))
;; Keywords: ai, claude, code, assistant, mcp, websocket
;; URL: https://github.com/axiweave/omp-ade.el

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

;; OMP ADE is an agentic development environment (ADE) for Oh My Pi
;; and other coding Agents.  It runs project-aware terminal Sessions
;; of coding Agents in Emacs.  Oh My Pi (omp) is the main Agent.
;; Claude Code, Codex, OpenCode, and Pi are also supported.
;;
;; For Claude Code, this package also starts a WebSocket server that
;; the Claude Code CLI connects to through the Model Context Protocol
;; (MCP), for file operations, diagnostics, and editor state.  It
;; supports multiple concurrent sessions per project.
;;
;; Features:
;; - Automatic IDE mode activation when starting Claude
;; - MCP WebSocket server for bidirectional communication
;; - Project-aware sessions with automatic working directory detection
;; - Clean session management with automatic cleanup on exit
;; - Selection and buffer state tracking
;; - Tool support for file operations, diagnostics, and more
;; - Emacs MCP tools for xref and project navigation
;;
;; Usage:
;; M-x omp-ade - Start the Agent for current project
;; M-x omp-ade-continue - Continue most recent conversation in directory
;; M-x omp-ade-resume - Resume the Agent with previous conversation
;; M-x omp-ade-stop - Stop the Agent for current project
;; M-x omp-ade-switch-to-buffer - Switch to project's Session buffer
;; M-x omp-ade-list-sessions - List and switch between all sessions
;; M-x omp-ade-check-status - Check CLI availability and version
;; M-x omp-ade-insert-at-mentioned - Send selected text to Claude
;;
;; Emacs MCP Tools:
;; To enable Emacs tools for Claude, add to your config:
;;   (omp-ade-emacs-tools-setup)

;;; Code:

(require 'cl-lib)
(require 'project)
(require 'subr-x)
(require 'with-editor)
(require 'which-func)
(require 'omp-ade-debug)
(require 'omp-ade-manager)
(require 'omp-ade-mcp)
(require 'omp-ade-mcp-sse-server)
(require 'omp-ade-session)
(require 'omp-ade-session-idle)
(require 'omp-ade-transient)
(require 'omp-ade-mcp-server)
(require 'omp-ade-emacs-tools)
(require 'omp-ade-zmx)

;; External variable declarations
(defvar ghostel-enable-url-detection)
(defvar ghostel-enable-file-detection)
(defvar ghostel--term)
(defvar ghostel--term-rows)
(defvar ghostel--cursor-pos)
(defvar ghostel--cursor-char-pos)
(defvar ghostel--input-mode)
(defvar ghostel-title)
(defvar ghostel-module-auto-install)

;; External function declarations for ghostel
(declare-function ghostel-mode "ghostel" ())
(declare-function ghostel--filter "ghostel" (process output))
(declare-function ghostel-exec "ghostel" (buffer program &optional args))
(declare-function ghostel--adjust-size "ghostel" (window &optional force))
(declare-function omp-ade-remote-worktree-target-for-file
                  "omp-ade-remote-worktree" (filename))
(declare-function omp-ade-remote-project-rpc-directory
                  "omp-ade-remote-project" (host directory))
(declare-function omp-ade-remote-project-rpc-home
                  "omp-ade-remote-project" (host))

;; External function declarations from MCP
(declare-function omp-ade-mcp--get-current-session "omp-ade-mcp" ())
(declare-function omp-ade-mcp--get-session "omp-ade-mcp" (session-id))
(declare-function omp-ade-mcp-session-id "omp-ade-mcp" (session))
(declare-function omp-ade-mcp-session-project-dir "omp-ade-mcp" (session))

;; External function declarations from Magit
(declare-function magit-file-at-point "magit" ())

;;; Customization

(defgroup omp-ade nil
  "Oh My Pi and coding Agent integration for Emacs."
  :group 'tools
  :prefix "omp-ade-")

(defconst omp-ade-agent-definitions
  '(("Claude Code" . "claude")
    ("Codex" . "codex")
    ("OpenCode" . "opencode")
    ("Pi" . "pi")
    ("Oh My Pi" . "omp"))
  "Official agent names mapped to their CLI command names.")

(defun omp-ade--agent-completion-candidates ()
  "Return display labels mapped to agent CLI command names."
  (mapcar (lambda (agent)
            (let ((name (car agent))
                  (command (cdr agent)))
              (cons (format "%s (%s)" name command) command)))
          omp-ade-agent-definitions))

(defun omp-ade--read-agent (&optional prompt initial-agent)
  "Read an agent command using PROMPT and INITIAL-AGENT as the default."
  (let* ((choices (omp-ade--agent-completion-candidates))
         (selection
          (completing-read (or prompt "Agent: ") choices nil t nil nil
                           (car (rassoc initial-agent choices)))))
    (cdr (assoc selection choices))))

(defvar omp-ade--suppress-initial-display nil
  "When non-nil, do not display a newly created session buffer immediately.

Manager-driven session switches bind this so a newly created session is only
revealed through the final restored or default layout, not in the current
layout first.")

(defun omp-ade--supported-agent-p (value)
  "Return non-nil when VALUE is a supported project-local agent."
  (and (stringp value)
       (member value (mapcar #'cdr omp-ade-agent-definitions))))

(defcustom omp-ade-cli-path "claude"
  "Path to the Agent CLI executable."
  :type 'string
  :safe #'omp-ade--supported-agent-p
  :group 'omp-ade)

(defcustom omp-ade-buffer-name-function #'omp-ade--default-buffer-name
  "Function to generate buffer names for Sessions.
The function is called with one argument, the working directory,
and should return a string to use as the buffer name."
  :type 'function
  :group 'omp-ade)

(defcustom omp-ade-cli-debug nil
  "When non-nil, launch Claude Code with the -d debug flag."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-cli-extra-flags ""
  "Additional flags to pass to the Agent CLI.
This should be a string of space-separated flags, e.g. \"--model opus\"."
  :type 'string
  :group 'omp-ade)

(defcustom omp-ade-bypass-permissions-by-default t
  "Whether lowercase transient launch actions bypass permissions by default."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-use-with-editor t
  "Whether new sessions use the current Emacs instance as their editor.
This makes editor commands such as C-g in Claude Code and Codex open
their prompt buffer in Emacs."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-system-prompt nil
  "System prompt to append to Claude's default system prompt.
When non-nil, the --append-system-prompt flag will be added with this value.
Set to nil to disable (default)."
  :type '(choice (const :tag "Disabled" nil)
                 (string :tag "System prompt text"))
  :group 'omp-ade)

(defcustom omp-ade-mcp-allowed-tools 'auto
  "Configuration for allowed MCP tools when MCP server is enabled.
Can be one of:
  `auto' - Automatically allow all configured emacs-tools (default)
  nil - Disable the --allowedTools flag
  A string - Custom pattern/tools passed directly to --allowedTools
  A list of strings - List of specific tool names to allow"
  :type '(choice (const :tag "Auto (all emacs-tools)" auto)
                 (const :tag "Disabled" nil)
                 (string :tag "Custom pattern")
                 (repeat :tag "Specific tools" string))
  :group 'omp-ade)

(defcustom omp-ade-window-side 'right
  "Side of the frame where the Session window should appear.
Can be `'left', `'right', `'top', or `'bottom'."
  :type '(choice (const :tag "Left" left)
                 (const :tag "Right" right)
                 (const :tag "Top" top)
                 (const :tag "Bottom" bottom))
  :group 'omp-ade)

(defcustom omp-ade-window-width 90
  "Width of the Session window when opened on left or right."
  :type 'integer
  :group 'omp-ade)

(defcustom omp-ade-window-height 20
  "Height of the Session window when opened on top or bottom."
  :type 'integer
  :group 'omp-ade)

(defcustom omp-ade-focus-on-open t
  "Whether to focus the Session window when it opens."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-focus-claude-after-ediff t
  "Whether to focus the Session window after opening ediff.
When non-nil (default), focus returns to the Session window
after opening ediff.  When nil, focus remains on the ediff control
window, allowing direct interaction with the diff controls."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-show-claude-window-in-ediff t
  "Whether to show the Session window when viewing diffs.
When non-nil (default), the Session window is restored
after opening ediff.  When nil, the Session window remains
hidden during diff viewing, giving you more screen space for the
diff comparison."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-enable-ide-integration t
  "Whether new local sessions connect the Agent to Emacs as an IDE.
When non-nil (default), Claude sessions start the per-session WebSocket
server and get `CLAUDE_CODE_SSE_PORT' and `ENABLE_IDE_INTEGRATION', and
Oh My Pi sessions start the shared SSE server.  When nil, sessions run
as plain terminals: no IDE diffs, selection context, or @-mentions."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-use-ide-diff t
  "Whether to use IDE diff viewer for file differences.
When non-nil (default), Claude Code will open an IDE diff viewer
(ediff) when showing file changes.  When nil, Claude Code will
display diffs in the terminal instead."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-switch-tab-on-ediff t
  "Whether to switch back to Claude's original tab when opening ediff.
When non-nil (default), Claude Code will switch back to the tab
where Claude Code was started when opening an ediff session.
When nil, the current tab remains active when ediff is opened."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-use-side-window t
  "Whether to display the Session in a side window.
When non-nil (default), the Session opens in a dedicated side window
controlled by `omp-ade-window-side' and related settings.
When nil, the Session opens in a regular buffer that follows standard
display-buffer behavior."
  :type 'boolean
  :group 'omp-ade)


(defcustom omp-ade-prevent-reflow-glitch t
  "Workaround for Session terminal scrolling bug #1422.
When non-nil (default), prevents the terminal from reflowing on height-only
changes which can trigger uncontrollable scrolling in the Agent.
See: https://github.com/anthropics/claude-code/issues/1422
This setting should be removed once the upstream bug is fixed."
  :type 'boolean
  :group 'omp-ade)


(defcustom omp-ade-terminal-initialization-delay 0.1
  "Initialization delay for terminal stability.
Provides a brief stabilization period when launching terminals
to ensure proper layout calculation and rendering.

The delay allows terminals to complete initial dimension calculations,
preventing display artifacts like prompt misalignment and cursor
positioning errors.  The 100ms default ensures reliable initialization
without noticeable latency."
  :type 'number
  :group 'omp-ade)


(defconst omp-ade--temporary-prompt-buffer-regexp
  "^/\\(?:private/\\)?\\(?:tmp\\|var/folders/.*/T\\)/.*\\.\\(?:zsh\\|md\\)\\'"
  "Regexp matching transient prompt buffers opened by CLI tools.")

(defcustom omp-ade-prompt-buffer-patterns
  (list omp-ade--temporary-prompt-buffer-regexp
        "claude-prompt.*\\.md\\'"
        "\\.claude/plans/.*\\.md\\'")
  "List of regexps to identify transient prompt and plan buffers.
Each regexp is matched against `buffer-file-name'.  Used by
`omp-ade--find-prompt-buffer' to locate a visible
prompt or plan editing buffer."
  :type '(repeat regexp)
  :group 'omp-ade)

(defcustom omp-ade-switch-after-send nil
  "Whether to switch to the target buffer after sending content.
When non-nil, send commands will select the window of the buffer
that received the text.  For commands that send to a prompt buffer,
the prompt buffer window is selected.  For commands that send to
the terminal, the terminal window is selected.  Only switches if
the target window is already visible."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-switch-on-spawn t
  "Whether to switch to a Session after Emacs attaches it on request.
When an Oh My Pi Session announces a Sibling Session it spawned, or
`omp-ade-adopt-session' names a Session, Emacs attaches it.
When non-nil, Emacs then switches the current frame to it, but only
while a manager sidebar is visible there.  The attach is asynchronous,
and a switch rebuilds the frame's layout, so without the sidebar the
frame shows other work, such as another perspective.  When nil, the
selected window keeps its buffer.  The Master Session rules in
`omp-ade--spawn-switch-p' come first: a Worker Session and a
Session that the Master Session spawned never get the focus, and the
master that `omp-ade-master' opens always shows, in a side
window when no manager sidebar is visible."
  :type 'boolean
  :group 'omp-ade)

;;; Constants

(defconst omp-ade--active-editor-notification-delay 0.1
  "Delay in seconds before sending active editor notification after connection.")

;;; Variables

(defvar omp-ade--cli-available nil
  "Whether Agent CLI is available and detected.")

;; `master-mode' is `on' or `off' from the omp title brand, or nil before
;; the Session reports it; see `omp-ade--title-master-mode'.
(cl-defstruct (omp-ade-session
               (:constructor omp-ade-session-create))
  id directory process buffer cli-type cli-session-id order created-at last-accessed-at custom-name title zmx-name pid host group-metadata master master-mode)

(defvar omp-ade--sessions (make-hash-table :test #'equal)
  "Live sessions keyed by generated session ID.")

(defvar omp-ade--session-order-counters (make-hash-table :test #'equal)
  "Last assigned session order keyed by normalized directory.")

(defvar omp-ade--last-accessed-buffer nil
  "The most recently accessed Session buffer.")

(defvar omp-ade--live-prompt-terminal-window-sync-timer nil
  "Timer used to coalesce deferred live-prompt terminal window sync passes.")


(defvar-local omp-ade--session-cli-type nil
  "Resolved CLI type for the current session buffer.")

(defun omp-ade--current-cli-type ()
  "Return the CLI type for the current buffer or current configuration."
  (or omp-ade--session-cli-type
      (omp-ade--configured-cli-type)))


(defun omp-ade--find-prompt-buffer ()
  "Find a visible buffer whose file name matches a prompt/plan pattern.
Scans all windows on all visible frames.  Returns the first
matching buffer, or nil."
  (let ((result nil))
    (walk-windows
     (lambda (win)
       (unless result
         (let* ((buf (window-buffer win))
                (name (buffer-file-name buf))
                (fname (and name (or (file-remote-p name 'localname) name))))
           (when (and fname
                      (cl-some (lambda (pat) (string-match-p pat fname))
                               omp-ade-prompt-buffer-patterns))
             (setq result buf)))))
     'no-minibuffer 'visible)
    result))

(defun omp-ade--prompt-buffer-send-string (string)
  "Insert STRING into the first visible prompt/plan buffer at point.
Returns the buffer on success, or nil if no prompt buffer is visible."
  (when-let* ((buf (omp-ade--find-prompt-buffer)))
    (with-current-buffer buf
      (insert string)
      (let ((target-point (point)))
        (dolist (win (get-buffer-window-list buf nil t))
          (when (window-live-p win)
            (set-window-point win target-point)))))
    buf))

(defun omp-ade--format-insertion (body)
  "Format BODY for insertion at point.
Prepends a space unless point is at beginning of buffer or after
whitespace, and always appends a trailing space."
  (concat
   (if-let* ((prev (char-before)))
       (if (eq (char-syntax prev) ?\s) "" " ")
     "")
   body
   " "))

(defun omp-ade--any-visible-session-buffer ()
  "Return a live Session buffer with a window on this frame.
Returns nil if no session buffer currently has a visible window."
  (let (found)
    (maphash (lambda (_id session)
               (unless found
                 (let ((buffer (omp-ade-session-buffer session)))
                   (when (and buffer (buffer-live-p buffer) (get-buffer-window buffer))
                     (setq found buffer)))))
             omp-ade--sessions)
    found))

(defcustom omp-ade-file-reference-picker-function nil
  "Function that reads a file name to reference for the target Session.
The function is called with SEARCH-DIRECTORY, the directory to search,
and HOST, the Session host or nil for a local Session.  It returns an
absolute file name, or a file name relative to SEARCH-DIRECTORY, which
the package resolves without a transport call.

A nil value uses the built-in picker: `read-file-name' from
SEARCH-DIRECTORY, or the project file list for a local Session without
a prefix argument.  Set this to a flat search such as `fd' through
`consult' to pick a remote file by search instead of by directory.
It reads the file for `omp-ade-send-file' only.  A prefix
argument, and `omp-ade-send-file-from-home', keep
`read-file-name'."
  :type '(choice (const :tag "Built-in picker" nil) function)
  :group 'omp-ade)

(defun omp-ade--reference-target-buffer ()
  "Return the session buffer a file reference would be sent to, or nil.
Prefers any session buffer visible on this frame, then falls back
to the project-associated session."
  (or (omp-ade--any-visible-session-buffer)
      (omp-ade--get-session-buffer)))

(defun omp-ade--reference-tilde-name-p (name)
  "Return non-nil when NAME needs its transport to resolve a tilde.
NAME is an editor remote name that carries a tilde.  A live prompt
produces one: `abbreviate-file-name' writes the account home that way,
`substitute-in-file-name' leaves it unchanged, and `read-file-name'
returns the name it read.  Only the RPC client knows that home, so the
name expands only when that client is available."
  (and (string-prefix-p "/rpc:" name)
       (string-match-p "~" name)
       (require 'omp-ade-remote-project nil t)
       (omp-ade-remote-project-target-available-p)))

(defun omp-ade--absolute-name (name directory)
  "Return NAME as an absolute file name, resolved against DIRECTORY.
An absolute NAME resolves to itself, so an editor remote name reaches
its file name handler only to expand a tilde.  A relative NAME joins
DIRECTORY by string when DIRECTORY is an editor remote name, so the
transport never sees the name.  Every other NAME resolves against
DIRECTORY locally."
  (let ((resolved
         (cond
          ((file-name-absolute-p name) name)
          ((string-prefix-p "/rpc:" directory)
           (concat directory (unless (string-suffix-p "/" directory) "/") name))
          (t (expand-file-name name directory)))))
    (if (omp-ade--reference-tilde-name-p resolved)
        (expand-file-name resolved)
      resolved)))

(defun omp-ade--pick-file-name (directory host &optional from-directory)
  "Return a file name to reference, searched in DIRECTORY on HOST.
HOST non-nil names that machine in the prompt.  FROM-DIRECTORY non-nil
forces the built-in `read-file-name' picker.  Otherwise
`omp-ade-file-reference-picker-function' picks the file when
it is set.  A pick that names no absolute file resolves against
DIRECTORY."
  (omp-ade--absolute-name
   (if (and (null from-directory)
            omp-ade-file-reference-picker-function)
       (funcall omp-ade-file-reference-picker-function directory host)
     (read-file-name (if host (format "File (%s): " host) "File: ")
                     directory))
   directory))

(defun omp-ade--reference-remote-session (target-buffer)
  "Return the remote Session that TARGET-BUFFER references, or nil.
TARGET-BUFFER defaults to the resolved reference target."
  (let* ((target (or target-buffer (omp-ade--reference-target-buffer)))
         (session (and target (omp-ade--session-for-buffer target))))
    (and session (omp-ade-session-host session) session)))

(defun omp-ade--file-reference-path (file &optional target-buffer remote-aware absolute)
  "Return FILE formatted for a reference sent to TARGET-BUFFER's session.
FILE is absolute.  Use a relative path inside the Session directory,
or an absolute path outside it.  TARGET-BUFFER defaults to the resolved
reference target.  Without a target, use the current project root.
When REMOTE-AWARE is non-nil, require matching remote destinations
before converting an RPC filename to a host-local path.  Remote
references require a known Session directory and never use project fallback.
When ABSOLUTE is non-nil, always return the target-visible absolute
path and never relativize it against the Session directory."
  (let* ((target (or target-buffer (omp-ade--reference-target-buffer)))
         (session (and target (omp-ade--session-for-buffer target)))
         (host (and session (omp-ade-session-host session)))
         (remote (and remote-aware
                      (or host (string-prefix-p "/rpc:" file)
                          (file-remote-p file))))
         (root (if session
                   (omp-ade-session-directory session)
                 (unless remote
                   (when-let* ((project (project-current)))
                     (project-root project))))))
    (when remote
      (unless (and host (omp-ade-zmx--valid-directory-p root)
                   (not (file-remote-p root)))
        (user-error "Select a remote Session with a bare absolute directory"))
      (unless (require 'omp-ade-remote-worktree nil t)
        (user-error "Load the remote Worktree module to reference remote files"))
      (let ((source (omp-ade-remote-worktree-target-for-file file)))
        (unless (and source (equal (plist-get source :host) host))
          (user-error "Select a Session on the file's exact remote destination"))
        (setq file (plist-get source :directory))))
    (let* ((file-name-handler-alist (unless remote file-name-handler-alist))
           (default-directory (if remote "/" default-directory))
           (relative (and root (not absolute) (file-relative-name file root))))
      (if (and relative (not (string-prefix-p "../" relative))
               (not (and remote (equal relative ".."))))
          relative
        file))))

(defun omp-ade--reference-browse-directory (target-buffer)
  "Return the directory a home reference browses for TARGET-BUFFER.
A remote Session browses the home directory of its account on the
Session host through the editor's transport, so remote completion
works.  A prompt can name its pick relative to that directory, so the
transport expands a pick that keeps the tilde.  Every other target
browses the local home directory."
  (if-let* ((session (omp-ade--reference-remote-session target-buffer)))
      (progn
        (require 'omp-ade-remote-project)
        (omp-ade-remote-project-rpc-home
         (omp-ade-session-host session)))
    (expand-file-name "~/")))

(defun omp-ade--send-reference-body (reference-body)
  "Send REFERENCE-BODY to the visible prompt buffer or session terminal.
Falls back to any session buffer visible on this frame when the
current buffer has no project-associated session, e.g. when
referencing a file that is not part of a project."
  (let ((buffer (omp-ade--reference-target-buffer)))
    (if-let* ((prompt-buf (omp-ade--find-prompt-buffer)))
        (progn
          (omp-ade--prompt-buffer-send-string
           (with-current-buffer prompt-buf
             (omp-ade--format-insertion reference-body)))
          (omp-ade-debug "Sent file reference to prompt buffer: %s"
                         reference-body)
          (omp-ade--maybe-switch-to-window prompt-buf))
      (if buffer
          (progn
            (with-current-buffer buffer
              (omp-ade--terminal-send-string
               (omp-ade--format-insertion reference-body) t))
            (omp-ade-debug "Sent file reference to the Agent: %s"
                           reference-body)
            (omp-ade--maybe-switch-to-window buffer))
        (user-error "No Session or prompt buffer for this project")))))

(defun omp-ade--sync-terminal-dimensions (buffer window)
  "Synchronize Ghostel process dimensions in BUFFER with WINDOW.
Final display may use a different window than terminal creation."
  (when (and buffer window (buffer-live-p buffer) (window-live-p window)
             (with-current-buffer buffer (derived-mode-p 'ghostel-mode)))
    (with-current-buffer buffer
      (when-let* ((proc (get-buffer-process buffer)))
        (let ((height (window-body-height window))
              (width (window-body-width window)))
          (set-process-window-size proc height width))))))

;;; Terminal Reflow Glitch Prevention
;;
;; This section implements a workaround for Claude Code bug #1422
;; where terminal reflows during height-only changes can cause
;; uncontrollable scrolling. This code should be removed once
;; the upstream bug is fixed.
;; See: https://github.com/anthropics/claude-code/issues/1422


(defun omp-ade--terminal-scroll-mode-active-p ()
  "Return non-nil when the Ghostel terminal is in copy mode."
  (and (derived-mode-p 'ghostel-mode)
       (eq ghostel--input-mode 'copy)))

(defun omp-ade--terminal-working-resize-observer (original-fn &rest args)
  "Suppress working detection while ORIGINAL-FN resizes the Session.
A suppression error is logged and never stops the resize."
  (condition-case err
      (when (and (derived-mode-p 'ghostel-mode)
                 (omp-ade--session-buffer-p (current-buffer)))
        (omp-ade-session-working-suppress-after-resize
         (current-buffer)))
    (error (omp-ade-debug "Resize suppression failed: %S" err)))
  (apply original-fn args))

(defun omp-ade--terminal-reflow-filter (original-fn &rest args)
  "Filter Ghostel reflows to prevent height-only resize triggers."
  (let* ((base-result (apply original-fn args))
         (session-p (and (derived-mode-p 'ghostel-mode)
                         (omp-ade--session-buffer-p (current-buffer))))
         (dimensions-stable t))
    (when session-p
      (dolist (win (get-buffer-window-list (current-buffer) nil t))
        (let* ((new-width (window-width win))
               (cached-width (window-parameter win 'omp-ade-cached-width)))
          (unless (eql new-width cached-width)
            (setq dimensions-stable nil)
            (set-window-parameter win 'omp-ade-cached-width new-width)))))
    (cond
     ((not session-p) base-result)
     ((omp-ade--terminal-scroll-mode-active-p) nil)
     ((not dimensions-stable) base-result)
     (t nil))))

(defun omp-ade--install-terminal-resize-observer ()
  "Install Ghostel resize observation for working-state detection."
  (unless (advice-member-p #'omp-ade--terminal-working-resize-observer
                           'ghostel--adjust-size)
    (advice-add 'ghostel--adjust-size :around
                #'omp-ade--terminal-working-resize-observer)))

(defun omp-ade--remove-terminal-resize-observer ()
  "Remove Ghostel resize observation for working-state detection."
  (advice-remove 'ghostel--adjust-size
                 #'omp-ade--terminal-working-resize-observer))


;;; Helper Functions

(defun omp-ade--default-buffer-name (directory)
  "Generate default buffer name for DIRECTORY."
  (format "*omp[%s]*"
          (file-name-nondirectory (directory-file-name directory))))

(defun omp-ade--get-working-directory ()
  "Get the current working directory (project root or current directory)."
  (if-let* ((project (project-current)))
      (expand-file-name (project-root project))
    (expand-file-name default-directory)))

(defun omp-ade--get-current-directory ()
  "Get the current directory without promoting to the project root."
  (expand-file-name default-directory))

(defun omp-ade--get-project-root ()
  "Get the current project root.
Signal a `user-error' when the current buffer is not in a project."
  (if-let* ((project (project-current nil)))
      (expand-file-name (project-root project))
    (user-error "Not in a project")))

(defun omp-ade--normalize-directory (directory)
  "Return DIRECTORY as a normalized absolute directory name."
  (when directory
    (file-name-as-directory (expand-file-name directory))))

(defun omp-ade--project-key (directory &optional host)
  "Return the project identity for DIRECTORY on HOST.
Keep remote directory text unchanged.  Normalize local directories."
  (if host (cons host directory)
    (omp-ade--normalize-directory directory)))

(defun omp-ade--path-basename (path)
  "Return PATH's final slash-separated component as plain text.
Never consults `file-name-handler-alist'; safe for remote directory
text that is metadata rather than a local filesystem instruction."
  (car (last (split-string path "/" t))))

(defun omp-ade--put-session (session)
  "Store SESSION by its generated ID and return it."
  (puthash (omp-ade-session-id session) session
           omp-ade--sessions)
  session)

(defun omp-ade--get-session (session-id)
  "Return the live session identified by SESSION-ID, or nil."
  (gethash session-id omp-ade--sessions))

(defun omp-ade--set-session-custom-name (session name)
  "Store canonical custom NAME on SESSION and return SESSION."
  (setf (omp-ade-session-custom-name session) name)
  session)

(defun omp-ade--set-session-group-metadata (session metadata)
  "Store METADATA plist on SESSION and return SESSION."
  (setf (omp-ade-session-group-metadata session) metadata)
  session)

(defun omp-ade-session-relocate (buffer directory)
  "Move the Session owning BUFFER to DIRECTORY and redraw the manager.
DIRECTORY arrives from an Agent report.  A local Session accepts only
an existing local absolute directory without control characters.  A
remote Session accepts only a remote file name; see
`omp-ade--relocate-remote'.  The registry is keyed by Session
ID, so the record moves in place.  Return the moved Session, or nil
when nothing changed."
  (when-let* (((stringp directory))
              ((not (string-match-p "[[:cntrl:]]" directory)))
              (session (omp-ade--session-for-buffer buffer)))
    (if (omp-ade-session-host session)
        (omp-ade--relocate-remote session directory)
      (when-let* (((file-name-absolute-p directory))
                  ((not (file-remote-p directory)))
                  ((file-directory-p directory))
                  (normalized (omp-ade--normalize-directory directory))
                  ((not (equal normalized
                               (omp-ade--normalize-directory
                                (omp-ade-session-directory session))))))
        (setf (omp-ade-session-directory session) normalized)
        (omp-ade-manager-refresh-all)
        session))))

(defun omp-ade--relocate-remote (session directory)
  "Move remote SESSION to the path part of remote file name DIRECTORY.
The Agent terminal runs on the Session host, so the TRAMP host part is
ignored.  Store a bare path without a trailing slash (ADR 0003), and
never consult the local file system or open a connection.  A Git row
keeps its group without a branch until the probe that
`omp-ade-manager--note-remote-move' queues replies.  Return
SESSION, or nil when nothing changed."
  (cl-flet ((trim (path)
              (if (and (> (length path) 1) (string-suffix-p "/" path))
                  (substring path 0 -1)
                path)))
    (when-let* ((localname (file-remote-p directory 'localname))
                (bare (trim localname))
                ((omp-ade-zmx--valid-directory-p bare))
                ((not (equal bare (trim (omp-ade-session-directory session))))))
      (let ((metadata (omp-ade-session-group-metadata session)))
        (setf (omp-ade-session-directory session) bare)
        (omp-ade--set-session-group-metadata
         session
         (when (eq (plist-get metadata :kind) 'git)
           (let ((moved (copy-sequence metadata)))
             (setq moved (plist-put moved :directory bare)
                   moved (plist-put moved :branch nil))
             (plist-put moved :worktree-path nil)))))
      (omp-ade-manager-refresh-all)
      (omp-ade-manager--note-remote-move session)
      session)))

(defun omp-ade--session-for-buffer (&optional buffer)
  "Return the live session that owns BUFFER, or nil."
  (let ((buffer (or buffer (current-buffer)))
        found)
    (maphash
     (lambda (_session-id session)
       (when (eq buffer
                 (or (and (buffer-live-p (omp-ade-session-buffer session))
                          (omp-ade-session-buffer session))
                     (omp-ade--session-buffer-from-process
                      (omp-ade-session-process session))))
         (setq found session)))
     omp-ade--sessions)
    found))

(defun omp-ade-session-for-buffer (&optional buffer)
  "Return the Session that owns BUFFER, or nil.
BUFFER defaults to the current buffer.  This is the supported entry
point for code outside this package; it wraps
`omp-ade--session-for-buffer' and makes no remote call."
  (omp-ade--session-for-buffer buffer))

(defun omp-ade-recent-session ()
  "Return the live Session with the newest access time, or nil.
This is the supported entry point for code outside this package when
no buffer or window identifies a Session, for example a temporary
prompt buffer that an Agent opened.  It reads the same
`last-accessed-at' the manager sorts by and makes no remote call."
  (let (recent)
    (maphash
     (lambda (_session-id session)
       (when (and (buffer-live-p (omp-ade-session-buffer session))
                  (or (null recent)
                      (> (or (omp-ade-session-last-accessed-at session) 0)
                         (or (omp-ade-session-last-accessed-at recent) 0))))
         (setq recent session)))
     omp-ade--sessions)
    recent))

(defun omp-ade--session-buffer-for-agent (zmx-name buffer-name)
  "Return the live session buffer identified by ZMX-NAME or BUFFER-NAME.
ZMX-NAME wins because it survives Emacs restarts.  BUFFER-NAME covers
sessions that run without zmx.  A remote session's zmx name or buffer
name never associates local MCP state.  Return nil when neither
matches."
  (let (found)
    (when zmx-name
      (maphash (lambda (_id session)
                 (when (and (not found)
                            (not (omp-ade-session-host session))
                            (equal (omp-ade-session-zmx-name session) zmx-name))
                   (setq found (omp-ade-session-buffer session))))
               omp-ade--sessions))
    (unless found
      (let* ((buffer (and buffer-name (get-buffer buffer-name)))
             (session (and buffer (omp-ade--session-for-buffer buffer))))
        (when (and session (not (omp-ade-session-host session)))
          (setq found buffer))))
    (and (buffer-live-p found) found)))

(defun omp-ade--title-master-mode (title)
  "Return the master-mode report that omp encodes in TITLE, or nil.
omp brands its title `π◆' in master mode and `π' otherwise, so the
result is `on' or `off'.  Any other TITLE, nil included, is no report."
  (when (stringp title)
    (cond ((string-prefix-p "π◆" title) 'on)
          ((string-prefix-p "π" title) 'off))))

(defun omp-ade--record-ghostel-title (&rest _args)
  "Store the current Ghostel title on its live session.
For a local zmx-backed session, mirror a changed title to a zmx
`title' label so `zmx list' shows it in terminals.  A remote
session's title stays local and never contacts either side's zmx.
For an omp session, a title with a brand also sets its `master-mode'.
A change updates the manager items, saves them, and refreshes the
manager, so a saved row keeps the mark even with no sidebar open."
  (when-let* ((session (omp-ade--session-for-buffer)))
    (let ((old (omp-ade-session-title session)))
      (setf (omp-ade-session-title session) ghostel-title)
      (when-let* ((zmx-name (and (not (omp-ade-session-host session))
                                 (omp-ade-session-zmx-name session))))
        (unless (equal (omp-ade-zmx--title-value ghostel-title)
                       (omp-ade-zmx--title-value old))
          (omp-ade-zmx-set-title zmx-name ghostel-title))))
    (when-let* (((eq (omp-ade-session-cli-type session) 'omp))
                (mode (omp-ade--title-master-mode ghostel-title))
                ((not (eq mode (omp-ade-session-master-mode session)))))
      (setf (omp-ade-session-master-mode session) mode)
      (let ((key (omp-ade-session-id session)))
        (dolist (item (omp-ade-manager--all-items))
          (when (equal key (omp-ade-manager-item-session-key item))
            (setf (omp-ade-manager-item-master-mode item) (eq mode 'on)))))
      (omp-ade-manager--save-state)
      (omp-ade-manager-refresh-all))))

(defun omp-ade--record-ghostel-directory ()
  "Move this Ghostel buffer's Session to the directory it just reported.
Runs from `ghostel-directory-change-hook', which fires only on a real
move.  This is the escape-sequence path (the agent's OSC 7, gated by its
own `terminal.reportCwd' setting); the IDE MCP `session_state_changed'
report is the other.  Both land in `omp-ade-session-relocate',
which validates the path and redraws only on a change, so a doubled
report costs one no-op."
  (omp-ade-session-relocate (current-buffer) default-directory))

(defun omp-ade--install-ghostel-title-observer ()
  "Install the Ghostel title and directory observers once."
  (when (and (fboundp 'ghostel--set-title)
             (not (advice-member-p #'omp-ade--record-ghostel-title
                                   'ghostel--set-title)))
    (advice-add 'ghostel--set-title :after
                #'omp-ade--record-ghostel-title))
  (when (boundp 'ghostel-directory-change-hook)
    (add-hook 'ghostel-directory-change-hook
              #'omp-ade--record-ghostel-directory)))

(with-eval-after-load 'ghostel
  (omp-ade--install-ghostel-title-observer))
(defun omp-ade--touch-session-for-buffer (&optional buffer)
  "Mark BUFFER's exact live session as recently accessed."
  (when-let* ((session (omp-ade--session-for-buffer buffer)))
    (omp-ade--touch-session (omp-ade-session-id session))))

(defun omp-ade--next-session-order (directory &optional host)
  "Return the next never-reused positive session order for DIRECTORY.
HOST distinguishes a remote project from a local one with the same
directory text; see `omp-ade--project-key'.  Remembered manager
rows count too, so a new Session never repeats a disconnected row's
order after a restart."
  (let* ((key (omp-ade--project-key directory host))
         (last-order (gethash key omp-ade--session-order-counters 0))
         (live-order
          (cl-loop for session being the hash-values of omp-ade--sessions
                   when (equal key
                               (omp-ade--project-key
                                (omp-ade-session-directory session)
                                (omp-ade-session-host session)))
                   maximize (or (omp-ade-session-order session) 0) into maximum
                   finally return (or maximum 0)))
         (remembered-order
          (cl-loop for item in (omp-ade-manager--all-items)
                   for item-directory = (omp-ade-manager-item-directory item)
                   when (and item-directory
                             (equal key
                                    (omp-ade--project-key
                                     item-directory
                                     (omp-ade-manager-item-host item))))
                   maximize (or (omp-ade-manager-item-order item) 0) into maximum
                   finally return (or maximum 0)))
         (next-order (1+ (max last-order live-order remembered-order))))
    (puthash key next-order omp-ade--session-order-counters)
    next-order))

(defun omp-ade--sessions-for-directory (directory &optional host)
  "Return live sessions for DIRECTORY on HOST, most recently accessed first.
HOST distinguishes a remote project from a local one with the same
directory text; see `omp-ade--project-key'."
  (let ((key (omp-ade--project-key directory host)) sessions)
    (maphash (lambda (session-id _)
               (let ((session (omp-ade--get-session session-id)))
                 (when (equal key
                              (omp-ade--project-key
                               (omp-ade-session-directory session)
                               (omp-ade-session-host session)))
                   (push session sessions))))
             omp-ade--sessions)
    (sort sessions (lambda (a b)
                     (> (or (omp-ade-session-last-accessed-at a) 0)
                        (or (omp-ade-session-last-accessed-at b) 0))))))

(defun omp-ade--preferred-session (directory &optional host)
  "Return the preferred live session for DIRECTORY on exact HOST, or nil."
  (car (omp-ade--sessions-for-directory directory host)))

(defun omp-ade--touch-session (session-id)
  "Mark SESSION-ID as most recently accessed and return its session."
  (when-let* ((session (omp-ade--get-session session-id)))
    (setf (omp-ade-session-last-accessed-at session) (float-time))
    session))

(defun omp-ade--directory-contains-p (parent child)
  "Return non-nil when PARENT contains CHILD."
  (let ((parent (omp-ade--normalize-directory parent))
        (child (omp-ade--normalize-directory child)))
    (and parent child
         (string-prefix-p parent child))))

(defun omp-ade--directory-related-p (directory other-directory)
  "Return non-nil when DIRECTORY and OTHER-DIRECTORY are in the same tree."
  (or (omp-ade--directory-contains-p directory other-directory)
      (omp-ade--directory-contains-p other-directory directory)))

(defun omp-ade--sort-directories-by-specificity (directories)
  "Return DIRECTORIES sorted from most specific to least specific."
  (sort (copy-sequence directories)
        (lambda (left right)
          (> (length (omp-ade--normalize-directory left))
             (length (omp-ade--normalize-directory right))))))

(defun omp-ade--get-related-session-directories (&optional directory)
  "Return active local session directories related to DIRECTORY or the current dir.
A remote session is excluded: its directory is opaque host metadata,
never a local path to compare against another directory."
  (let ((directory (omp-ade--normalize-directory
                    (or directory (omp-ade--get-current-directory))))
        (matches '()))
    (when directory
      (maphash (lambda (session-id _)
                 (let ((session (omp-ade--get-session session-id)))
                   (unless (omp-ade-session-host session)
                     (let ((session-directory (omp-ade-session-directory session)))
                       (when (omp-ade--directory-related-p
                              directory session-directory)
                         (push session-directory matches))))))
               omp-ade--sessions)
      (omp-ade--sort-directories-by-specificity
       (delete-dups matches)))))

(defun omp-ade--get-related-sessions (&optional directory)
  "Return live local sessions related to DIRECTORY or the current directory.
A remote session is excluded; see
`omp-ade--get-related-session-directories'."
  (let ((directory (omp-ade--normalize-directory
                    (or directory (omp-ade--get-current-directory))))
        matches)
    (when directory
      (maphash
       (lambda (_session-id session)
         (when (and (not (omp-ade-session-host session))
                    (buffer-live-p (omp-ade-session-buffer session))
                    (omp-ade--directory-related-p
                     directory (omp-ade-session-directory session)))
           (push session matches)))
       omp-ade--sessions)
      (sort matches
            (lambda (left right)
              (let ((left-directory
                     (omp-ade--normalize-directory
                      (omp-ade-session-directory left)))
                    (right-directory
                     (omp-ade--normalize-directory
                      (omp-ade-session-directory right))))
                (if (equal left-directory right-directory)
                    (> (or (omp-ade-session-last-accessed-at left) 0)
                       (or (omp-ade-session-last-accessed-at right) 0))
                  (> (length left-directory) (length right-directory)))))))))

(defun omp-ade--get-attached-working-directory (&optional fallback-directory)
  "Return the active session directory attached to the current buffer.
When no attached session exists, use FALLBACK-DIRECTORY or the default
project-aware working directory."
  (or (when-let* ((session (omp-ade-mcp--get-current-session)))
        (omp-ade-mcp-session-project-dir session))
      fallback-directory
      (omp-ade--get-working-directory)))

(defun omp-ade--get-buffer-name (&optional directory)
  "Get the buffer name for the Session in DIRECTORY.
If DIRECTORY is not provided, use the current working directory."
  (funcall omp-ade-buffer-name-function
           (or directory (omp-ade--get-working-directory))))

(defun omp-ade--get-session-buffer (&optional directory)
  "Return the Claude session buffer for DIRECTORY or the attached session."
  (let ((attached-directory (or directory
                                (when-let* ((session (omp-ade-mcp--get-current-session)))
                                  (omp-ade-mcp-session-project-dir session))))
        (fallback-directory (or directory
                                (omp-ade--get-working-directory))))
    (or (when-let* ((session (and (null directory)
                                  (omp-ade--session-for-buffer))))
          (or (and (buffer-live-p (omp-ade-session-buffer session))
                   (omp-ade-session-buffer session))
              (omp-ade--session-buffer-from-process
               (omp-ade-session-process session))))
        (when-let* ((session (and attached-directory
                                  (omp-ade--preferred-session
                                   attached-directory))))
          (or (and (buffer-live-p (omp-ade-session-buffer session))
                   (omp-ade-session-buffer session))
              (omp-ade--session-buffer-from-process
               (omp-ade-session-process session))))
        (when-let* ((session (omp-ade--preferred-session
                              fallback-directory)))
          (or (and (buffer-live-p (omp-ade-session-buffer session))
                   (omp-ade-session-buffer session))
              (omp-ade--session-buffer-from-process
               (omp-ade-session-process session))))
        (get-buffer (if attached-directory
                        (omp-ade--get-buffer-name attached-directory)
                      (omp-ade--get-buffer-name))))))

(defun omp-ade--maybe-switch-to-window (buffer)
  "Select BUFFER's window if `omp-ade-switch-after-send' is non-nil.
Only switches if BUFFER has a visible window.  Does nothing if the
variable is nil or the buffer has no visible window."
  (when omp-ade-switch-after-send
    (when-let* ((win (get-buffer-window buffer)))
      (select-window win))))

(defun omp-ade--get-context-buffer ()
  "Return the buffer to use for file/selection context.
If the current buffer is visiting a file, return it directly.
If the current buffer is a Session buffer, find the
most recent visible file-visiting buffer in another window on
the current frame.  Returns nil if no suitable buffer is found."
  (cond
   (buffer-file-name (current-buffer))
   ((omp-ade--session-buffer-p (current-buffer))
    (let ((current (current-buffer)))
      (cl-loop for win in (window-list nil 'no-minibuffer)
               for buf = (window-buffer win)
               when (and (not (eq buf current))
                         (buffer-file-name buf))
               return buf)))))

(defun omp-ade--treemacs-path-at-point ()
  "Return the Treemacs file path at point, or nil when unavailable."
  (when (and (fboundp 'treemacs-current-button)
             (fboundp 'treemacs-safe-button-get))
    (when-let* ((path (if (macrop 'treemacs-safe-button-get)
                          (eval '(treemacs-safe-button-get (treemacs-current-button) :path))
                        (treemacs-safe-button-get (treemacs-current-button) :path)))
                ((stringp path)))
      path)))

(defun omp-ade--get-file-reference-context ()
  "Return a `(FILE . BUFFER)' pair for `omp-ade-send-current-file'.
FILE is the absolute file path to reference.  BUFFER is the source
buffer to inspect for an active line selection, or nil when no line
range should be attached."
  (cond
   (buffer-file-name
    (cons buffer-file-name (current-buffer)))
   ((and (derived-mode-p 'dired-mode)
         (fboundp 'dired-get-filename))
    (when-let* ((path (dired-get-filename nil t)))
      (cons path nil)))
   ((and (derived-mode-p 'magit-status-mode)
         (fboundp 'magit-file-at-point))
    (when-let* ((path (magit-file-at-point t)))
      (cons path nil)))
   ((derived-mode-p 'treemacs-mode)
    (when-let* ((path (omp-ade--treemacs-path-at-point)))
      (cons path nil)))
   ((omp-ade--session-buffer-p (current-buffer))
    (when-let* ((ctx-buf (omp-ade--get-context-buffer)))
      (with-current-buffer ctx-buf
        (when buffer-file-name
          (cons buffer-file-name ctx-buf)))))))

(defun omp-ade--session-buffer-from-process (process)
  "Return the live session buffer attached to PROCESS, if any."
  (cond
   ((bufferp process)
    (and (buffer-live-p process) process))
   ((processp process)
    (when-let* ((buffer (process-buffer process)))
      (and (buffer-live-p buffer) buffer)))))

(defun omp-ade--register-session (session)
  "Register SESSION and install global advice for the first live Session."
  (let* ((process (omp-ade-session-process session))
         (buffer (or (and (buffer-live-p (omp-ade-session-buffer session))
                          (omp-ade-session-buffer session))
                     (omp-ade--session-buffer-from-process process))))
    (when (= (hash-table-count omp-ade--sessions) 0)
      (omp-ade--install-terminal-resize-observer)
      (when (and (eq (omp-ade--current-cli-type) 'claude)
                 omp-ade-prevent-reflow-glitch)
        (advice-add 'ghostel--adjust-size
                    :around #'omp-ade--terminal-reflow-filter)))
    (prog1 (omp-ade--put-session session)
      (when buffer
        (with-current-buffer buffer
          (when (derived-mode-p 'ghostel-mode)
            (omp-ade--record-ghostel-title))))
      (omp-ade-manager-refresh-all))))

(defun omp-ade--cleanup-dead-processes ()
  "Clean up live-session entries whose processes have exited."
  (dolist (session-id (hash-table-keys omp-ade--sessions))
    (when-let* ((session (omp-ade--get-session session-id)))
      (unless (process-live-p (omp-ade-session-process session))
        (omp-ade--cleanup-on-exit session-id)))))

(defun omp-ade--cleanup-all-sessions ()
  "Clean up all active Sessions."
  (dolist (session-id (hash-table-keys omp-ade--sessions))
    (when-let* ((session (omp-ade--get-session session-id)))
      (when (process-live-p (omp-ade-session-process session))
        (omp-ade--cleanup-on-exit session-id)))))

;; Ensure cleanup on Emacs exit
(add-hook 'kill-emacs-hook #'omp-ade--cleanup-all-sessions)

(defun omp-ade--display-buffer-in-side-window (buffer)
  "Display BUFFER in a side window according to customization.
The window is displayed on the side specified by
`omp-ade-window-side' with dimensions from
`omp-ade-window-width' or `omp-ade-window-height'.
If `omp-ade-focus-on-open' is non-nil, the window is selected."
  (let ((window
         (if omp-ade-use-side-window
             ;; Use side window
             (let* ((side omp-ade-window-side)
                    (slot 0)
                    (window-parameters '((no-delete-other-windows . t)))
                    (display-buffer-alist
                     `((,(regexp-quote (buffer-name buffer))
                        (display-buffer-in-side-window)
                        (side . ,side)
                        (slot . ,slot)
                        ,@(when (memq side '(left right))
                            `((window-width . ,omp-ade-window-width)))
                        ,@(when (memq side '(top bottom))
                            `((window-height . ,omp-ade-window-height)))
                        (window-parameters . ,window-parameters)))))
               (display-buffer buffer))
           ;; Use regular buffer
           (display-buffer buffer))))
    ;; Update last accessed buffer whenever we display a Claude buffer
    (setq omp-ade--last-accessed-buffer buffer)
    ;; Select the window to give it focus if configured to do so
    (when (and window omp-ade-focus-on-open)
      (select-window window))
    ;; For bottom/top windows, explicitly set and preserve the height
    (when (and window
               omp-ade-use-side-window
               (memq omp-ade-window-side '(top bottom)))
      (set-window-text-height window omp-ade-window-height)
      (set-window-dedicated-p window t))
    ;; Sync terminal dimensions with the actual window size
    (when window
      (omp-ade--sync-terminal-dimensions buffer window))
    window))

(defun omp-ade--show-session-buffer (buffer)
  "Show session BUFFER, reusing an existing visible Claude window when possible."
  (or (when-let* ((window (get-buffer-window buffer)))
        (when omp-ade-focus-on-open
          (select-window window))
        window)
      (when-let* ((window (cl-loop for win in (window-list nil 'no-minibuffer)
                                   for win-buffer = (window-buffer win)
                                   when (omp-ade--session-buffer-p win-buffer)
                                   return win)))
        (set-window-buffer window buffer)
        (setq omp-ade--last-accessed-buffer buffer)
        (omp-ade--sync-terminal-dimensions buffer window)
        (when omp-ade-focus-on-open
          (select-window window))
        window)
      (omp-ade--display-buffer-in-side-window buffer)))

(defun omp-ade--close-session-windows (buffer)
  "Close every window showing session BUFFER, on any frame.
Killing BUFFER alone leaves an ordinary window alive showing an unrelated
buffer, while a side window is deleted; this makes both layouts behave the
same.  Emacs refuses to delete a frame's sole main window, and that window
keeps whatever buffer the following kill puts in it."
  (dolist (window (get-buffer-window-list buffer 'no-minibuf t))
    (when (window-live-p window)
      (ignore-errors (delete-window window)))))

(defun omp-ade--cleanup-session-resources (session &optional keep-buffer disposition)
  "Clean resources owned by SESSION after it leaves the live registry.
KEEP-BUFFER lets an active buffer kill finish.
DISPOSITION `verified-stop' leaves manager finalization to the Stop caller.
DISPOSITION `failed-remote-launch' forgets every row from the failed launch."
  (let* ((session-id (omp-ade-session-id session))
         (directory (omp-ade-session-directory session))
         (buffer (omp-ade-session-buffer session))
         (cli-type (omp-ade-session-cli-type session))
         (host (omp-ade-session-host session)))
    (when (= (hash-table-count omp-ade--sessions) 0)
      (omp-ade--remove-terminal-resize-observer)
      (advice-remove 'ghostel--adjust-size
                     #'omp-ade--terminal-reflow-filter))
    (when (and (eq cli-type 'claude) (not host))
      (omp-ade-mcp-stop-session session-id)
      (omp-ade-mcp-server-session-ended session-id))
    (cond
     ((eq disposition 'verified-stop))
     ((eq disposition 'failed-remote-launch)
      (omp-ade-manager-session-ended session-id t))
     (t
      (omp-ade-manager-session-ended session-id)))
    (when (and (buffer-live-p buffer)
               (with-current-buffer buffer (derived-mode-p 'ghostel-mode)))
      (when (omp-ade-session-buffer-p buffer)
        (with-current-buffer buffer
          (omp-ade-session-idle-disable)
          (omp-ade-session-tracking--clear-timer)))
      (omp-ade--close-session-windows buffer)
      (unless keep-buffer
        (let ((kill-buffer-query-functions nil))
          (kill-buffer buffer))))
    (omp-ade-debug "Cleaned up Session for %s"
                   (omp-ade--path-basename directory))))

(defun omp-ade--cleanup-on-exit (session-id &optional keep-buffer expected-process disposition)
  "Remove SESSION-ID and clean up only the resources it owns.
The buffer kill hook passes KEEP-BUFFER to prevent a recursive buffer
kill.  EXPECTED-PROCESS is the process a sentinel or kill hook
captured when it was installed; when given, cleanup runs only if it
still matches SESSION-ID's current process, so a stale callback from a
replaced or already-finished attach process cannot tear down a session
it no longer owns.  DISPOSITION reaches
`omp-ade--cleanup-session-resources'.  A nil disposition retains
a disconnected row for a zmx-backed SESSION-ID; a local one is then
forgotten at once when its zmx session is gone.  `verified-stop' and
`failed-remote-launch' forget that row."
  (save-current-buffer
    (when-let* ((session (omp-ade--get-session session-id)))
      (when (or (null expected-process)
                (eq expected-process (omp-ade-session-process session)))
        (let ((remember (and (omp-ade-session-zmx-name session)
                             (not (memq disposition
                                        '(verified-stop failed-remote-launch))))))
          (when remember
            (omp-ade-manager--remember-session session))
          ;; Removing first is the ID-scoped recursion guard for sentinel/hook races.
          (remhash session-id omp-ade--sessions)
          (apply #'omp-ade--cleanup-session-resources session keep-buffer
                 (and disposition (list disposition)))
          (when (and remember (not (omp-ade-session-host session)))
            (omp-ade--verify-remembered-target session-id)))))))

(defun omp-ade--verify-remembered-target (session-id)
  "Forget SESSION-ID's disconnected row once its zmx session is gone.
A dropped link, a detach, and an exited Agent all end the attach
process, so the exit path keeps a disconnected row and cannot tell them
apart on its own.  Ask zmx once: a listed session keeps the row, a
confirmed absence removes it.  A failed or slow query keeps the row.
A local row asks the local zmx server synchronously; a remote row asks
its host asynchronously.  A live Session again under SESSION-ID, or an
in-flight request on the same remote target, cancels the check."
  (when-let* ((item (omp-ade-manager--item-by-session-key session-id))
              (name (omp-ade-manager-item-zmx-name item))
              ((not (omp-ade--get-session session-id))))
    (if-let* ((host (omp-ade-manager-item-host item)))
        (unless (omp-ade--remote-target-pending-reason session-id)
          (condition-case err
              (omp-ade-zmx--call-remote
               host '("list" "--short")
               (lambda (outcome)
                 (when (and (not (omp-ade--get-session session-id))
                            (not (omp-ade--remote-target-pending-reason session-id))
                            (eq t (omp-ade-zmx--list-absence-check
                                   host name outcome)))
                   (omp-ade-log
                    "Forget %s on %s: its zmx session is gone" name host)
                   (omp-ade-manager-session-ended session-id t)))
               (format "omp-ade-remote-verify-%s" session-id))
            (error
             (omp-ade-log "Keep the row for %s; the check failed: %s"
                          session-id (error-message-string err)))))
      (condition-case err
          (unless (member name (omp-ade-zmx-session-names))
            (omp-ade-log "Forget %s: its zmx session is gone" name)
            (omp-ade-manager-session-ended session-id t))
        (error
         (omp-ade-debug "Keep the row for %s; the check failed: %s"
                        session-id (error-message-string err)))))))

;;; CLI Detection

(defun omp-ade--cli-type-for-command (command)
  "Return the CLI type symbol for COMMAND's basename.
Returns \\='claude, \\='codex, \\='opencode, \\='pi, or \\='omp based on the
basename prefix.  Unknown commands fall back to \\='claude."
  (let ((basename (file-name-nondirectory command)))
    (cond
     ((string-prefix-p "opencode" basename) 'opencode)
     ((string-prefix-p "omp" basename) 'omp)
     ((string-prefix-p "pi" basename) 'pi)
     ((string-prefix-p "code" basename) 'codex)
     (t 'claude))))

(defun omp-ade--configured-cli-type ()
  "Detect CLI type from `omp-ade-cli-path'."
  (omp-ade--cli-type-for-command omp-ade-cli-path))

(defun omp-ade--detect-cli ()
  "Detect if Agent CLI is available."
  (let ((available (condition-case nil
                       (eq (call-process omp-ade-cli-path nil nil nil "--version") 0)
                     (error nil))))
    (setq omp-ade--cli-available available)))

(defun omp-ade--ensure-cli ()
  "Ensure Agent CLI is available, detect if needed."
  (unless omp-ade--cli-available
    (omp-ade--detect-cli))
  omp-ade--cli-available)

;;; Commands

(defun omp-ade--toggle-existing-window (existing-buffer _working-dir)
  "Toggle visibility of EXISTING-BUFFER window.
If the window is visible, it will be hidden.
If the window is not visible, it will be shown in a side window."
  (let ((window (get-buffer-window existing-buffer)))
    (if window
        ;; Window is visible, hide it
        (progn
          ;; Track this buffer as last accessed when closing
          (setq omp-ade--last-accessed-buffer existing-buffer)
          (delete-window window)
          (omp-ade-debug "Session window hidden"))
      ;; Window is not visible, show it
      (progn
        (omp-ade--display-buffer-in-side-window existing-buffer)
        ;; Update the original tab when showing the window
        (when-let* ((live-session (omp-ade--session-for-buffer existing-buffer))
                    (session (omp-ade-mcp--get-session
                              (omp-ade-session-id live-session))))
          (when (fboundp 'tab-bar--current-tab)
            (setf (omp-ade-mcp-session-original-tab session) (tab-bar--current-tab))))
        (omp-ade-debug "Session window shown")))))

(defun omp-ade--build-claude-command (&optional continue resume session-id)
  "Build the Claude command with optional flags.
If CONTINUE is non-nil, add the -c flag.
If RESUME is non-nil, add the -r flag.
If SESSION-ID is provided, it's included in the MCP server URL path.
If `omp-ade-cli-debug' is non-nil, add the -d flag.
If `omp-ade-system-prompt' is non-nil, add --append-system-prompt.
Additional flags from `omp-ade-cli-extra-flags' are also included."
  (let ((claude-cmd omp-ade-cli-path))
    ;; Add debug flag if enabled
    (when omp-ade-cli-debug
      (setq claude-cmd (concat claude-cmd " -d")))
    ;; Add resume flag if requested
    (when resume
      (setq claude-cmd (concat claude-cmd " -r")))
    ;; Add continue flag if requested
    (when continue
      (setq claude-cmd (concat claude-cmd " -c")))
    ;; Add append-system-prompt flag with Emacs context
    (let* ((emacs-prompt (when omp-ade-enable-ide-integration
                           "IMPORTANT: Connected to Emacs via omp-ade.el integration. Emacs uses mixed coordinates: Lines: 1-based (line 1 = first line), Columns: 0-based (column 0 = first column). Example: First character in file is at line 1, column 0. Available: xref (LSP), tree-sitter, imenu, project.el, flycheck/flymake diagnostics. Context-aware with automatic project/file/selection tracking."))
           (combined-prompt (string-join (delq nil (list emacs-prompt omp-ade-system-prompt))
                                         "\n\n")))
      (unless (string-empty-p combined-prompt)
        (setq claude-cmd (concat claude-cmd " --append-system-prompt "
                                 (shell-quote-argument combined-prompt)))))
    ;; Add any extra flags
    (when (and omp-ade-cli-extra-flags
               (not (string-empty-p omp-ade-cli-extra-flags)))
      (setq claude-cmd (concat claude-cmd " " omp-ade-cli-extra-flags)))
    ;; Add MCP tools config if enabled
    (when (omp-ade-mcp-server-ensure-server)
      (when-let* ((config (omp-ade-mcp-server-get-config session-id)))
        (let ((json-str (json-encode config)))
          (omp-ade-debug "MCP tools config JSON: %s" json-str)
          ;; Escape the JSON for the shell command.
          ;; First escape backslashes, then quotes
          (setq json-str (replace-regexp-in-string "\\\\" "\\\\\\\\" json-str))
          (setq json-str (replace-regexp-in-string "\"" "\\\\\"" json-str))
          (setq claude-cmd (concat claude-cmd " --mcp-config \"" json-str "\""))
          ;; Add allowedTools flag if configured
          (let ((allowed-tools
                 (cond
                  ;; Auto mode: get all emacs-tools names
                  ((eq omp-ade-mcp-allowed-tools 'auto)
                   (mapconcat 'identity (omp-ade-mcp-server-get-tool-names "mcp__emacs-tools__") " "))
                  ;; List of specific tools
                  ((listp omp-ade-mcp-allowed-tools)
                   (mapconcat 'identity omp-ade-mcp-allowed-tools " "))
                  ;; String pattern or nil
                  (t omp-ade-mcp-allowed-tools))))
            (when allowed-tools
              (setq claude-cmd (concat claude-cmd " --allowedTools " allowed-tools)))))))
    claude-cmd))

(defun omp-ade--build-codex-command (&optional continue resume _session-id)
  "Build the Codex command with optional flags.
If CONTINUE is non-nil, use `codex resume --last'.
If RESUME is non-nil, use `codex resume' (picker).
_SESSION-ID is unused (no MCP for codex).
Additional flags from `omp-ade-cli-extra-flags' are included."
  (let ((codex-cmd (cond
                    (resume (concat omp-ade-cli-path " resume"))
                    (continue (concat omp-ade-cli-path " resume --last"))
                    (t omp-ade-cli-path))))
    ;; Add any extra flags
    (when (and omp-ade-cli-extra-flags
               (not (string-empty-p omp-ade-cli-extra-flags)))
      (setq codex-cmd (concat codex-cmd " " omp-ade-cli-extra-flags)))
    codex-cmd))

(defun omp-ade--build-opencode-command (&optional continue resume _session-id)
  "Build the OpenCode command with optional flags.
If CONTINUE is non-nil, use `opencode --continue'.
If RESUME is non-nil, use `opencode --continue' (same behavior).
_SESSION-ID is unused (no MCP for opencode).
Additional flags from `omp-ade-cli-extra-flags' are included."
  (let ((opencode-cmd omp-ade-cli-path))
    ;; OpenCode uses --continue / -c for resuming the last session
    (when (or continue resume)
      (setq opencode-cmd (concat opencode-cmd " --continue")))
    ;; Add any extra flags
    (when (and omp-ade-cli-extra-flags
               (not (string-empty-p omp-ade-cli-extra-flags)))
      (setq opencode-cmd (concat opencode-cmd " " omp-ade-cli-extra-flags)))
    opencode-cmd))

(defun omp-ade--build-pi-command (&optional continue resume _session-id)
  "Build the Pi or Oh My Pi command with optional flags."
  (let ((pi-cmd omp-ade-cli-path))
    (cond (continue (setq pi-cmd (concat pi-cmd " --continue")))
          (resume (setq pi-cmd (concat pi-cmd " --resume"))))
    (when (and omp-ade-cli-extra-flags
               (not (string-empty-p omp-ade-cli-extra-flags)))
      (setq pi-cmd (concat pi-cmd " " omp-ade-cli-extra-flags)))
    pi-cmd))

(defun omp-ade--build-command (&optional continue resume session-id)
  "Build CLI command, dispatching by CLI type.
Arguments CONTINUE, RESUME, SESSION-ID are passed to the CLI-specific builder."
  (pcase (omp-ade--current-cli-type)
    ('opencode (omp-ade--build-opencode-command continue resume session-id))
    ((or 'pi 'omp) (omp-ade--build-pi-command continue resume session-id))
    ('codex (omp-ade--build-codex-command continue resume session-id))
    (_ (omp-ade--build-claude-command continue resume session-id))))

(defun omp-ade--live-prompt-cli-p ()
  "Return non-nil when the current CLI keeps a live prompt at the terminal bottom.
Codex and Oh My Pi render a persistent bottom input prompt whose live
cursor position must be tracked to keep the window pinned after layout
restores."
  (memq (omp-ade--current-cli-type) '(codex omp)))

(defun omp-ade--omp-visible-prompt-start (cursor)
  "Return OMP's first visible input position before CURSOR.
Scan at most 18 physical rows for the nearest known prompt gutter.
Stop at a preceding composer border or rule.  Return CURSOR when the
visible prompt has no usable marker."
  (save-excursion
    (goto-char cursor)
    (catch 'prompt-start
      (dotimes (_ 18 cursor)
        (beginning-of-line)
        (cond
         ((looking-at "\\(?:❯ \\|╰─ \\)")
          (throw 'prompt-start (match-end 0)))
         ((looking-at "\\(?:[╭┌]─\\|─+\\)")
          (throw 'prompt-start cursor)))
        (forward-line -1)))))

(defun omp-ade-move-to-omp-visible-prompt-start ()
  "Move point to OMP's first visible prompt input position."
  (interactive)
  (goto-char
   (omp-ade--omp-visible-prompt-start
    (omp-ade--live-prompt-terminal-window-target-point))))

(defun omp-ade--live-prompt-terminal-window-target-point ()
  "Return the live prompt position for the current Ghostel terminal."
  (cond
   ;; Prefer the exact native cursor position over viewport coordinates.
   ((and (bound-and-true-p ghostel--term)
         (bound-and-true-p ghostel--cursor-char-pos)
         (<= (point-min) ghostel--cursor-char-pos)
         (<= ghostel--cursor-char-pos (point-max)))
    ghostel--cursor-char-pos)
   ((and (bound-and-true-p ghostel--term)
         (bound-and-true-p ghostel--term-rows)
         ghostel--cursor-pos)
    (save-excursion
      (let ((scrollback (max 0 (- (line-number-at-pos (point-max))
                                  ghostel--term-rows))))
        (goto-char (point-min))
        (forward-line (+ scrollback (cdr ghostel--cursor-pos)))
        (move-to-column (car ghostel--cursor-pos))
        (point))))
   (t (point-max))))

(defun omp-ade--window-start-for-point-near-bottom (win point &optional bottom-margin)
  "Return a `window-start' that shows POINT near the bottom of WIN.
BOTTOM-MARGIN defaults to 4 lines, matching the Codex live-prompt
layout."
  (save-excursion
    (goto-char point)
    (forward-line (- (max 0 (- (window-body-height win) (or bottom-margin 4) 1))))
    (line-beginning-position)))

(defun omp-ade--live-prompt-window-current-p (win)
  "Non-nil if WIN shows the live prompt of the current buffer.
Codex keeps its cursor in the prompt, so the cursor must be visible.
Other CLIs use Ghostel's follow rule (`ghostel--window-anchored-p'): the
lines from `window-start' to the end fit in the body plus one partly
visible line, or the start is on the cursor line.  omp parks its cursor
on the top row of the screen in some states, such as a dialog, so its
cursor does not show where the prompt is."
  (let ((cursor (omp-ade--live-prompt-terminal-window-target-point))
        (start (window-start win)))
    (if (eq (omp-ade--current-cli-type) 'codex)
        (pos-visible-in-window-p cursor win)
      (or (= start (save-excursion (goto-char cursor) (line-beginning-position)))
          (<= (count-lines start (point-max)) (1+ (window-body-height win)))))))

(defun omp-ade--live-prompt-window-start (win)
  "Return the `window-start' that shows the current buffer's live prompt in WIN.
Codex: the cursor 4 lines above the bottom, because blank grid rows can
follow its prompt block.  Other CLIs: like `ghostel--anchor-window', the
end at the bottom, but never below the cursor line."
  (let ((cursor (omp-ade--live-prompt-terminal-window-target-point)))
    (if (eq (omp-ade--current-cli-type) 'codex)
        (omp-ade--window-start-for-point-near-bottom win cursor)
      (min (omp-ade--window-start-for-point-near-bottom win (point-max) 0)
           (save-excursion (goto-char cursor) (line-beginning-position))))))

(defun omp-ade--live-prompt-terminal-window-p (win)
  "Non-nil if WIN shows a live-prompt Ghostel session in Emacs state."
  (let ((buffer (window-buffer win)))
    (and (window-live-p win)
         (omp-ade--session-buffer-p buffer)
         (with-current-buffer buffer
           (and (omp-ade--live-prompt-cli-p)
                (derived-mode-p 'ghostel-mode)
                (or (not (fboundp 'evil-emacs-state-p))
                    (evil-emacs-state-p)))))))

(defvar-local omp-ade--scrolled-away nil
  "Non-nil when the user scrolled this live-prompt buffer away from its prompt.
The mark lives on the buffer, so it survives a Session switch.  A buffer
shown again keeps the viewport the switch restored.")

(defun omp-ade--note-live-prompt-terminal-scroll ()
  "Record which live-prompt buffers the user scrolled away from the live output.
Runs from `pre-command-hook', so it sees the viewport the previous command
left.  A popup that restores stale window state does so inside a command,
after this snapshot, so the sync still repairs it.  Hidden buffers keep
their mark.  A buffer is scrolled away when any of its windows does not
show its live prompt; see `omp-ade--live-prompt-window-current-p'."
  (let (seen)
    (dolist (win (window-list nil 'no-minibuf))
      (when (omp-ade--live-prompt-terminal-window-p win)
        (with-current-buffer (window-buffer win)
          (unless (memq (current-buffer) seen)
            (push (current-buffer) seen)
            (setq omp-ade--scrolled-away nil))
          (unless (omp-ade--live-prompt-window-current-p win)
            (setq omp-ade--scrolled-away t)))))))

(defun omp-ade--sync-visible-live-prompt-terminal-windows ()
  "Bring visible Ghostel windows back to the live prompt after layout changes.
Windows that show the live prompt stay as they are.  Buffers the user
scrolled away from the live prompt keep their viewport; see
`omp-ade--note-live-prompt-terminal-scroll'."
  (dolist (win (window-list nil 'no-minibuf))
    (when (and (omp-ade--live-prompt-terminal-window-p win)
               (not (buffer-local-value 'omp-ade--scrolled-away
                                        (window-buffer win))))
      (with-current-buffer (window-buffer win)
        (unless (omp-ade--live-prompt-window-current-p win)
          (let ((cursor (omp-ade--live-prompt-terminal-window-target-point)))
            (with-selected-window win
              (set-window-point win cursor)
              (goto-char cursor)
              (set-window-start win (omp-ade--live-prompt-window-start win)
                                t))))))))

(defun omp-ade--keep-scrolled-viewport-p (window force)
  "Veto Ghostel's anchor when WINDOW shows a scrolled-away buffer again.
Ghostel anchors a window at the prompt when the window starts to show its
buffer.  A Session switch back to a buffer the user scrolled away restores
the saved viewport, so keep it.  FORCE anchors, such as typing, still run.
Runs from `ghostel-inhibit-anchor-functions' with WINDOW's buffer current."
  (and (not force)
       omp-ade--scrolled-away
       (not (eq (window-old-buffer window) (window-buffer window)))))

(defun omp-ade--run-live-prompt-terminal-window-sync ()
  "Run the deferred live-prompt terminal window sync pass."
  (setq omp-ade--live-prompt-terminal-window-sync-timer nil)
  (omp-ade--sync-visible-live-prompt-terminal-windows))

(defun omp-ade--schedule-live-prompt-terminal-window-sync ()
  "Sync live-prompt terminal windows now and queue one deferred follow-up pass.
Some popup and minibuffer flows restore stale window state after
`window-configuration-change-hook' has already run.  The deferred
pass corrects those late restores without waiting for terminal output."
  (omp-ade--sync-visible-live-prompt-terminal-windows)
  (when omp-ade--live-prompt-terminal-window-sync-timer
    (cancel-timer omp-ade--live-prompt-terminal-window-sync-timer))
  (setq omp-ade--live-prompt-terminal-window-sync-timer
        (run-at-time 0 nil #'omp-ade--run-live-prompt-terminal-window-sync)))

(defun omp-ade--install-live-prompt-terminal-window-sync ()
  "Install hooks that keep live-prompt terminal windows at the live prompt."
  (add-hook 'pre-command-hook #'omp-ade--note-live-prompt-terminal-scroll)
  (add-hook 'ghostel-inhibit-anchor-functions
            #'omp-ade--keep-scrolled-viewport-p)
  (unless (memq #'omp-ade--schedule-live-prompt-terminal-window-sync
                window-configuration-change-hook)
    (add-hook 'window-configuration-change-hook
              #'omp-ade--schedule-live-prompt-terminal-window-sync)))

(omp-ade--install-live-prompt-terminal-window-sync)



(defvar omp-ade--pending-remote-host nil
  "Host for the remote session buffer being created, or nil for local.
Let-bound around terminal creation so setup hooks running during
buffer configuration can see the pending host before the new Session
is registered.")

(defun omp-ade--create-terminal-with-command (buffer-name working-dir cmd env-vars)
  "Create a fresh Ghostel buffer running CMD with ENV-VARS.
BUFFER-NAME supplies the buffer name.  WORKING-DIR must be accessible.
CMD is a shell command.  ENV-VARS contains \"KEY=VALUE\" strings.
Return (buffer . process) only for a live, owned terminal process."
  (unless (and (stringp working-dir)
               (file-name-absolute-p working-dir)
               (file-accessible-directory-p working-dir))
    (user-error "Session directory is not accessible: %s" working-dir))
  (let ((ghostel-module-auto-install nil))
    (omp-ade-session--ensure-ghostel)
    (when (and omp-ade-zmx--pending-name
               (not omp-ade--pending-remote-host))
      (setq cmd (omp-ade-zmx-wrap-command
                 omp-ade-zmx--pending-name
                 (unless omp-ade-zmx--pending-attach-only cmd))))
    (let* ((cli-type (omp-ade--current-cli-type))
           (default-directory (file-name-as-directory working-dir))
           (process-environment (append env-vars process-environment))
           (buffer (generate-new-buffer buffer-name))
           process)
      (condition-case err
          (progn
            (omp-ade-debug "Starting Ghostel with command: %s" cmd)
            (omp-ade-debug "Working directory: %s" working-dir)
            (with-current-buffer buffer
              (setq-local ghostel-enable-url-detection nil)
              (setq-local ghostel-enable-file-detection nil))
            ;; Read the shell in the new local buffer.  A timer can run
            ;; this in a remote file buffer whose connection-local
            ;; `shell-file-name' names a program that only the remote has.
            (setq process
                  (ghostel-exec buffer
                                (or (buffer-local-value 'shell-file-name buffer)
                                    "/bin/sh")
                                (list "-lc" cmd)))
            (unless (omp-ade-session--live-ghostel-process-p buffer process)
              (user-error "Ghostel did not start a live process for the new buffer"))
            (with-current-buffer buffer
              (setq-local omp-ade--session-cli-type cli-type)
              (omp-ade-session-mode 1)
              (omp-ade-session-setup-buffer))
            (unless (omp-ade-session--live-ghostel-process-p buffer process)
              (user-error "Ghostel terminal exited or changed during Session setup"))
            (cons buffer process))
        ((error quit)
         (when (buffer-live-p buffer)
           (let ((kill-buffer-query-functions nil))
             (kill-buffer buffer)))
         (signal (car err) (cdr err)))))))

(defun omp-ade--create-claude-terminal-session (buffer-name working-dir port continue resume session-id)
  "Create a new terminal session for the CLI.
BUFFER-NAME is the name for the terminal buffer.
WORKING-DIR is the working directory.
PORT is the MCP server port.
CONTINUE is whether to continue the most recent conversation.
RESUME is whether to resume a previous conversation.
SESSION-ID is the unique identifier for this session.

Returns a cons cell of (buffer . process) on success."
  (let ((cmd (omp-ade--build-claude-command continue resume session-id))
        (env-vars (append
                   (when port
                     (list (format "CLAUDE_CODE_SSE_PORT=%d" port)
                           "ENABLE_IDE_INTEGRATION=true"))
                   (list (format "EMACS_BUFFER_NAME=%s" buffer-name)
                         "TERM_PROGRAM=emacs"
                         "FORCE_CODE_TERMINAL=true"
                         ;; "CLAUDE_CODE_NO_FLICKER=1"
                         ))))
    (omp-ade-debug "Environment: CLAUDE_CODE_SSE_PORT=%s" port)
    (omp-ade-debug "Session ID: %s" session-id)
    (omp-ade--create-terminal-with-command buffer-name working-dir cmd env-vars)))

(defun omp-ade--create-codex-terminal-session (buffer-name working-dir _port continue resume session-id)
  "Create a new terminal session for Codex CLI.
BUFFER-NAME is the name for the terminal buffer.
WORKING-DIR is the working directory.
_PORT is unused (no MCP for Codex).
CONTINUE is whether to continue the most recent conversation.
RESUME is whether to resume a previous conversation.
SESSION-ID is the unique identifier for this session.

Returns a cons cell of (buffer . process) on success."
  (let ((cmd (omp-ade--build-codex-command continue resume session-id))
        (env-vars (list (format "EMACS_BUFFER_NAME=%s" buffer-name)
                        ;; "TERM_PROGRAM=emacs"
                        )))
    (omp-ade-debug "Session ID: %s" session-id)
    (omp-ade--create-terminal-with-command buffer-name working-dir cmd env-vars)))

(defun omp-ade--create-opencode-terminal-session (buffer-name working-dir _port continue resume session-id)
  "Create a new terminal session for OpenCode CLI.
BUFFER-NAME is the name for the terminal buffer.
WORKING-DIR is the working directory.
_PORT is unused (no MCP for OpenCode).
CONTINUE is whether to continue the most recent conversation.
RESUME is whether to resume a previous conversation.
SESSION-ID is the unique identifier for this session.

Returns a cons cell of (buffer . process) on success."
  (let ((cmd (omp-ade--build-opencode-command continue resume session-id))
        (env-vars (list (format "EMACS_BUFFER_NAME=%s" buffer-name))))
    (omp-ade-debug "Session ID: %s" session-id)
    (omp-ade--create-terminal-with-command buffer-name working-dir cmd env-vars)))

(defun omp-ade--create-pi-terminal-session (buffer-name working-dir _port continue resume session-id)
  "Create a new terminal session for Pi or Oh My Pi."
  (let ((cmd (omp-ade--build-pi-command continue resume session-id))
        (env-vars (list (format "EMACS_BUFFER_NAME=%s" buffer-name))))
    (when (eq (omp-ade--current-cli-type) 'omp)
      ;; Outer terminal identifiers do not describe Emacs image support.
      (push (if (display-graphic-p)
                "PI_FORCE_IMAGE_PROTOCOL=kitty"
              "PI_FORCE_IMAGE_PROTOCOL=off")
            env-vars))
    (omp-ade-debug "Session ID: %s" session-id)
    (omp-ade--create-terminal-with-command buffer-name working-dir cmd env-vars)))

(defun omp-ade--create-terminal-session (buffer-name working-dir port continue resume session-id)
  "Create a new terminal session, dispatching by CLI type.
BUFFER-NAME is the name for the terminal buffer.
WORKING-DIR is the working directory.
PORT is the MCP server port.
CONTINUE is whether to continue the most recent conversation.
RESUME is whether to resume a previous conversation.
SESSION-ID is the unique identifier for this session.

Returns a cons cell of (buffer . process) on success."
  (pcase (omp-ade--current-cli-type)
    ('opencode (omp-ade--create-opencode-terminal-session
                buffer-name working-dir port continue resume session-id))
    ((or 'pi 'omp) (omp-ade--create-pi-terminal-session
                    buffer-name working-dir port continue resume session-id))
    ('codex (omp-ade--create-codex-terminal-session
             buffer-name working-dir port continue resume session-id))
    (_ (omp-ade--create-claude-terminal-session
        buffer-name working-dir port continue resume session-id))))

(defun omp-ade--toggle-session (session)
  "Toggle SESSION and mark it as the preferred sibling."
  (prog1 (omp-ade--touch-session (omp-ade-session-id session))
    (omp-ade--toggle-existing-window
     (omp-ade-session-buffer session)
     (omp-ade-session-directory session))))

(defun omp-ade--zmx-live-names ()
  "Return local zmx names attached by live sessions in this Emacs instance.
A remote session's name lives in a separate namespace on another host
and must never hide or match a local zmx name."
  (let (names)
    (maphash (lambda (_id session)
               (when (and (not (omp-ade-session-host session))
                          (omp-ade-session-zmx-name session))
                 (push (omp-ade-session-zmx-name session) names)))
             omp-ade--sessions)
    names))

(defun omp-ade--live-session-for-target (host zmx-name)
  "Return the live session already attached to HOST and ZMX-NAME, or nil.
A nil HOST matches only local sessions."
  (let (found)
    (maphash (lambda (_id session)
               (when (and (not found)
                          (equal (omp-ade-session-host session) host)
                          (equal (omp-ade-session-zmx-name session) zmx-name))
                 (setq found session)))
             omp-ade--sessions)
    found))

(defun omp-ade--remembered-target-session-id (host zmx-name)
  "Return the Session ID of the remembered item for HOST and ZMX-NAME."
  (unless (omp-ade-manager--scope-state-entry '(:type global))
    (omp-ade-manager--load-state))
  (when-let* ((item (cl-find-if
                     (lambda (item)
                       (and (equal (omp-ade-manager-item-host item) host)
                            (equal (omp-ade-manager-item-zmx-name item) zmx-name)))
                     (omp-ade-manager--all-items))))
    (omp-ade-manager-item-session-key item)))

(defun omp-ade--remote-target-process-name (session-id)
  "Return the stable request process name owning SESSION-ID's remote target.
A pending reattach and a pending Stop share this exact name, so either
can detect and refuse to race the other; see
`omp-ade--remote-target-pending-reason'."
  (format "omp-ade-remote-target-%s" session-id))

(defun omp-ade--remote-target-pending-reason (session-id)
  "Return a description of SESSION-ID's in-flight remote request, or nil."
  (let ((process (get-process (omp-ade--remote-target-process-name session-id))))
    (when (process-live-p process)
      (if (eq (process-get process 'oa-operation) 'stop)
          "a Stop request"
        "an attach request"))))

(defun omp-ade-session-agent-pid (session)
  "Return the agent process pid for SESSION, or nil.
The first successful lookup is cached in the session's `pid' slot.
A remote SESSION always returns nil: its Agent runs on another
machine, so no local process table lookup applies, cached or not.
Otherwise a zmx-backed session asks zmx, since the agent runs under
the zmx server rather than under Emacs.  Otherwise use the terminal
process pid, descending one level when that process is a shell
wrapper (Ghostel runs the command through a login shell)."
  (unless (omp-ade-session-host session)
    (or (omp-ade-session-pid session)
        (setf (omp-ade-session-pid session)
              (if-let* ((name (omp-ade-session-zmx-name session)))
                  (omp-ade-zmx-session-pid name)
                (when-let* ((process (omp-ade-session-process session))
                            (pid (and (process-live-p process) (process-id process))))
                  (if (member (alist-get 'comm (process-attributes pid))
                              '("sh" "bash" "zsh" "fish" "dash"))
                      (seq-find (lambda (child)
                                  (eql (alist-get 'ppid (process-attributes child)) pid))
                                (list-system-processes))
                    pid)))))))

(defun omp-ade--zmx-launch-spec (working-dir continue resume session-id attach-name)
  "Return (ZMX-NAME . ATTACH-ONLY) for the session being created, or nil.
WORKING-DIR, CONTINUE, RESUME, and SESSION-ID describe the new session.
ATTACH-NAME forces reattach/adoption of that existing zmx session.
A plain start offers eligible zmx sessions via `completing-read';
continue/resume starts offer only sessions with zero attached clients."
  (cond
   (attach-name (cons attach-name t))
   ((not omp-ade-use-zmx) nil)
   (t
    (omp-ade-zmx--ensure)
    (let* ((cli-type (omp-ade--current-cli-type))
           (new-name (omp-ade-zmx-session-name cli-type working-dir session-id))
           (eligible (omp-ade-zmx--eligible-sessions
                      cli-type working-dir
                      (omp-ade--zmx-live-names)
                      (or continue resume))))
      (if (null eligible)
          (cons new-name nil)
        (let ((choice (completing-read
                       "Reattach to zmx session: "
                       (append eligible '("Create new session")) nil t)))
          (if (equal choice "Create new session")
              (cons new-name nil)
            (cons choice t))))))))

(defun omp-ade--create-local-session
    (working-dir continue resume &optional zmx-attach-name reusable-session-id)
  "Create a local terminal Session in WORKING-DIR.
CONTINUE and RESUME select the CLI conversation mode.
ZMX-ATTACH-NAME reattaches to an existing zmx Session instead of
running a freshly built CLI command.  REUSABLE-SESSION-ID keeps a
remembered row's Session ID, order, and creation time."
  (unless (and (stringp working-dir)
               (file-name-absolute-p working-dir)
               (file-accessible-directory-p working-dir))
    (user-error "Session directory is not accessible: %s" working-dir))
  (omp-ade-session--ensure-ghostel)
  (let* ((existing-item
          (and reusable-session-id
               (omp-ade-manager--item-by-session-key reusable-session-id)))
         (session-id
          (or reusable-session-id
              (make-temp-name
               (format "session-%s-%s-"
                       (file-name-nondirectory (directory-file-name working-dir))
                       (format-time-string "%Y%m%d-%H%M%S")))))
         (cli-type (omp-ade--current-cli-type))
         (agent-name
          (car (rassoc (symbol-name cli-type)
                       omp-ade-agent-definitions)))
         (zmx-spec (omp-ade--zmx-launch-spec
                    working-dir continue resume session-id zmx-attach-name))
         (buffer-name
          (generate-new-buffer-name
           (omp-ade--get-buffer-name working-dir)))
         port buffer process session
         mcp-started-p mcp-tools-started-p)
    (condition-case err
        (progn
          (when omp-ade-enable-ide-integration
            (pcase cli-type
              ('claude
               (setq port (omp-ade-mcp-start working-dir session-id)
                     mcp-started-p t))
              ('omp
               (setq port (omp-ade-mcp-sse-ensure-server)))))
          (let* ((omp-ade-zmx--pending-name (car zmx-spec))
                 (omp-ade-zmx--pending-attach-only (cdr zmx-spec))
                 (buffer-and-process
                  (omp-ade--create-terminal-session
                   buffer-name working-dir port continue resume session-id)))
            (setq buffer (car buffer-and-process)
                  process (cdr buffer-and-process))
            (unless (omp-ade-session--live-ghostel-process-p buffer process)
              (user-error "Ghostel did not start a live process for the new buffer"))
            (when (eq cli-type 'claude)
              (setq mcp-tools-started-p t)
              (omp-ade-mcp-server-session-started
               session-id working-dir buffer))
            (let ((created-at (or (and existing-item
                                       (omp-ade-manager-item-created-at existing-item))
                                  (float-time))))
              (setq session
                    (omp-ade-session-create
                     :id session-id
                     :directory working-dir
                     :process process
                     :buffer buffer
                     :cli-type cli-type
                     :order (or (and existing-item
                                     (omp-ade-manager-item-order existing-item))
                                (omp-ade--next-session-order working-dir))
                     :created-at created-at
                     :last-accessed-at (float-time)
                     :zmx-name (car zmx-spec))))
            (omp-ade--register-session session)
            (set-process-sentinel
             process
             (lambda (proc event)
               (when (string-match "exited abnormally with code \\([0-9]+\\)" event)
                 (let ((exit-code (match-string 1 event)))
                   (omp-ade-debug
                    "Claude process exited with code %s, event: %s"
                    exit-code event)
                   (message "Claude exited with error code %s" exit-code)))
               (when (string-match-p "finished\\|exited\\|killed\\|terminated" event)
                 (omp-ade--cleanup-on-exit session-id nil proc))))
            (with-current-buffer buffer
              (add-hook 'kill-buffer-hook
                        (lambda ()
                          (omp-ade--cleanup-on-exit session-id t process))
                        nil t))
            (sleep-for omp-ade-terminal-initialization-delay)
            (unless (and (omp-ade-session--live-ghostel-process-p buffer process)
                         (eq session (omp-ade--get-session session-id)))
              (user-error "The Agent terminal exited or lost Session ownership during initialization"))
            (unless omp-ade--suppress-initial-display
              (if (and (cdr zmx-spec)
                       (omp-ade-manager--visible-sidebar-scopes))
                  ;; Use the manager layout only when its sidebar is visible.
                  (omp-ade-manager-switch-to-session session-id)
                (omp-ade--display-buffer-in-side-window buffer)))
            (omp-ade-log "%s %sstarted in %s%s%s"
                         agent-name
                         (cond (continue "continued and ")
                               (resume "resumed and ")
                               (t ""))
                         (file-name-nondirectory
                          (directory-file-name working-dir))
                         (if (and port
                                  (memq cli-type '(claude omp)))
                             (format " with MCP on port %d" port)
                           "")
                         (if omp-ade-cli-debug
                             " (debug mode enabled)"
                           ""))
            session))
      ((error quit)
       (let ((current (omp-ade--get-session session-id)))
         (if (and session (eq session current))
             (omp-ade--cleanup-on-exit session-id nil process)
           (unless current
             (when mcp-tools-started-p
               (omp-ade-mcp-server-session-ended session-id)))
           (when (and (buffer-live-p buffer)
                      (with-current-buffer buffer (derived-mode-p 'ghostel-mode))
                      (processp process)
                      (process-live-p process)
                      (eq (process-buffer process) buffer)
                      (not (and current
                                (eq process (omp-ade-session-process current)))))
             (delete-process process))
           (when (and (buffer-live-p buffer)
                      (with-current-buffer buffer (derived-mode-p 'ghostel-mode))
                      (not (and current
                                (eq buffer (omp-ade-session-buffer current)))))
             (let ((kill-buffer-hook nil)
                   (kill-buffer-query-functions nil))
               (kill-buffer buffer)))
           (unless current
             (when mcp-started-p
               (omp-ade-mcp-stop-session session-id)))))
       (signal (car err) (cdr err))))))

(defun omp-ade--materialize-remote-target (session-id host zmx-name directory order created-at)
  "Remember a disconnected manager row for a remote target before attaching.
Build a minimal Session with no buffer or process yet, carrying only
identity and presentation fields, and hand it to
`omp-ade-manager--remember-session', so a first-attach
failure still leaves exactly one disconnected row instead of none."
  (omp-ade-manager--remember-session
   (omp-ade-session-create
    :id session-id
    :directory directory
    :cli-type (omp-ade--current-cli-type)
    :order order
    :created-at created-at
    :last-accessed-at created-at
    :zmx-name zmx-name
    :host host)))

(defun omp-ade--create-remote-session
    (working-dir zmx-attach-name host reusable-session-id
                 &optional intent-valid launch-spec)
  "Create a Ghostel terminal for a remote zmx target.
With nil LAUNCH-SPEC, attach to existing ZMX-ATTACH-NAME on HOST.
REUSABLE-SESSION-ID preserves a remembered identity, order, and creation
time.  INTENT-VALID must still approve attachment after any remote
identity read.  With non-nil LAUNCH-SPEC, create a fresh target in
WORKING-DIR and attach.  Launch mode rejects attachment identity inputs
and rolls back failed local state.
Both paths skip local Agent builders, MCP startup, and local zmx wrapping."
  (let ((launch-mode (not (null launch-spec))))
    (when (and launch-mode
               (or zmx-attach-name reusable-session-id intent-valid))
      (user-error "Remote launch mode does not accept attachment identity inputs"))
    (when (and intent-valid (not (funcall intent-valid)))
      (user-error "The remote attachment intent was canceled"))
    (unless (or launch-mode zmx-attach-name)
      (user-error "Remote attachment needs an existing zmx session name"))
    (unless (omp-ade-zmx--valid-directory-p working-dir)
      (user-error "Remote project directory must be absolute path text"))
    (let* ((session-id
            (or reusable-session-id
                (make-temp-name (format "session-remote-%s-" host))))
           (cli-type
            (if launch-mode
                (plist-get launch-spec :cli-type)
              (omp-ade--current-cli-type)))
           (zmx-name
            (if launch-mode
                (omp-ade-zmx-session-name
                 cli-type working-dir session-id)
              zmx-attach-name))
           (existing-item
            (and (not launch-mode)
                 (omp-ade-manager--item-by-session-key session-id)))
           (order
            (if existing-item
                (omp-ade-manager-item-order existing-item)
              (omp-ade--next-session-order working-dir host)))
           (now (float-time))
           (created-at
            (if existing-item
                (omp-ade-manager-item-created-at existing-item)
              now))
           (client-marker
            (make-temp-name
             (format "oa-%d-%d-" (emacs-pid) (time-convert nil 'integer))))
           (cmd
            (if launch-mode
                (omp-ade-zmx--remote-create-command
                 host working-dir zmx-name
                 (plist-get launch-spec :executable)
                 (plist-get launch-spec :args)
                 client-marker
                 (plist-get launch-spec :shell)
                 (plist-get launch-spec :shell-args)
                 (plist-get launch-spec :environment))
              (omp-ade-zmx--remote-attach-command host zmx-name client-marker)))
           (buffer-name
            (generate-new-buffer-name
             (format "*omp[%s@%s]*"
                     (omp-ade--path-basename working-dir) host)))
           buffer process session launch-ready)
      (unless launch-mode
        (omp-ade--materialize-remote-target
         session-id host zmx-name working-dir order created-at))
      (condition-case err
          (progn
            (omp-ade-session--ensure-ghostel)
            (when reusable-session-id
              (omp-ade-zmx-require-remote-session
               host zmx-name
               (omp-ade--remote-target-process-name session-id)))
            (when (and intent-valid (not (funcall intent-valid)))
              (user-error "The remote attachment intent was canceled"))
            (let* ((omp-ade--pending-remote-host host)
                   (omp-ade--session-cli-type cli-type)
                   (buffer-and-process
                    (omp-ade--create-terminal-with-command
                     buffer-name temporary-file-directory cmd nil)))
              (setq buffer (car buffer-and-process)
                    process (cdr buffer-and-process))
              (unless (omp-ade-session--live-ghostel-process-p buffer process)
                (user-error "Ghostel did not start a live process for the new buffer"))
              (process-put process 'oa-zmx-client client-marker)
              ;; Ghostel reuses the remote prefix of `default-directory'
              ;; on each OSC 7 report.  Without one it builds
              ;; /scp:HOST: from the Agent's self-reported hostname, and
              ;; the first timer to touch a relative name there opens a
              ;; fresh tramp-sh connection to an unconfigured host.
              (when (and (member host omp-ade-remote-hosts)
                         (require 'tramp-rpc nil t)
                         (require 'omp-ade-remote-project nil t))
                (with-current-buffer buffer
                  (setq default-directory
                        (omp-ade-remote-project-rpc-directory
                         host working-dir))))
              (setq session
                    (omp-ade-session-create
                     :id session-id
                     :directory working-dir
                     :process process
                     :buffer buffer
                     :cli-type cli-type
                     :order order
                     :created-at created-at
                     :custom-name
                     (and existing-item
                          (omp-ade-manager-item-custom-name existing-item))
                     :last-accessed-at (if launch-mode created-at (float-time))
                     :zmx-name zmx-name
                     :host host))
              (omp-ade--register-session session)
              (set-process-sentinel
               process
               (lambda (proc event)
                 (when (string-match "exited abnormally with code \\([0-9]+\\)" event)
                   (omp-ade-log
                    "Remote agent %s on %s exited abnormally (code %s)"
                    zmx-name host (match-string 1 event)))
                 (when (string-match-p "finished\\|exited\\|killed\\|terminated" event)
                   ;; Killing the Session buffer inside cleanup re-enters
                   ;; this sentinel with the Session already gone, so only
                   ;; the call that still owns it checks the host.  An
                   ;; Attach that failed before readiness keeps its row and
                   ;; its recorded error instead.
                   (let ((owned (omp-ade--get-session session-id)))
                     (omp-ade--cleanup-on-exit
                      session-id nil proc
                      (and launch-mode (not launch-ready)
                           'failed-remote-launch))
                     (when (and owned launch-ready)
                       (omp-ade--verify-remembered-target
                        session-id))))))
              (with-current-buffer buffer
                (add-hook
                 'kill-buffer-hook
                 (lambda ()
                   (omp-ade--cleanup-on-exit
                    session-id t process
                    (and launch-mode (not launch-ready)
                         'failed-remote-launch)))
                 nil t))
              (sleep-for omp-ade-terminal-initialization-delay)
              (unless (and
                       (omp-ade-session--live-ghostel-process-p
                        buffer process)
                       (eq session (omp-ade--get-session session-id)))
                (if launch-mode
                    (user-error
                     "The terminal exited or Session ownership changed during initialization")
                  (user-error
                   "Cannot attach %s on %s. The terminal exited or Session ownership changed"
                   zmx-name host)))
              (unless omp-ade--suppress-initial-display
                (omp-ade--display-buffer-in-side-window buffer))
              (omp-ade-log
               (if launch-mode
                   "Started %s on %s"
                 "Started attachment to %s on %s")
               zmx-name host)
              (condition-case metadata-error
                  (omp-ade-manager--enqueue-remote-metadata session)
                (error
                 (omp-ade-log
                  "Remote metadata request for %s on %s failed: %s"
                  zmx-name host
                  (error-message-string metadata-error))))
              (setq launch-ready t)
              session))
        ((error quit)
         (let ((current (omp-ade--get-session session-id)))
           (if (and session (eq session current))
               (omp-ade--cleanup-on-exit
                session-id nil process
                (and launch-mode 'failed-remote-launch))
             (when (and (buffer-live-p buffer)
                        (with-current-buffer buffer (derived-mode-p 'ghostel-mode))
                        (processp process)
                        (process-live-p process)
                        (eq (process-buffer process) buffer)
                        (not (and current
                                  (eq process
                                      (omp-ade-session-process current)))))
               (delete-process process))
             (when (and (buffer-live-p buffer)
                        (with-current-buffer buffer (derived-mode-p 'ghostel-mode))
                        (not (and current
                                  (eq buffer
                                      (omp-ade-session-buffer current)))))
               (let ((kill-buffer-hook nil)
                     (kill-buffer-query-functions nil))
                 (kill-buffer buffer)))))
         (if (and launch-mode (not (eq (car err) 'quit)))
             (user-error "Cannot start %s on %s: %s"
                         zmx-name host (error-message-string err))
           (signal (car err) (cdr err))))))))

(defun omp-ade--start-remote-sibling-session (host directory)
  "Start and attach a fresh remote Agent on HOST in exact DIRECTORY."
  (let ((launch-spec (omp-ade-zmx--remote-launch-spec host)))
    (omp-ade--create-remote-session
     directory nil host nil nil launch-spec)))

(defun omp-ade--create-session
    (working-dir continue resume &optional zmx-attach-name host reusable-session-id intent-valid)
  "Create a terminal session in WORKING-DIR, locally or on HOST.
CONTINUE and RESUME select the CLI conversation mode; a non-nil HOST
requires both nil, since a remote session always reattaches to an
existing target instead of starting a conversation.  ZMX-ATTACH-NAME
reattaches to that existing zmx session instead of running a freshly
built CLI command; it is required when HOST is non-nil.
REUSABLE-SESSION-ID keeps a remembered row's identity; see
`omp-ade--create-remote-session' and
`omp-ade--create-local-session'.  INTENT-VALID optionally guards
remote attachment after a pending identity read."
  (if host
      (progn
        (when (or continue resume)
          (user-error "Remote attachment does not support continue or resume"))
        (omp-ade--create-remote-session
         working-dir zmx-attach-name host reusable-session-id intent-valid))
    (omp-ade--create-local-session
     working-dir continue resume zmx-attach-name reusable-session-id)))

(defun omp-ade--start-session (&optional continue resume directory force-new)
  "Start or toggle a session in DIRECTORY.
CONTINUE and RESUME select the CLI conversation mode.  FORCE-NEW creates a
sibling even when a session already exists for the directory."
  (unless (omp-ade--ensure-cli)
    (user-error "Agent CLI not available.  Please install it and ensure it's in PATH"))
  (omp-ade--cleanup-dead-processes)
  (let* ((working-dir (or directory (omp-ade--get-working-directory)))
         (existing (omp-ade--preferred-session working-dir)))
    (if (and existing (not force-new))
        (omp-ade--toggle-session existing)
      (if omp-ade-use-with-editor
          (progn
            (dolist (pattern omp-ade-prompt-buffer-patterns)
              (setf (alist-get pattern with-editor-server-window-alist
                               nil nil #'equal)
                    #'switch-to-buffer))
            (with-editor
             (omp-ade--create-session working-dir continue resume)))
        (omp-ade--create-session working-dir continue resume)))))

;;;###autoload
(defun omp-ade (&optional new-session)
  "Run the Agent in a terminal for the current project or directory."
  (interactive "P")
  (omp-ade--start-session nil nil nil new-session))

;;;###autoload
(defun omp-ade-new-session ()
  "Start a sibling session for the current project or directory."
  (interactive)
  (omp-ade--start-session nil nil nil t))

;;;###autoload
(defun omp-ade-current-directory ()
  "Run the Agent in a terminal for the current directory."
  (interactive)
  (omp-ade--start-session nil nil (omp-ade--get-current-directory)))

;;;###autoload
(defun omp-ade-resume ()
  "Resume the Agent in a terminal for the current project or directory.
This starts Claude with the -r (resume) flag to continue the previous
conversation."
  (interactive)
  (omp-ade--start-session nil t))

;;;###autoload
(defun omp-ade-continue ()
  "Continue the most recent Agent conversation in the current directory.
This starts Claude with the -c (continue) flag to continue the most recent
conversation in the current directory."
  (interactive)
  (omp-ade--start-session t))

;;;###autoload
(defun omp-ade-check-status ()
  "Check Agent CLI status."
  (interactive)
  (omp-ade--detect-cli)
  (if omp-ade--cli-available
      (let ((version-output
             (with-temp-buffer
               (call-process omp-ade-cli-path nil t nil "--version")
               (buffer-string))))
        (omp-ade-log "Agent CLI version: %s" (string-trim version-output)))
    (omp-ade-log "The Agent CLI is not installed.")))

;;;###autoload
(defun omp-ade-stop (&optional session-id)
  "Stop the Session identified by SESSION-ID.
Without SESSION-ID, resolve the exact session attached to the current
buffer before falling back to the session for the current project or
directory.  For a zmx-backed local session, ask before killing the
zmx session; killing it stops the agent process for every attached
client.  For a remote session, confirm the host, exact zmx name, and
impact on every attached client, then run a verified remote Stop
instead of a local kill."
  (interactive)
  (let* ((current (unless session-id (omp-ade--session-for-buffer)))
         (directory (unless (or session-id current)
                      (omp-ade--get-attached-working-directory)))
         (buffer (unless (or session-id current)
                   (omp-ade--get-session-buffer directory)))
         (session
          (if session-id
              (or (omp-ade--get-session session-id)
                  (when-let* ((item (omp-ade-manager--item-by-session-key session-id))
                              ((omp-ade-manager-item-zmx-name item)))
                    (omp-ade-session-create
                     :id session-id :host (omp-ade-manager-item-host item)
                     :zmx-name (omp-ade-manager-item-zmx-name item)
                     :directory (omp-ade-manager-item-directory item)))
                  (user-error "No session with ID %s" session-id))
            (or current
                (and buffer (omp-ade--session-for-buffer buffer))
                (when (buffer-live-p buffer)
                  (omp-ade-session-create :directory directory :buffer buffer))))))
    (cond
     ((null session)
      (omp-ade-log "No Session is running in this directory"))
     ((omp-ade-session-host session)
      (omp-ade--stop-remote-session session))
     (t
      (omp-ade--stop-local-session session)))))

(defun omp-ade--stop-local-session (session)
  "Confirm and kill SESSION's local zmx-backed or plain terminal.
A zmx-backed SESSION asks first, since killing it stops the agent
process for every attached client; declining keeps it running.  A
successful kill forgets SESSION's row; a failed kill keeps it.
SESSION may be a disconnected row with no buffer."
  (let ((buffer (omp-ade-session-buffer session))
        (zmx-name (omp-ade-session-zmx-name session))
        (session-id (omp-ade-session-id session))
        (directory (omp-ade-session-directory session)))
    (if (and zmx-name
             (not (yes-or-no-p
                   (format "Kill zmx session %s (killing stops the agent everywhere)? "
                           zmx-name))))
        (omp-ade-log "Kept zmx session %s running" zmx-name)
      (when zmx-name
        (omp-ade-zmx-kill zmx-name))
      ;; Kill the buffer (cleanup will be handled by hooks)
      ;; The process sentinel will handle cleanup when the process dies
      (when (buffer-live-p buffer)
        (kill-buffer buffer))
      (when (and zmx-name session-id)
        (omp-ade-manager-session-ended session-id t))
      (omp-ade-log "Stopping the Agent in %s..."
                   (file-name-nondirectory (directory-file-name directory))))))

(defun omp-ade--stop-remote-session (session)
  "Confirm and dispatch a verified remote Stop for SESSION.
Name SESSION's host and zmx name and warn that stopping affects every
attached client.  Canceling sends no request.  A confirmed Stop
refuses while a request already owns this Session ID, revalidates the
destination, then keeps the initial kill process as the ownership
token until the host verifies the target is gone.  On verified
success, invalidate the captured live Session before releasing its
resources and let the manager forget the row; an unconfirmed result
retains the row and is never retried."
  (let* ((session-id (omp-ade-session-id session))
         (host (omp-ade-session-host session))
         (zmx-name (omp-ade-session-zmx-name session))
         (pending (omp-ade--remote-target-pending-reason session-id)))
    (cond
     (pending
      (user-error "Cannot stop %s on %s. %s is already in progress"
                  zmx-name host pending))
     ((not (yes-or-no-p
            (format "Stop %s on %s?  This stops the agent for every attached client. "
                    zmx-name host)))
      (omp-ade-log "Kept %s on %s running" zmx-name host))
     (t
      (omp-ade-zmx--validate-host host)
      (omp-ade-zmx--validate-name zmx-name)
      (when-let* ((owner (omp-ade--remote-target-pending-reason session-id)))
        (user-error "Cannot stop %s on %s. %s is already in progress"
                    zmx-name host owner))
      (let ((attach-process (omp-ade-session-process session))
            (request-name (omp-ade--remote-target-process-name session-id)))
        (omp-ade-log "Stopping %s on %s..." zmx-name host)
        (omp-ade-zmx-stop-remote
         host zmx-name
         (lambda (outcome)
           (if (plist-get outcome :verified)
               (let ((current (omp-ade--get-session session-id)))
                 (when (or (null current)
                           (and attach-process
                                (eq attach-process
                                    (omp-ade-session-process current))))
                   (when current
                     (omp-ade--cleanup-on-exit
                      session-id nil attach-process 'verified-stop))
                   (omp-ade-manager-session-ended session-id t)
                   (omp-ade-log "Stopped %s on %s" zmx-name host)))
             (omp-ade-log "%s" (plist-get outcome :error))))
         request-name))))))

;;;###autoload
(defun omp-ade-disconnect (&optional session-id)
  "Close the terminal client of zmx-backed SESSION-ID and keep its row.
Without SESSION-ID, use the Session that owns the current buffer.  The
Agent and its zmx session keep running, and the manager keeps the row
as disconnected, exactly as a terminal buffer kill does.  Refuse a
Session that zmx does not back, because closing it ends its Agent.
Unlike detach, keep the row and leave Project views alone."
  (interactive)
  (let* ((session
          (if session-id
              (omp-ade--get-session session-id)
            (or (omp-ade--session-for-buffer)
                (user-error "No Session in the current buffer"))))
         (session-id (or session-id (omp-ade-session-id session))))
    (unless session
      (if (omp-ade-manager--item-by-session-key session-id)
          (user-error "Session is already disconnected. Press c to reattach")
        (user-error "No session with ID %s" session-id)))
    (let ((buffer (omp-ade-session-buffer session))
          (zmx-name (omp-ade-session-zmx-name session))
          (host (omp-ade-session-host session)))
      (unless zmx-name
        (user-error "Session is not zmx-backed"))
      (when-let* ((pending (and host (omp-ade--remote-target-pending-reason
                                      session-id))))
        (user-error "Cannot disconnect %s on %s. %s is already in progress"
                    zmx-name host pending))
      ;; The buffer's kill hook keeps the zmx-backed row (`--cleanup-on-exit').
      (when (buffer-live-p buffer)
        (kill-buffer buffer))
      (when (buffer-live-p buffer)
        (user-error "Disconnect did not close the Session buffer"))
      (when (omp-ade--get-session session-id)
        (omp-ade--cleanup-on-exit session-id t))
      (message "Disconnected zmx session %s%s. Press c to reattach"
               zmx-name (if host (format " on %s" host) "")))))

(defun omp-ade--reattach-cli-path (item)
  "Return the CLI path to reattach ITEM's zmx target with.
Reuse ITEM's remembered CLI type when set; otherwise fall back to
manual Agent identification, matching individual attach's fallback."
  (if-let* ((cli-type (omp-ade-manager-item-cli-type item)))
      (symbol-name cli-type)
    (omp-ade--read-agent
     (format "Agent running in %s: " (omp-ade-manager-item-zmx-name item)))))

(defun omp-ade--reattach-target (session-id)
  "Reattach the remembered zmx target for SESSION-ID without switching.
Revalidate the exact zmx name and directory metadata, and for a remote
row the configured host.  Reject while a Stop or another attach already
owns a remote target.  Reuse the shared terminal path under the same
SESSION-ID so its identity, names, order, pin state, and Master mark
survive.
A local row whose zmx session is gone is forgotten and reported.
Return the live session, or nil when attachment returns nil.  Any other
failure retains the disconnected row and reports the target."
  (let* ((item (or (omp-ade-manager--item-by-session-key session-id)
                   (user-error "No remembered session %s" session-id)))
         (host (omp-ade-manager-item-host item))
         (zmx-name (or (omp-ade-manager-item-zmx-name item)
                       (user-error "Session %s is not zmx-backed" session-id)))
         (directory (omp-ade-manager-item-directory item))
         (pending (and host (omp-ade--remote-target-pending-reason session-id))))
    (let ((session
           (cond
            (pending
             (user-error "Cannot reattach %s on %s. %s is already in progress"
                         zmx-name host pending))
            ((omp-ade--get-session session-id))
            (host
             (omp-ade-zmx--validate-host host)
             (omp-ade-zmx--validate-name zmx-name)
             (unless (omp-ade-zmx--valid-directory-p directory)
               (user-error "Session %s has invalid remembered directory metadata" session-id))
             (omp-ade-log "Reattaching %s on %s..." zmx-name host)
             (omp-ade--attach-zmx-entry
              (list :host host :name zmx-name)
              directory (omp-ade--reattach-cli-path item) session-id))
            (t
             (omp-ade-zmx--validate-name zmx-name)
             (unless (and (stringp directory) (file-accessible-directory-p directory))
               (user-error "Session directory is not accessible: %s" directory))
             (omp-ade-zmx--ensure)
             (unless (member zmx-name (omp-ade-zmx-session-names))
               (omp-ade-manager-session-ended session-id t)
               (user-error "zmx session %s no longer exists. Removed its row" zmx-name))
             (omp-ade-log "Reattaching %s..." zmx-name)
             (omp-ade--attach-zmx-entry
              (list :name zmx-name)
              directory (omp-ade--reattach-cli-path item) session-id)))))
      ;; The reattach entry has no labels, so the row keeps the Master mark.
      (when (and session
                 (omp-ade-manager-item-master item)
                 (not (omp-ade-session-master session)))
        (setf (omp-ade-session-master session) t)
        (omp-ade-manager-refresh-all))
      session)))

(defun omp-ade--reattach-session (session-id)
  "Reattach the remembered zmx target for SESSION-ID and switch to it.
Startup and refresh never call this.  Selection reattaches only through
`omp-ade-manager-auto-reattach'."
  (when-let* ((session (omp-ade--reattach-target session-id)))
    (omp-ade-manager-switch-to-session
     (omp-ade-session-id session))))

;;;###autoload
(defun omp-ade-copy-zmx-name ()
  "Copy the current session's zmx name to the kill ring.
Use it to run `zmx attach <name>' from a plain terminal."
  (interactive)
  (let* ((session (or (omp-ade--session-for-buffer)
                      (when-let* ((buffer (omp-ade--get-session-buffer)))
                        (omp-ade--session-for-buffer buffer))))
         (name (and session (omp-ade-session-zmx-name session))))
    (cond
     ((null session) (user-error "No session for this buffer or project"))
     ((null name) (user-error "Session is not zmx-backed"))
     (t
      (kill-new name)
      (message "Copied zmx name: %s" name)))))

(defun omp-ade--zmx-adoptable-sessions ()
  "Return zmx session plists not attached in this Emacs instance."
  (omp-ade-zmx--ensure)
  (let ((live (omp-ade--zmx-live-names)))
    (seq-remove (lambda (entry) (member (plist-get entry :name) live))
                (omp-ade-zmx-list-sessions))))

(defun omp-ade--zmx-entry-label (entry)
  "Return \"PROJECT  TITLE  CMD\" for zmx ENTRY; TITLE is omitted when absent.
A :host-bearing ENTRY is prefixed \"HOST: \" ahead of PROJECT."
  (let ((project (if-let* ((dir (plist-get entry :start_dir)))
                     (omp-ade--path-basename dir)
                   "?"))
        (title (plist-get entry :title))
        (host (plist-get entry :host)))
    (concat (and host (concat host ": "))
            project
            (when title (concat "  " (subst-char-in-string ?_ ?\s title)))
            "  " (or (plist-get entry :cmd) ""))))

(defun omp-ade--attach-zmx-entry (entry directory cli-path &optional session-id intent-valid)
  "Adopt zmx ENTRY as a session in DIRECTORY running CLI-PATH.
ENTRY's :host routes the attachment to that remote
target instead of the local zmx server; DIRECTORY then stays opaque
remote metadata instead of a local directory.  SESSION-ID reuses that
Session ID when reattaching a remembered item.  Deduplicates by
\(:host . :name\), where a nil host means local: an already-connected
target is returned unchanged instead of opening a second client, and an
otherwise-unspecified SESSION-ID falls back to a remembered target's own
Session ID so a fresh attach reuses its identity rather than creating a
duplicate row.
A remote session's host directory is recorded as a known repository, so
the remote Worktree menu can offer it later.
Return the new or existing session, or nil when creation returns nil
or another request already owns this target.  INTENT-VALID optionally
guards a feature-owned attachment before terminal creation."
  (when (and intent-valid (not (funcall intent-valid)))
    (user-error "The remote attachment intent was canceled"))
  (let* ((host (plist-get entry :host))
         (zmx-name (plist-get entry :name))
         (live (omp-ade--live-session-for-target host zmx-name))
         (session-id (or session-id
                         (omp-ade--remembered-target-session-id host zmx-name)))
         (pending (and host session-id
                       (omp-ade--remote-target-pending-reason session-id)))
         (session
          (cond
           (live live)
           (pending
            (omp-ade-log "%s on %s: %s already in progress"
                         zmx-name host pending)
            nil)
           (t
            (let ((omp-ade-cli-path cli-path)
                  (omp-ade--suppress-initial-display t))
              (if host
                  (omp-ade--create-session
                   directory nil nil zmx-name host session-id intent-valid)
                (omp-ade--create-session (file-name-as-directory directory)
                                         nil nil zmx-name nil session-id)))))))
    ;; Adoption is where a session started outside Emacs first reveals its
    ;; host directory, so remember it here.  The remote Worktree menu then
    ;; offers that directory as a known repository.
    (when (and session
               host
               (member host omp-ade-remote-hosts)
               (omp-ade-zmx--valid-directory-p directory))
      (omp-ade-manager--record-remote-repository host directory))
    ;; Only the `oa-role' label marks the Master Session, never a name
    ;; or a directory.
    (when (and session
               (not (omp-ade-session-master session))
               (equal (omp-ade--zmx-label entry "oa-role") "master"))
      (setf (omp-ade-session-master session) t)
      (omp-ade-manager-refresh-all))
    session))

(defun omp-ade--zmx-label (entry key)
  "Return the value of the label KEY, such as \"oa-role\", in zmx ENTRY.
ENTRY is a plist from `omp-ade-zmx--parse-list-line'.  A label
value is base64url UTF-8 text.  Return nil when the label is missing
or its value is not valid base64url."
  (when-let* ((value (plist-get entry (intern (concat ":" key)))))
    (condition-case nil
        (decode-coding-string (base64-decode-string value t) 'utf-8)
      (error nil))))

(defun omp-ade--attach-zmx-entries (entries)
  "Adopt every zmx entry in ENTRIES without prompting.
Skip an entry carrying its own `:error', one whose `:start_dir' is
missing or, for a :host-bearing entry, not absolute remote path
metadata, or one whose `:cmd' does not map to a known agent
(`omp-ade-zmx-infer-cli-command'); a malformed `:cmd' is
caught rather than aborting the rest of ENTRIES.  Log entries whose
creation signals, and return the number of sessions attached."
  (let ((attached 0) skipped)
    (dolist (entry entries)
      (let* ((name (plist-get entry :name))
             (host (plist-get entry :host))
             (directory (plist-get entry :start_dir))
             (candidate-error (plist-get entry :error))
             (cli-path (and (not candidate-error)
                            (ignore-errors
                              (omp-ade-zmx-infer-cli-command
                               (plist-get entry :cmd))))))
        (cond
         (candidate-error
          (push (format "%s (%s)" name candidate-error) skipped))
         ((not cli-path)
          (push name skipped))
         ((and host (not (omp-ade-zmx--valid-directory-p directory)))
          (push (format "%s (invalid remote directory)" name) skipped))
         ((not directory)
          (push name skipped))
         (t
          (condition-case err
              (when (omp-ade--attach-zmx-entry entry directory cli-path)
                (setq attached (1+ attached)))
            (error
             (omp-ade-log "Failed to attach %s: %s"
                          name (error-message-string err))
             (push name skipped)))))))
    (omp-ade-log "Attached %d zmx session%s%s"
                 attached
                 (if (= attached 1) "" "s")
                 (if skipped
                     (format "; skipped %s" (string-join (nreverse skipped) ", "))
                   ""))
    attached))

(defun omp-ade--read-remote-host ()
  "Prompt for one destination from `omp-ade-remote-hosts'."
  (unless omp-ade-remote-hosts
    (user-error "No hosts configured in `omp-ade-remote-hosts'"))
  (completing-read "Host: " omp-ade-remote-hosts nil t))

(defun omp-ade--remote-discovery-callback (continuation)
  "Return a `omp-ade-zmx-discover-remote' callback wrapping CONTINUATION.
On success, call CONTINUATION with the possibly empty candidate list
from the discovery outcome, minus targets (:host . :name) already
attached in this Emacs instance.  On failure, report the error with
`omp-ade-log' instead of signaling: the callback runs
asynchronously, outside any interactive command's call stack, so a
raw signal here cannot reach the command that requested discovery."
  (lambda (outcome)
    (if-let* ((failure (plist-get outcome :error)))
        (omp-ade-log "%s" failure)
      (funcall continuation
               (seq-remove (lambda (entry)
                             (omp-ade--live-session-for-target
                              (plist-get entry :host) (plist-get entry :name)))
                           (plist-get outcome :sessions))))))

(defun omp-ade--attach-discovered-entries (sessions)
  "Attach every entry in SESSIONS without prompting, or log if none."
  (if (null sessions)
      (omp-ade-log "No zmx sessions to adopt")
    (omp-ade--attach-zmx-entries sessions)))

;;;###autoload
(defun omp-ade-attach-all (&optional host)
  "Adopt every zmx session not already attached in this Emacs instance.
Sessions without a start directory or with an unrecognized command are
skipped and named in the summary message; adopt those with
`omp-ade-attach'.  With a prefix argument, or when HOST names a
configured destination, adopt every session on that remote host that
this Emacs instance has not already attached instead."
  (interactive (list (when current-prefix-arg (omp-ade--read-remote-host))))
  (if host
      (omp-ade-zmx-discover-remote
       host (omp-ade--remote-discovery-callback
             #'omp-ade--attach-discovered-entries))
    (omp-ade--attach-discovered-entries
     (omp-ade--zmx-adoptable-sessions))))

;;; Master Session rules

(defvar omp-ade--master-open-pending nil
  "The (EMACS-HOST . NAME) that `omp-ade-master' waits for.
NAME is the zmx name of the Master Session.
EMACS-HOST is nil for this machine.  `omp-ade--spawn-switch-p'
clears it when it allows the switch to that Session.  An adopt of
that Session that ends with no live Session also clears it.")

(defun omp-ade--spawn-switch-p (entry host name sessions)
  "Return non-nil when Emacs switches to the Session NAME on HOST.
Emacs asks this when it attaches the Session.
ENTRY is the zmx entry of the Session.  SESSIONS is the zmx listing of
HOST that ENTRY came from.  The first rule that matches wins:
1. A Worker Session of the Master Session (label `oa-origin' is
   `master'), or a Sibling Session whose label `oa-parent' names a
   Master Session on HOST, never gets the focus.  That parent is a live
   master Session, or an entry of SESSIONS with label `oa-role'
   `master', so an unattached master counts too.
2. The Master Session that `omp-ade-master' waits for gets the
   focus once.  This clears `omp-ade--master-open-pending'.
3. Otherwise, follow `omp-ade-switch-on-spawn', but only while
   a manager sidebar is visible in the selected frame.  The attach ends
   asynchronously, and a switch rebuilds the frame's layout, so without
   the sidebar it would replace unrelated windows."
  (cond
   ((equal (omp-ade--zmx-label entry "oa-origin") "master") nil)
   ((when-let* ((parent (omp-ade--zmx-label entry "oa-parent")))
      (if-let* ((session (omp-ade--live-session-for-target host parent)))
          (omp-ade-session-master session)
        (seq-some (lambda (other)
                    (and (equal (plist-get other :name) parent)
                         (equal (omp-ade--zmx-label other "oa-role") "master")))
                  sessions)))
    nil)
   ((equal (cons host name) omp-ade--master-open-pending)
    (setq omp-ade--master-open-pending nil)
    t)
   (t (and omp-ade-switch-on-spawn
           (omp-ade-manager--visible-sidebar-scopes)
           t))))

(defun omp-ade--attach-spawned-entry (host name sessions &optional parent)
  "Attach the entry NAME from SESSIONS, a zmx listing of HOST.
With PARENT, attach NAME only when its `oa-parent' label is PARENT.
Then switch to it when `omp-ade--spawn-switch-p' allows it.
Without a visible manager sidebar, show it in a side window instead,
so the frame's layout stays.
Log a missing entry or an error instead of signaling."
  (condition-case err
      (if-let* ((entries (seq-filter
                          (lambda (entry)
                            (and (equal (plist-get entry :name) name)
                                 (or (null parent)
                                     (equal (omp-ade--zmx-label entry "oa-parent")
                                            parent))))
                          sessions)))
          (progn
            (omp-ade--attach-zmx-entries entries)
            (when-let* (((omp-ade--spawn-switch-p (car entries) host name sessions))
                        (session (omp-ade--live-session-for-target host name)))
              (if (omp-ade-manager--visible-sidebar-scopes)
                  (omp-ade-manager-switch-to-session
                   (omp-ade-session-id session))
                (omp-ade--display-buffer-in-side-window
                 (omp-ade-session-buffer session)))))
        (omp-ade-log "Spawned session %s is not an unattached zmx session%s"
                     name (if parent (format " with parent %s" parent) "")))
    (error
     (omp-ade-log "Failed to adopt spawned session %s: %s"
                  name (error-message-string err)))))

(defun omp-ade--adopt-spawned-session (host name &optional on-done parent)
  "Attach the Sibling Session NAME that a Session on HOST announced.
A nil HOST means the local zmx server.  A remote HOST must be in
`omp-ade-remote-hosts'.  With PARENT, the zmx name of the
announcing Session, attach NAME only when its `oa-parent' label is
PARENT.  This runs from a timer, so log every
failure instead of signaling.  Call ON-DONE, when non-nil, with no
argument exactly once after the adopt ends, with or without success."
  (let ((done (or on-done #'ignore)))
    (condition-case err
        (cond
         ((null host)
          (omp-ade--attach-spawned-entry
           nil name (omp-ade--zmx-adoptable-sessions) parent)
          (funcall done))
         ((not (member host omp-ade-remote-hosts))
          (message "Ignored spawned session %s: host %s is not in `omp-ade-remote-hosts'"
                   name host)
          (funcall done))
         (t
          (let ((callback (omp-ade--remote-discovery-callback
                           (lambda (sessions)
                             (omp-ade--attach-spawned-entry host name sessions parent)))))
            (omp-ade-zmx-discover-remote
             host (lambda (outcome)
                    (unwind-protect (funcall callback outcome)
                      (funcall done)))))))
      (error
       (omp-ade-log "Failed to adopt spawned session %s: %s"
                    name (error-message-string err))
       (funcall done)))))

(defvar omp-ade--pending-adoptions nil
  "The (HOST . NAME) pairs that `omp-ade-adopt-session' is attaching.")

(defvar omp-ade--adopted-sessions nil
  "The (HOST . NAME) pairs that `omp-ade-adopt-session' attached.
A pair enters when its adopt makes the Session live, or when an adopt
skips the Session because it is already live.  A failed
adopt is tried again by the next outside event.  The pairs stay for
the life of this Emacs, so a Session that the user disconnects is not
attached again by the next outside event.")

(defvar omp-ade--refused-sessions nil
  "The (HOST . NAME) pairs that `omp-ade-adopt-session' refused.
The refusal message shows once for each pair.  A pair here is not
adopted, so the next event adopts it after the user fixes the config.")

;;;###autoload
(defun omp-ade-adopt-session (host name)
  "Attach the zmx Session NAME on HOST, or on this machine when HOST is nil.
HOST must be in `omp-ade-remote-hosts'.  NAME must be a zmx
name that this package generates.  Outside programs call this through
`emacsclient --eval', so a bad HOST or NAME shows one message for
each (HOST . NAME) pair and signals nothing.  The attach runs from a
timer and follows
`omp-ade-switch-on-spawn'.  A Session attached once by this
command, or live when this command runs, is not adopted again in this
Emacs, even after the user disconnects it.  A failed adopt does not
count.  The user can still
attach the Session with `omp-ade-attach'.
Return `refused' for a bad HOST or NAME, `skipped' when the Session
is live, already being attached, or adopted before, and `adopting'
otherwise."
  (let ((pair (cons host name)))
    (cond
     ((or (and host (not (and (omp-ade-zmx--valid-host-p host)
                              (member host omp-ade-remote-hosts))))
          (not (omp-ade-zmx--package-name-p name)))
      (unless (member pair omp-ade--refused-sessions)
        (push pair omp-ade--refused-sessions)
        (if (omp-ade-zmx--package-name-p name)
            (message "Refused session %s: host %s is not in `omp-ade-remote-hosts'"
                     name host)
          (message "Refused session %s: the name does not start with %s"
                   name omp-ade-zmx-session-prefix)))
      'refused)
     ((or (member pair omp-ade--adopted-sessions)
          (member pair omp-ade--pending-adoptions))
      'skipped)
     ((omp-ade--live-session-for-target host name)
      (push pair omp-ade--adopted-sessions)
      'skipped)
     (t
      (push pair omp-ade--pending-adoptions)
      (run-at-time 0 nil #'omp-ade--adopt-spawned-session host name
                   (lambda ()
                     (setq omp-ade--pending-adoptions
                           (delete pair omp-ade--pending-adoptions))
                     (cond
                      ((omp-ade--live-session-for-target host name)
                       (push pair omp-ade--adopted-sessions))
                      ;; No Session comes, so `omp-ade-master'
                      ;; stops its wait for it.
                      ((equal pair omp-ade--master-open-pending)
                       (setq omp-ade--master-open-pending nil)))))
      'adopting))))

(defun omp-ade--resolve-attach-directory (entry)
  "Return ENTRY's start directory, prompting when it is missing or invalid.
A :host-bearing ENTRY must resolve to absolute remote path metadata
(`omp-ade-zmx--valid-directory-p'); prompt with `read-string'
for typed absolute text instead of completing against a local path,
reprompting on invalid input."
  (if (plist-get entry :host)
      (let ((directory (plist-get entry :start_dir)))
        (while (not (omp-ade-zmx--valid-directory-p directory))
          (setq directory (read-string "Remote project directory (absolute path): ")))
        directory)
    (or (plist-get entry :start_dir)
        (read-directory-name "Project directory for session: "))))

(defun omp-ade--attach-one-of (sessions)
  "Prompt for one zmx entry among SESSIONS and attach it.
An entry carrying its own `:error' is named in a message and excluded
from the prompt instead of being offered as a choice."
  (let ((errored (seq-filter (lambda (entry) (plist-get entry :error)) sessions))
        (usable (seq-remove (lambda (entry) (plist-get entry :error)) sessions)))
    (when errored
      (omp-ade-log
       "Skipped %s"
       (string-join
        (mapcar (lambda (entry)
                  (format "%s (%s)" (plist-get entry :name) (plist-get entry :error)))
                errored)
        ", ")))
    (if (null usable)
        (omp-ade-log "No zmx sessions to adopt")
      (let* ((candidates
              (mapcar (lambda (entry)
                        (cons (concat
                               (omp-ade--zmx-entry-label entry)
                               ;; Keep candidates unique but hide the raw
                               ;; zmx name; `assoc' ignores text properties.
                               (propertize (concat "  " (plist-get entry :name))
                                           'invisible t))
                              entry))
                      usable))
             (choice (completing-read "Attach to zmx session: " candidates nil t))
             (entry (cdr (assoc choice candidates)))
             (directory (omp-ade--resolve-attach-directory entry))
             (cli-path (or (omp-ade-zmx-infer-cli-command (plist-get entry :cmd))
                           (omp-ade--read-agent
                            (format "Agent running in %s: " (plist-get entry :name))))))
        (when-let* ((session (omp-ade--attach-zmx-entry entry directory cli-path)))
          (omp-ade-manager-switch-to-session
           (omp-ade-session-id session)))))))

;;;###autoload
(defun omp-ade-attach (&optional host)
  "Adopt a zmx session into an OMP ADE session.
List zmx sessions (including ones launched outside Emacs), excluding
ones already attached in this Emacs instance, infer the agent CLI from
the session's command, and open an attached terminal buffer with full
session integration.  With a prefix argument, or when HOST names a
configured destination, list the sessions on that remote host that
this Emacs instance has not already attached instead; picking one
attaches to it without creating anything."
  (interactive (list (when current-prefix-arg (omp-ade--read-remote-host))))
  (if host
      (omp-ade-zmx-discover-remote
       host (omp-ade--remote-discovery-callback #'omp-ade--attach-one-of))
    (omp-ade--attach-one-of (omp-ade--zmx-adoptable-sessions))))

(defcustom omp-ade-attach-select-premark t
  "When non-nil, `omp-ade-attach-select' starts with every row marked."
  :type 'boolean
  :group 'omp-ade)

(defvar-local omp-ade--attach-select-return-window nil
  "Window that showed the attach-select buffer.")
(defvar-local omp-ade--attach-select-return-buffer nil
  "Buffer to restore when the attach-select buffer closes.")

(defvar omp-ade-attach-select-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "m") #'omp-ade-attach-select-mark)
    (define-key map (kbd "u") #'omp-ade-attach-select-unmark)
    (define-key map (kbd "SPC") #'omp-ade-attach-select-toggle)
    (define-key map (kbd "t") #'omp-ade-attach-select-toggle-all)
    (define-key map (kbd "n") #'next-line)
    (define-key map (kbd "p") #'previous-line)
    (define-key map (kbd "C-c C-c") #'omp-ade-attach-select-apply)
    (define-key map (kbd "C-c C-k") #'omp-ade-attach-select-cancel)
    (define-key map (kbd "q") #'omp-ade-attach-select-cancel)
    map)
  "Keymap for `omp-ade-attach-select-mode'.")

(define-derived-mode omp-ade-attach-select-mode special-mode "CC-Attach"
  "Major mode for choosing zmx sessions to adopt."
  (setq truncate-lines t))

(defun omp-ade--attach-select-set-mark (marked)
  "Set the mark of the row at point to MARKED when point is on a row."
  (when (get-text-property (line-beginning-position) 'omp-ade-zmx-entry)
    (let ((inhibit-read-only t))
      (save-excursion
        (goto-char (1+ (line-beginning-position)))
        (delete-char 1)
        (insert-and-inherit (if marked "X" " "))))))

(defun omp-ade--attach-select-marked-p ()
  "Return non-nil when the row at point is marked."
  (eq (char-after (1+ (line-beginning-position))) ?X))

(defun omp-ade-attach-select-mark ()
  "Mark the row at point and move to the next row."
  (interactive)
  (omp-ade--attach-select-set-mark t)
  (forward-line 1))

(defun omp-ade-attach-select-unmark ()
  "Unmark the row at point and move to the next row."
  (interactive)
  (omp-ade--attach-select-set-mark nil)
  (forward-line 1))

(defun omp-ade-attach-select-toggle ()
  "Invert the mark of the row at point and move to the next row."
  (interactive)
  (omp-ade--attach-select-set-mark
   (not (omp-ade--attach-select-marked-p)))
  (forward-line 1))

(defun omp-ade-attach-select-toggle-all ()
  "Invert the mark of every row."
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (while (not (eobp))
      (omp-ade--attach-select-set-mark
       (not (omp-ade--attach-select-marked-p)))
      (forward-line 1))))

(defun omp-ade--attach-select-close ()
  "Kill the attach-select buffer and restore the buffer it replaced."
  (let ((buffer (current-buffer))
        (window omp-ade--attach-select-return-window)
        (return-buffer omp-ade--attach-select-return-buffer))
    (when (and (window-live-p window) (buffer-live-p return-buffer))
      (set-window-buffer window return-buffer)
      (select-window window))
    (kill-buffer buffer)))

(defun omp-ade-attach-select-apply ()
  "Attach every marked row, then close the attach-select buffer."
  (interactive)
  (let (entries)
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (when (omp-ade--attach-select-marked-p)
          (push (get-text-property (point) 'omp-ade-zmx-entry) entries))
        (forward-line 1)))
    (unless entries
      (user-error "No zmx sessions marked"))
    (omp-ade--attach-select-close)
    (omp-ade--attach-zmx-entries (nreverse entries))))

(defun omp-ade-attach-select-cancel ()
  "Close the attach-select buffer without attaching."
  (interactive)
  (omp-ade--attach-select-close))

(defun omp-ade--open-attach-select-buffer (sessions)
  "Open a buffer listing SESSIONS for marking and bulk attach.
An entry carrying its own `:error' is named in a message and excluded
from the buffer instead of being listed as a choice."
  (let ((errored (seq-filter (lambda (entry) (plist-get entry :error)) sessions))
        (sessions (seq-remove (lambda (entry) (plist-get entry :error)) sessions)))
    (when errored
      (omp-ade-log
       "Skipped %s"
       (string-join
        (mapcar (lambda (entry)
                  (format "%s (%s)" (plist-get entry :name) (plist-get entry :error)))
                errored)
        ", ")))
    (if (null sessions)
        (omp-ade-log "No zmx sessions to adopt")
      (let* ((window (omp-ade-manager--content-window))
             (return-buffer (window-buffer window))
             (buffer (generate-new-buffer "*omp-ade-attach*")))
        (with-current-buffer buffer
          (omp-ade-attach-select-mode)
          (setq omp-ade--attach-select-return-window window
                omp-ade--attach-select-return-buffer return-buffer)
          (let ((inhibit-read-only t))
            (dolist (entry sessions)
              (insert (propertize
                       (concat (if omp-ade-attach-select-premark "[X] " "[ ] ")
                               (omp-ade--zmx-entry-label entry)
                               "  " (plist-get entry :name))
                       'omp-ade-zmx-entry entry)
                      "\n")))
          (goto-char (point-min)))
        (set-window-buffer window buffer)
        (select-window window)
        (message "m/u/SPC mark, unmark, toggle rows; t inverts all; C-c C-c attaches marked, C-c C-k cancels")))))

;;;###autoload
(defun omp-ade-attach-select (&optional host)
  "Choose zmx sessions to adopt in a buffer, then attach the marked ones.
`m' and `u' mark and unmark the row at point, `SPC' toggles it, `t'
inverts every mark, \\`C-c C-c' attaches the marked rows, \\`C-c C-k'
cancels.  `omp-ade-attach-select-premark' decides whether rows
start marked.  With a prefix argument, or when HOST names a configured
destination, list zmx sessions on that remote host instead."
  (interactive (list (when current-prefix-arg (omp-ade--read-remote-host))))
  (if host
      (omp-ade-zmx-discover-remote
       host (omp-ade--remote-discovery-callback
             #'omp-ade--open-attach-select-buffer))
    (omp-ade--open-attach-select-buffer (omp-ade--zmx-adoptable-sessions))))


;;;###autoload
(defun omp-ade-switch-to-buffer ()
  "Switch to the Session buffer for the current project.
If the buffer is not visible, display it in the configured side window.
If the buffer is already visible, switch focus to it."
  (interactive)
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (if-let* ((window (get-buffer-window buffer)))
          ;; Buffer is visible, just focus it
          (select-window window)
        ;; Buffer exists but not visible, display it
        (omp-ade--display-buffer-in-side-window buffer))
    (user-error "No Session for this project.  Use M-x omp-ade to start one")))

;;;###autoload
(defun omp-ade-list-related-sessions ()
  "List active sessions related to the current buffer and switch to one."
  (interactive)
  (omp-ade--cleanup-dead-processes)
  (let* ((related-sessions (omp-ade--get-related-sessions))
         (directory-counts (make-hash-table :test #'equal))
         choices)
    (dolist (session related-sessions)
      (let ((directory (omp-ade--normalize-directory
                        (omp-ade-session-directory session))))
        (puthash directory (1+ (gethash directory directory-counts 0))
                 directory-counts)))
    (setq choices
          (mapcar
           (lambda (session)
             (let* ((directory (omp-ade--normalize-directory
                                (omp-ade-session-directory session)))
                    (buffer (omp-ade-session-buffer session))
                    (label (if (> (gethash directory directory-counts) 1)
                               (format "%s  %s"
                                       (abbreviate-file-name directory)
                                       (buffer-name buffer))
                             (abbreviate-file-name directory))))
               (cons label (omp-ade-session-id session))))
           related-sessions))
    (if choices
        (let ((choice (completing-read "Switch to related Session: "
                                       choices nil t)))
          (when choice
            (let* ((session-id (alist-get choice choices nil nil #'string=))
                   (session (omp-ade--get-session session-id))
                   (buffer (and session (omp-ade-session-buffer session))))
              (if (buffer-live-p buffer)
                  (progn
                    (omp-ade--touch-session session-id)
                    (omp-ade--show-session-buffer buffer))
                (user-error "Buffer for session %s no longer exists" choice)))))
      (omp-ade-log "No related Sessions"))))

;;;###autoload
(defun omp-ade-list-sessions ()
  "List all active Sessions and switch to selected one."
  (interactive)
  (omp-ade--cleanup-dead-processes)
  (let ((sessions '()))
    (maphash (lambda (session-id _)
               (let* ((session (omp-ade--get-session session-id))
                      (directory (omp-ade-session-directory session))
                      (buffer (omp-ade-session-buffer session)))
                 (when (buffer-live-p buffer)
                   (push (cons (format "%s  %s"
                                       (abbreviate-file-name directory)
                                       (buffer-name buffer))
                               session-id)
                         sessions))))
             omp-ade--sessions)
    (if sessions
        (let ((choice (completing-read "Switch to Session: "
                                       sessions nil t)))
          (when choice
            (let* ((session-id (alist-get choice sessions nil nil #'string=))
                   (session (omp-ade--get-session session-id))
                   (buffer (and session
                                (omp-ade-session-buffer session))))
              (if (buffer-live-p buffer)
                  (progn
                    (omp-ade--touch-session session-id)
                    (omp-ade--show-session-buffer buffer))
                (user-error "Buffer for session %s no longer exists" choice)))))
      (omp-ade-log "No active Sessions"))))

;;;###autoload
(defun omp-ade-insert-at-mentioned ()
  "Insert selected text into Claude prompt.
When called from a Session buffer, uses the most
recent visible file-visiting buffer on the current frame."
  (interactive)
  (let* ((owner (omp-ade--session-for-buffer))
         (session
          (or (omp-ade-mcp--get-current-session)
              (and (null owner)
                   (when-let* ((project-dir
                                (omp-ade-mcp--get-buffer-project)))
                     (omp-ade-mcp--get-session-for-project project-dir))))))
    (if (and session (omp-ade-mcp-session-client session))
        (progn
          (omp-ade--touch-session
           (omp-ade-mcp-session-id session))
          (let ((ctx-buf (or (omp-ade--get-context-buffer)
                             (current-buffer))))
            (with-current-buffer ctx-buf
              (omp-ade-mcp-send-at-mentioned session))
            (omp-ade-debug "Sent selection to the Agent")
            (when-let* ((buffer (omp-ade--get-session-buffer)))
              (omp-ade--maybe-switch-to-window buffer))))
      (user-error "The Agent is not connected.  Please start a Session first"))))

;;;###autoload
(defun omp-ade-set-omp-prompt-command (command)
  "Set the leading slash COMMAND in the active Oh My Pi prompt."
  (interactive (list (read-string "OMP slash command: ")))
  (when (or (zerop (length command))
            (string-match-p "[[:space:]/]" command)
            (seq-some (lambda (char)
                        (or (< char 32)
                            (and (>= char 127) (<= char 159))))
                      command))
    (user-error "Command must not contain spaces, slashes, or control characters"))
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (with-current-buffer buffer
        (unless (eq (omp-ade--current-cli-type) 'omp)
          (user-error "The active session is not Oh My Pi"))
        (omp-ade-session-send-omp-packet "prompt" command))
    (user-error "No Oh My Pi session for this project")))

;;;###autoload
(defun omp-ade-send-escape ()
  "Send escape key to the Session terminal buffer for the current project."
  (interactive)
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (with-current-buffer buffer
        (omp-ade--terminal-send-escape))
    (user-error "No Session for this project")))

;;;###autoload
(defun omp-ade-send-double-escape ()
  "Send double escape to the Session terminal for the current project."
  (interactive)
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (with-current-buffer buffer
        (omp-ade--terminal-send-escape)
        (omp-ade--terminal-send-escape))
    (user-error "No Session for this project")))

;;;###autoload
(defun omp-ade-insert-newline ()
  "Insert a newline in the prompt for the current session.
Send LF to Oh My Pi and backslash followed by Enter to other agents."
  (interactive)
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (with-current-buffer buffer
        (if (eq (omp-ade--current-cli-type) 'omp)
            (omp-ade-session-send-string "\n")
          (omp-ade--terminal-send-string "\\")
          ;; Let the prompt process the backslash before Return.
          (sit-for 0.1)
          (omp-ade--terminal-send-return)))
    (user-error "No Session for this project")))


;;;###autoload
(cl-defun omp-ade-send-prompt (&optional prompt (paste t))
  "Send a prompt to the Session terminal.
When called interactively, reads a prompt from the minibuffer.
When called programmatically, sends the given PROMPT string."
  (interactive)
  (if-let* ((buffer (omp-ade--get-session-buffer)))
      (let ((prompt-to-send (or prompt (read-string "Claude prompt: "))))
        (when (not (string-empty-p prompt-to-send))
          (with-current-buffer buffer
            (omp-ade--terminal-send-string prompt-to-send paste)
            ;; Small delay to ensure prompt text is processed before sending return
            (sit-for 0.1)
            (omp-ade--terminal-send-return))
          (omp-ade-debug "Sent prompt to the Agent: %s" prompt-to-send)
          (omp-ade--maybe-switch-to-window buffer)))
    (user-error "No Session for this project")))

(defun omp-ade--get-clipboard-text ()
  "Return the current clipboard contents as a plain string, or nil if unavailable."
  (let* ((selection (when (fboundp 'gui-get-selection)
                      (or (let ((text (gui-get-selection 'CLIPBOARD 'UTF8_STRING)))
                            (and (stringp text) (not (string-empty-p text)) text))
                          (let ((text (gui-get-selection 'CLIPBOARD 'STRING)))
                            (and (stringp text) (not (string-empty-p text)) text)))))
         (kill-text (condition-case nil
                        (current-kill 0 t)
                      (error nil))))
    (let ((text (or selection kill-text)))
      (when (stringp text)
        (substring-no-properties text)))))

(defun omp-ade--comment-prefix ()
  "Return the comment prefix for the current buffer."
  (when comment-start
    (if (derived-mode-p 'emacs-lisp-mode)
        (let* ((trimmed (string-trim-right comment-start)))
          (if (= (length trimmed) 1)
              (make-string 2 (string-to-char trimmed))
            trimmed))
      (string-trim-right comment-start))))

(defun omp-ade--is-comment-line (line)
  "Return non-nil when LINE is a comment line for the current buffer.
Lines whose comment body begins with `DONE:' are excluded."
  (when-let* ((comment-str (omp-ade--comment-prefix)))
    (let* ((trimmed-line (string-trim-left line))
           (comment-re (concat "^[ \t]*"
                               (regexp-quote comment-str)
                               "+[ \t]*")))
      (when (string-match comment-re trimmed-line)
        (let ((content (string-trim-left (substring trimmed-line (match-end 0)))))
          (unless (string-prefix-p "DONE:" content)
            t))))))

(defun omp-ade--is-comment-block (text)
  "Return non-nil when TEXT contains only comment lines and blanks."
  (let ((lines (split-string text "\n")))
    (cl-every (lambda (line)
                (or (string-blank-p line)
                    (omp-ade--is-comment-line line)))
              lines)))

(defun omp-ade--relative-file-name (file-name)
  "Return FILE-NAME relative to the current project when possible."
  (if-let* ((project (project-current nil)))
      (file-relative-name file-name (project-root project))
    file-name))

(defun omp-ade--get-region-location-info (region-beginning region-end)
  "Return file and line range information for REGION-BEGINNING and REGION-END."
  (when (and region-beginning region-end buffer-file-name)
    (let ((region-start-line (line-number-at-pos region-beginning))
          (region-end-line (line-number-at-pos region-end)))
      (format "%s#L%d-L%d"
              (omp-ade--relative-file-name buffer-file-name)
              region-start-line
              region-end-line))))

(defun omp-ade--get-context-files-string ()
  "Return a formatted list of visible file buffers for additional context."
  (if (not buffer-file-name)
      ""
    (let* ((current-file buffer-file-name)
           (files (list current-file)))
      (dolist (win (window-list nil 'no-minibuffer))
        (let ((file (buffer-file-name (window-buffer win))))
          (when (and file (not (equal file current-file)))
            (cl-pushnew file files :test #'string=))))
      (concat "\nFiles:\n"
              (mapconcat #'omp-ade--relative-file-name files "\n")))))

(defun omp-ade--get-function-name-for-comment ()
  "Return the most relevant function name for the comment at point."
  (let* ((current-func (which-function))
         (resolved-func
          (save-excursion
            (cl-labels ((line-text ()
                          (buffer-substring-no-properties
                           (line-beginning-position)
                           (line-end-position))))
              (forward-line 1)
              (cl-block resolve
                (let ((text (line-text)))
                  (when (or (eobp) (string-blank-p text))
                    (cl-return-from resolve nil))
                  (while (omp-ade--is-comment-line text)
                    (forward-line 1)
                    (setq text (line-text))
                    (when (or (eobp) (string-blank-p text))
                      (cl-return-from resolve nil)))
                  (let ((next-func (which-function)))
                    (cl-loop with lookahead = 5
                             while (and (> lookahead 0)
                                        (or (null next-func)
                                            (string= next-func current-func)))
                             do (forward-line 1)
                             (setq lookahead (1- lookahead))
                             (setq text (line-text))
                             (when (string-blank-p text)
                               (cl-return-from resolve nil))
                             (unless (omp-ade--is-comment-line text)
                               (setq next-func (which-function)))
                             finally return (cond
                                             ((not current-func) next-func)
                                             ((not next-func) current-func)
                                             ((not (string= next-func current-func)) next-func)
                                             (t current-func))))))))))
    resolved-func))

(defun omp-ade--implement-todo--handle-done-line ()
  "Handle actions when the current line is a DONE comment.
Return non-nil when the caller should stop processing."
  (let* ((line-str (buffer-substring-no-properties (line-beginning-position)
                                                   (line-end-position)))
         (comment-prefix (omp-ade--comment-prefix))
         (done-re (when comment-prefix
                    (concat "^\\([ \t]*" (regexp-quote comment-prefix) "+[ \t]*\\)DONE:"))))
    (when (and line-str done-re (string-match done-re line-str) (not (use-region-p)))
      (let* ((action (completing-read
                      "Current line starts with DONE:. Action: "
                      '("Toggle to TODO" "Delete comment line" "Keep as DONE")
                      nil t nil nil "Toggle to TODO"))
             (line-beg (line-beginning-position))
             (line-end (line-end-position)))
        (pcase action
          ("Toggle to TODO"
           (save-excursion
             (goto-char line-beg)
             (when (search-forward "DONE:" line-end t)
               (replace-match "TODO:" nil nil)))
           (message "Changed DONE comment back to TODO"))
          ("Delete comment line"
           (let ((line-next
                  (save-excursion
                    (goto-char line-beg)
                    (forward-line 1)
                    (min (point) (point-max)))))
             (delete-region line-beg line-next))
           (message "Deleted DONE comment line"))
          (_
           (message "Keeping DONE comment unchanged")))
        t))))

(defun omp-ade--implement-todo--handle-blank-line ()
  "Insert a TODO comment when point is on a blank line.
Return non-nil when the caller should stop processing."
  (when (and (not (use-region-p))
             (or (not (thing-at-point 'line t))
                 (string-blank-p (thing-at-point 'line t)))
             comment-start)
    (let ((todo-text (read-string "Enter TODO comment: "))
          (comment-prefix (omp-ade--comment-prefix)))
      (unless (string-blank-p todo-text)
        (delete-region (line-beginning-position) (line-end-position))
        (indent-according-to-mode)
        (insert comment-prefix
                " TODO: "
                todo-text
                (if (and comment-end (not (string-blank-p comment-end)))
                    (concat " " (string-trim-left comment-end))
                  ""))
        (indent-according-to-mode)))
    t))

(defun omp-ade--implement-todo--prompt-label (clipboard-context)
  "Return the minibuffer label for TODO implementation.
CLIPBOARD-CONTEXT indicates whether clipboard text will be appended."
  (if (and clipboard-context
           (string-match-p "\\S-" clipboard-context))
      "Implement TODO in the Agent (clipboard context): "
    "Implement TODO in the Agent: "))

(defun omp-ade--implement-todo--build-prompt (arg)
  "Build the TODO implementation prompt for prefix ARG."
  (let* ((clipboard-context (when arg (omp-ade--get-clipboard-text)))
         (current-line (string-trim (thing-at-point 'line t)))
         (current-line-number (line-number-at-pos (point)))
         (is-comment (omp-ade--is-comment-line current-line))
         (function-name (if is-comment
                            (omp-ade--get-function-name-for-comment)
                          (which-function)))
         (function-context (if function-name
                               (format "\nFunction: %s" function-name)
                             ""))
         (region-active (use-region-p))
         (region-text (when region-active
                        (buffer-substring-no-properties
                         (region-beginning)
                         (region-end))))
         (region-start-line (when region-active
                              (line-number-at-pos (region-beginning))))
         (region-location-info (when region-active
                                 (omp-ade--get-region-location-info
                                  (region-beginning)
                                  (region-end))))
         (region-location-line (when region-text
                                 (or (and region-location-info
                                          (format "Selected region: %s"
                                                  region-location-info))
                                     (when region-start-line
                                       (format "Selected region starting on line %d"
                                               region-start-line)))))
         (files-context-string (omp-ade--get-context-files-string))
         (prompt-label (omp-ade--implement-todo--prompt-label
                        clipboard-context))
         (initial-input
          (cond
           (region-text
            (unless (omp-ade--is-comment-block region-text)
              (user-error "Selected region must be a comment block"))
            (format
             "Please implement code for this TODO comment block in the selected region first. After implementing, keep the comment in place and ensure it begins with a DONE prefix (change TODO to DONE or prepend DONE if no prefix). If this is a pure new code block, place it after the comment; otherwise keep the existing structure and make the corresponding change for the surrounding code.\n%s\n%s%s%s"
             region-location-line
             region-text
             function-context
             files-context-string))
           (is-comment
            (format
             "Please implement code for this TODO comment on line %d: '%s' first. After implementing, keep the comment in place and ensure it begins with a DONE prefix (change TODO to DONE or prepend DONE if needed). If this is a pure new code block, place it after the comment; otherwise keep the existing structure and make the corresponding change for the surrounding code.%s%s"
             current-line-number
             current-line
             function-context
             files-context-string))
           (t
            (user-error
             "Current line is not a TODO comment. Select a TODO comment, a comment block, or use a blank line"))))
         (prompt (read-string prompt-label initial-input))
         (final-prompt
          (concat prompt
                  (when (and clipboard-context
                             (string-match-p "\\S-" clipboard-context))
                    (concat "\n\nClipboard context:\n" clipboard-context)))))
    final-prompt))

;;;###autoload
(defun omp-ade-implement-todo (arg)
  "Build and send a TODO implementation prompt for the current context.
With prefix ARG, append clipboard text as extra context."
  (interactive "P")
  (let ((ctx-buf (omp-ade--get-context-buffer))
        (target-buffer (omp-ade--get-session-buffer)))
    (unless ctx-buf
      (user-error "Current buffer is not visiting a file"))
    (when-let* ((prompt
                 (with-current-buffer ctx-buf
                   (cl-block finalize
                     (when (omp-ade--implement-todo--handle-done-line)
                       (cl-return-from finalize nil))
                     (when (omp-ade--implement-todo--handle-blank-line)
                       (cl-return-from finalize nil))
                     (omp-ade--implement-todo--build-prompt arg)))))
      (if target-buffer
          (with-current-buffer target-buffer
            (omp-ade-send-prompt prompt))
        (omp-ade-send-prompt prompt)))))

(defun omp-ade--get-selection-line-range ()
  "Return (START-LINE . END-LINE) for the active selection, or nil.
Checks evil visual state first, then falls back to `use-region-p'.
Line numbers are 1-based."
  (cond
   ;; Evil visual state
   ((and (fboundp 'evil-visual-state-p)
         (funcall #'evil-visual-state-p))
    (let* ((range (funcall #'evil-contract-range
                           (funcall #'evil-visual-range)))
           (start (nth 0 range))
           (end (nth 1 range)))
      (cons (line-number-at-pos start)
            (line-number-at-pos end))))
   ;; Regular Emacs region
   ((use-region-p)
    (let* ((start (region-beginning))
           (end (region-end))
           (end-line (line-number-at-pos end))
           ;; When region ends at column 0 of a line, the user selected
           ;; up to the end of the previous line, not into this line.
           (adjusted-end (if (and (> end start)
                                  (save-excursion
                                    (goto-char end)
                                    (bolp)))
                             (1- end-line)
                           end-line)))
      (cons (line-number-at-pos start)
            adjusted-end)))))

(defun omp-ade--format-selection-line-suffix (range prefix)
  "Return a line suffix for RANGE using PREFIX, or an empty string.
RANGE is a cons cell of 1-based start and end lines."
  (cond
   ((null range) "")
   ((= (car range) (cdr range))
    (format "%s%d" prefix (car range)))
   (t
    (format "%s%d-%d" prefix (car range) (cdr range)))))

;;;###autoload
(defun omp-ade-send-current-file ()
  "Send current buffer's file path with @ prefix to the Session terminal.
The path is relative to the target session's directory, or the
absolute path when the file lies outside it (e.g. a file from a
different project).  When an evil visual selection or Emacs region
is active, appends #L12-14 (or #L12 for a single line) for other agents.
For Oh My Pi, sends @path:12-14 instead.  This is a textual reference,
not an automatic range attachment.  Without a selection, sends @path.
Remote files require a Session on the exact configured RPC destination.
Their references omit the editor's connection prefix.
When called from Dired or Treemacs, uses the file at point.
When called from a Session buffer, uses the most
recent visible file-visiting buffer on the current frame."
  (interactive)
  (let* ((context (omp-ade--get-file-reference-context))
         (file (car context))
         (ctx-buf (cdr context))
         (target-buffer (omp-ade--reference-target-buffer)))
    (unless file
      (user-error "Current buffer is not visiting a file"))
    (let ((reference-body
           (with-current-buffer (or ctx-buf (current-buffer))
             (let* ((path (omp-ade--file-reference-path
                           file target-buffer t))
                    (range (when ctx-buf
                             (omp-ade--get-selection-line-range)))
                    (omp (with-current-buffer (or target-buffer (current-buffer))
                           (eq (omp-ade--current-cli-type) 'omp)))
                    (suffix (omp-ade--format-selection-line-suffix
                             range (if omp ":" "#L"))))
               (concat "@" path suffix)))))
      (if target-buffer
          (with-current-buffer target-buffer
            (omp-ade--send-reference-body reference-body))
        (omp-ade--send-reference-body reference-body)))))

;;;###autoload
(defun omp-ade-send-file (arg)
  "Send a project file path with @ prefix to the Session terminal.
With prefix ARG, use `read-file-name' from the Session directory or the
project root instead of the configured search picker, and instead of
`completing-read' over project files.
A remote Session searches on that Session's host through the editor's
transport, because a project file list costs a remote process per
prompt and keeps no cache.  The reference then omits the editor's
connection prefix."
  (interactive "P")
  (let* ((target-buffer (omp-ade--reference-target-buffer))
         (session (omp-ade--reference-remote-session target-buffer))
         (project (unless session (project-current t)))
         (root (if session
                   (progn
                     (require 'omp-ade-remote-project)
                     (omp-ade-remote-project-rpc-directory
                      (omp-ade-session-host session)
                      (omp-ade-session-directory session)))
                 (project-root project)))
         (host (and session (omp-ade-session-host session)))
         (file (cond
                (arg (omp-ade--pick-file-name root host t))
                ((or omp-ade-file-reference-picker-function session)
                 (omp-ade--pick-file-name root host))
                (t (omp-ade--absolute-name
                    (completing-read "File: " (project-files project))
                    root))))
         (reference-body
          (concat "@" (omp-ade--file-reference-path
                       file target-buffer t))))
    (if target-buffer
        (with-current-buffer target-buffer
          (omp-ade--send-reference-body reference-body))
      (omp-ade--send-reference-body reference-body))))

;;;###autoload
(defun omp-ade-send-file-from-root ()
  "Send a file path with @ prefix, browsing from project root.
Like `omp-ade-send-file' with prefix argument."
  (interactive)
  (omp-ade-send-file t))

;;;###autoload
(defun omp-ade-send-file-from-home ()
  "Send an absolute file path with @ prefix, browsing from the home directory.
Always sends the full absolute path, unlike `omp-ade-send-file'
which relativizes the path to the session directory when possible.
A remote Session browses the home directory of its account on that
Session's host and receives the host-local absolute path without the
editor's remote connection prefix.  A file from another file context
is rejected.  `read-file-name' browses the directory, because the
transport expands the home path during the prompt."
  (interactive)
  (let* ((target-buffer (omp-ade--reference-target-buffer))
         (session (omp-ade--reference-remote-session target-buffer))
         (directory (omp-ade--reference-browse-directory target-buffer))
         (host (and session (omp-ade-session-host session)))
         (file (omp-ade--pick-file-name directory host t))
         (reference-body
          (concat "@" (omp-ade--file-reference-path
                       file target-buffer t t))))
    (if target-buffer
        (with-current-buffer target-buffer
          (omp-ade--send-reference-body reference-body))
      (omp-ade--send-reference-body reference-body))))

;;;###autoload
(defun omp-ade-send-project ()
  "Send a known project's root with @ prefix to the Session terminal.
Prompt over the known projects of Projectile or `project.el', as
selected by `omp-ade-manager-global-project-source'.  The
absolute root is always sent, unlike `omp-ade-send-file',
which relativizes a path to the session directory."
  (interactive)
  (omp-ade--send-reference-body
   (concat "@" (directory-file-name
                (omp-ade-manager--select-global-project)))))

;;;###autoload
(defun omp-ade-send-current-file-line-reference ()
  "Send the current file's absolute path, with an optional selected line suffix.
The reference format is /absolute/path or /absolute/path:LINE[-END]
when an evil visual selection or Emacs region is active.  Unlike
`omp-ade-send-current-file', this requires a live file buffer
context so selection state comes from the target file."
  (interactive)
  (let* ((context (omp-ade--get-file-reference-context))
         (file (car context))
         (ctx-buf (cdr context))
         (target-buffer (omp-ade--get-session-buffer)))
    (unless file
      (user-error "Current buffer is not visiting a file"))
    (unless ctx-buf
      (user-error "Current context does not provide a file line number"))
    (let ((reference-body
           (with-current-buffer ctx-buf
             (let* ((range (omp-ade--get-selection-line-range))
                    (suffix (omp-ade--format-selection-line-suffix
                             range ":")))
               (concat file suffix)))))
      (if target-buffer
          (with-current-buffer target-buffer
            (omp-ade--send-reference-body reference-body))
        (omp-ade--send-reference-body reference-body)))))

(defun omp-ade--session-for-remote-directory (&optional directory)
  "Return the Session for DIRECTORY's exact remote host and path."
  (let* ((directory (or directory default-directory))
         (host (and (stringp directory)
                    (ignore-errors (file-remote-p directory 'host))))
         (path (and host
                    (ignore-errors (file-remote-p directory 'localname)))))
    (when (and (stringp host) (stringp path))
      (or (omp-ade--preferred-session path host)
          (and (string-suffix-p "/" path)
               (omp-ade--preferred-session
                (directory-file-name path) host))))))

;;;###autoload
(defun omp-ade-toggle ()
  "Toggle the Session owned by the current terminal, view, or local project."
  (interactive)
  (let* ((session
          (or (omp-ade--session-for-buffer)
              (omp-ade-manager--session-for-project-view-buffer)
              (omp-ade--session-for-remote-directory)))
         (remote-context
          (and (null session)
               (stringp default-directory)
               (or (string-prefix-p "/rpc:" default-directory)
                   (ignore-errors (file-remote-p default-directory)))))
         (_ (when remote-context
              (user-error "No Session for this project")))
         (working-dir
          (if session
              (omp-ade-session-directory session)
            (omp-ade--get-attached-working-directory)))
         (buffer
          (if session
              (or (and (buffer-live-p (omp-ade-session-buffer session))
                       (omp-ade-session-buffer session))
                  (omp-ade--session-buffer-from-process
                   (omp-ade-session-process session)))
            (omp-ade--get-session-buffer))))
    (if buffer
        (omp-ade--toggle-existing-window buffer working-dir)
      (user-error "No Session for this project"))))

;;;###autoload
(defun omp-ade-toggle-recent ()
  "Toggle visibility of the most recent Session window.
If any Claude window is visible, hide all of them.
If no Claude windows are visible, show the most recently accessed one."
  (interactive)
  (let ((found-visible nil))
    ;; Check all sessions and close any visible windows
    (maphash (lambda (session-id _)
               (let* ((session (omp-ade--get-session session-id))
                      (directory (omp-ade-session-directory session))
                      (buffer (omp-ade-session-buffer session)))
                 (when (and buffer
                            (buffer-live-p buffer)
                            (get-buffer-window buffer))
                   ;; Window is visible, use the toggle function to close it
                   (omp-ade--toggle-existing-window buffer directory)
                   (setq found-visible t))))
             omp-ade--sessions)

    (cond
     ;; We found and closed visible windows
     (found-visible
      (message "Closed all Session windows"))

     ;; No windows were visible, show the most recent one
     ((and omp-ade--last-accessed-buffer
           (buffer-live-p omp-ade--last-accessed-buffer))
      (omp-ade--touch-session-for-buffer
       omp-ade--last-accessed-buffer)
      (omp-ade--display-buffer-in-side-window omp-ade--last-accessed-buffer)
      (message "Opened most recent Session"))

     ;; No recent session available
     (t
      (user-error "No recent Session to toggle")))))

(omp-ade-manager--initialize)

(provide 'omp-ade)

;;; omp-ade.el ends here
