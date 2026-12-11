;;; omp-ide-mcp.el --- MCP server for OMP IDE  -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Yoav Orot
;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yoav Orot
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, mcp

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

;; This file implements an MCP (Model Context Protocol) server for OMP IDE.
;; It provides a WebSocket server that Claude CLI can connect to, handling JSON-RPC
;; messages and exposing Emacs functionality through MCP tools.

;;; Code:

;; Declare external functions for byte-compilation
(declare-function websocket-server "websocket" (port &rest plist))
(declare-function websocket-server-close "websocket" (server))
(declare-function websocket-server-filter "websocket" (proc string))
(declare-function websocket-send-text "websocket" (ws text))
(declare-function websocket-send "websocket" (ws frame))
(declare-function websocket-ready-state "websocket" (websocket))
(declare-function websocket-url "websocket" (websocket))
(declare-function websocket-frame-text "websocket" (frame))
(declare-function websocket-frame-opcode "websocket" (frame))
(declare-function make-websocket-frame "websocket" (&rest args))

;; Require websocket at runtime to avoid batch mode issues
(unless (featurep 'websocket)
  (condition-case err
      (require 'websocket)
    (error
     (omp-ide-debug "Failed to load websocket package: %s" (error-message-string err)))))
(require 'json)
(require 'cl-lib)
(require 'project)
(require 'url-parse)
(require 'omp-ide-debug)
(require 'omp-ide-mcp-handlers)
(require 'omp-ide-mcp-server)

;; External declarations
(declare-function omp-ide--preferred-session "omp-ide" (directory &optional host))
(declare-function omp-ide--session-for-buffer "omp-ide" (&optional buffer))
(declare-function omp-ide-session-id "omp-ide" (session))
(declare-function omp-ide-mcp--build-tool-list "omp-ide-mcp-handlers" ())
(declare-function omp-ide-mcp--build-tool-schemas "omp-ide-mcp-handlers" ())
(declare-function omp-ide-mcp--build-tool-descriptions "omp-ide-mcp-handlers" ())

;;; Constants

(defconst omp-ide-mcp-version "2024-11-05"
  "MCP protocol version.")

(defconst omp-ide-mcp-port-range '(10000 . 65535)
  "Port range for WebSocket server.")

(defconst omp-ide-mcp-max-port-attempts 100
  "Maximum number of attempts to find a free port.")

(defconst omp-ide-mcp-ping-interval 30
  "Interval in seconds between ping messages to keep connection alive.")

(defconst omp-ide-mcp-selection-delay 0.05
  "Delay in seconds before sending selection changes to avoid flooding.")

(defconst omp-ide-mcp-initial-notification-delay 0.1
  "Delay in seconds before sending initial notifications after connection.")

;;; Variables

;; Only keep the global sessions table
(defvar omp-ide-mcp--sessions (make-hash-table :test 'equal)
  "Hash table mapping generated session IDs to MCP sessions.")

(defvar omp-ide-mcp--current-message-session nil
  "MCP session handling the current WebSocket message.")

;; Buffer-local cache variables for performance optimization
(defvar-local omp-ide-mcp--buffer-project-cache nil
  "Cached project directory for the current buffer.
This avoids repeated project lookups on every cursor movement.")

(defvar-local omp-ide-mcp--buffer-session-cache nil
  "Cached MCP session for the current buffer.
This avoids repeated session lookups on every cursor movement.")

(defvar-local omp-ide-mcp--buffer-cache-valid nil
  "Whether the buffer-local cache is valid.
Set to nil when cache needs to be invalidated.")

;;; Error Definition

(define-error 'mcp-error "MCP Error" 'error)

;;; Session Management

(cl-defstruct omp-ide-mcp-session
  "Structure to hold all state for a single MCP session."
  id               ; Generated CLI session ID
  server           ; WebSocket server instance
  client           ; Connected WebSocket client
  port             ; Server port
  project-dir      ; Project directory
  deferred         ; Hash table of deferred responses
  ping-timer       ; Ping timer
  selection-timer  ; Selection tracking timer
  last-selection   ; Last selection state
  last-buffer      ; Last active buffer
  active-diffs     ; Hash table of active diffs
  original-tab)    ; Original tab-bar tab where Claude was opened

(defun omp-ide-mcp--get-buffer-project ()
  "Get the project directory for the current buffer.
Returns the expanded project root path if a project is found,
otherwise returns nil.
Uses buffer-local cache to avoid repeated project lookups."
  ;; Check if we have a valid cache
  (if omp-ide-mcp--buffer-cache-valid
      ;; Cache is valid, return cached value (even if nil)
      omp-ide-mcp--buffer-project-cache
    ;; Cache is invalid or doesn't exist, recalculate
    (let ((project-dir (when-let* ((project (project-current)))
                         (expand-file-name (project-root project)))))
      ;; Update cache
      (setq omp-ide-mcp--buffer-project-cache project-dir
            omp-ide-mcp--buffer-cache-valid t)
      project-dir)))

(defun omp-ide-mcp--get-session (session-id)
  "Return the MCP session identified by SESSION-ID, or nil."
  (gethash session-id omp-ide-mcp--sessions))

(defun omp-ide-mcp--sessions-for-project (project-dir)
  "Return every MCP session whose directory is PROJECT-DIR."
  (let ((project-dir (omp-ide-mcp--normalize-directory project-dir))
        sessions)
    (maphash
     (lambda (_session-id session)
       (when (equal project-dir
                    (omp-ide-mcp--normalize-directory
                     (omp-ide-mcp-session-project-dir session)))
         (push session sessions)))
     omp-ide-mcp--sessions)
    sessions))

(defun omp-ide-mcp--get-session-for-project (project-dir)
  "Return the preferred MCP session for PROJECT-DIR, or nil."
  (let* ((sessions (omp-ide-mcp--sessions-for-project project-dir))
         (preferred
          (and (fboundp 'omp-ide--preferred-session)
               (ignore-errors
                 (omp-ide--preferred-session project-dir))))
         (preferred-id (and preferred
                            (omp-ide-session-id preferred))))
    (or (and preferred-id
             (cl-find preferred-id sessions
                      :key #'omp-ide-mcp-session-id
                      :test #'equal))
        (car sessions))))

(defun omp-ide-mcp--normalize-directory (directory)
  "Return DIRECTORY as a normalized absolute directory name."
  (when directory
    (file-name-as-directory (expand-file-name directory))))

(defun omp-ide-mcp--get-buffer-directory ()
  "Return the current buffer's most specific working directory."
  (when-let* ((directory (or (and buffer-file-name
                                  (file-name-directory buffer-file-name))
                             default-directory)))
    (omp-ide-mcp--normalize-directory directory)))

(defun omp-ide-mcp--directory-contains-p (parent child)
  "Return non-nil when PARENT contains CHILD."
  (let ((parent (omp-ide-mcp--normalize-directory parent))
        (child (omp-ide-mcp--normalize-directory child)))
    (and parent child
         (string-prefix-p parent child))))

(defun omp-ide-mcp--directory-related-p (directory other-directory)
  "Return non-nil when DIRECTORY and OTHER-DIRECTORY are in the same tree."
  (or (omp-ide-mcp--directory-contains-p directory other-directory)
      (omp-ide-mcp--directory-contains-p other-directory directory)))

(defun omp-ide-mcp--sort-sessions-by-specificity (sessions)
  "Return SESSIONS sorted from most specific directory to least specific."
  (sort (copy-sequence sessions)
        (lambda (left right)
          (> (length (omp-ide-mcp--normalize-directory
                      (omp-ide-mcp-session-project-dir left)))
             (length (omp-ide-mcp--normalize-directory
                      (omp-ide-mcp-session-project-dir right)))))))

(defun omp-ide-mcp--get-related-sessions (&optional directory)
  "Return sessions related to DIRECTORY or the current buffer."
  (when-let* ((directory (omp-ide-mcp--normalize-directory
                          (or directory (omp-ide-mcp--get-buffer-directory)))))
    (omp-ide-mcp--sort-sessions-by-specificity
     (cl-remove-if-not
      (lambda (session)
        (omp-ide-mcp--directory-related-p
         directory
         (omp-ide-mcp-session-project-dir session)))
      (omp-ide-mcp--active-sessions)))))

(defun omp-ide-mcp--get-current-session ()
  "Get the MCP session attached to the current buffer.
The attached session is the active session whose directory is the
closest parent of the current buffer's directory."
  (or omp-ide-mcp--current-message-session
      (let ((owner (and (fboundp 'omp-ide--session-for-buffer)
                        (omp-ide--session-for-buffer))))
        (if owner
            (omp-ide-mcp--get-session
             (omp-ide-session-id owner))
          (when-let* ((directory (omp-ide-mcp--get-buffer-directory)))
            (when-let* ((closest
                         (car
                          (omp-ide-mcp--sort-sessions-by-specificity
                           (cl-remove-if-not
                            (lambda (session)
                              (omp-ide-mcp--directory-contains-p
                               (omp-ide-mcp-session-project-dir session)
                               directory))
                            (omp-ide-mcp--active-sessions))))))
              (or (omp-ide-mcp--get-session-for-project
                   (omp-ide-mcp-session-project-dir closest))
                  closest)))))))

(defun omp-ide-mcp--resolve-buffer-session ()
  "Resolve and cache the MCP session attached to the current buffer."
  (let ((session (omp-ide-mcp--get-current-session)))
    (setq omp-ide-mcp--buffer-session-cache session
          omp-ide-mcp--buffer-cache-valid t)
    session))

(defun omp-ide-mcp--find-session-by-websocket (ws)
  "Find the MCP session that owns the WebSocket WS.
Searches through all active sessions to find the one with matching client.
Returns the session if found, nil otherwise."
  (let ((found-session nil))
    (maphash (lambda (_project-dir session)
               (when (eq (omp-ide-mcp-session-client session) ws)
                 (setq found-session session)))
             omp-ide-mcp--sessions)
    found-session))

(defun omp-ide-mcp--active-sessions ()
  "Return a list of all active MCP sessions."
  (let ((sessions '()))
    (maphash (lambda (_project-dir session)
               (push session sessions))
             omp-ide-mcp--sessions)
    sessions))

;;; Backward Compatibility Layer

;;; Lockfile Management

(defun omp-ide-mcp--lockfile-directory ()
  "Return the directory for MCP lockfiles."
  (expand-file-name "~/.claude/ide/"))

(defun omp-ide-mcp--lockfile-path (port)
  "Return the lockfile path for PORT."
  (format "%s%d.lock" (omp-ide-mcp--lockfile-directory) port))

(defun omp-ide-mcp--create-lockfile (port project-dir)
  "Create a lockfile for PORT with server information for PROJECT-DIR."
  (let* ((lockfile-dir (omp-ide-mcp--lockfile-directory))
         (lockfile-path (omp-ide-mcp--lockfile-path port))
         (workspace-folders (vector project-dir))
         (lockfile-content `((pid . ,(emacs-pid))
                             (workspaceFolders . ,workspace-folders)
                             (ideName . "Emacs")
                             (transport . "ws"))))
    ;; Ensure directory exists
    (make-directory lockfile-dir t)
    ;; Write lockfile directly without temp file
    (condition-case err
        (with-temp-file lockfile-path
          (insert (json-encode lockfile-content)))
      (error
       (omp-ide-debug "Failed to create lockfile: %s" err)
       (signal 'mcp-error (list (format "Failed to create lockfile: %s" (error-message-string err))))))))

(defun omp-ide-mcp--remove-lockfile (port)
  "Remove the lockfile for PORT."
  (when port
    (let ((lockfile-path (omp-ide-mcp--lockfile-path port)))
      (omp-ide-debug "Attempting to remove lockfile: %s" lockfile-path)
      (if (file-exists-p lockfile-path)
          (progn
            (delete-file lockfile-path)
            (omp-ide-debug "Lockfile deleted: %s" lockfile-path))
        (omp-ide-debug "Lockfile not found: %s" lockfile-path)))))


;;; JSON-RPC Message Handling

(defun omp-ide-mcp--make-response (id result)
  "Create a JSON-RPC response with ID and RESULT."
  `((jsonrpc . "2.0")
    (id . ,id)
    (result . ,result)))

(defun omp-ide-mcp--make-error-response (id code message &optional data)
  "Create a JSON-RPC error response with ID, CODE, MESSAGE and optional DATA."
  `((jsonrpc . "2.0")
    (id . ,id)
    (error . ((code . ,code)
              (message . ,message)
              ,@(when data `((data . ,data)))))))

(defun omp-ide-mcp--send-notification-to-session (session method params)
  "Send a JSON-RPC notification with METHOD and PARAMS to SESSION."
  (when-let* ((client (omp-ide-mcp-session-client session)))
    (let ((message `((jsonrpc . "2.0")
                     (method . ,method)
                     (params . ,params))))
      (omp-ide-debug "Sending notification: %s" (json-encode message))
      (condition-case err
          (progn
            (websocket-send-text client (json-encode message))
            (omp-ide-debug "Sent %s notification" method))
        (error
         (omp-ide-debug "Failed to send notification %s: %s" method err))))))

(defun omp-ide-mcp--send-notification (method params)
  "Send a JSON-RPC notification with METHOD and PARAMS to the current session."
  (when-let* ((session (omp-ide-mcp--get-current-session)))
    (omp-ide-mcp--send-notification-to-session session method params)))

(defun omp-ide-mcp--handle-initialize (id _params &optional session)
  "Handle the initialize request with ID."
  (omp-ide-debug "Handling initialize request with id: %s" id)
  ;; Start ping timer after successful initialization
  ;; DISABLED: Ping causing connection issues - needs investigation
  ;; (omp-ide-mcp--start-ping-timer)

  ;; Send tools/list_changed notification after initialization
  (omp-ide-debug "Scheduling tools/list_changed notification")
  (run-with-timer omp-ide-mcp-initial-notification-delay nil
                  (lambda ()
                    (omp-ide-debug "Sending tools/list_changed notification")
                    (if session
                        (omp-ide-mcp--send-notification-to-session
                         session "notifications/tools/list_changed"
                         (make-hash-table :test 'equal))
                      (omp-ide-mcp--send-notification
                       "notifications/tools/list_changed"
                       (make-hash-table :test 'equal)))))

  (let ((response `((protocolVersion . ,omp-ide-mcp-version)
                    (capabilities . ((tools . ((listChanged . t)))
                                     (resources . ((subscribe . :json-false)
                                                   (listChanged . :json-false)))
                                     (prompts . ((listChanged . t)))
                                     (logging . ,(make-hash-table :test 'equal))))
                    (serverInfo . ((name . "omp-ide-mcp")
                                   (version . "0.1.0"))))))
    (omp-ide-debug "Initialize response capabilities: tools.listChanged=%s, resources.subscribe=%s, resources.listChanged=%s, prompts.listChanged=%s"
                   t :json-false :json-false t)
    (omp-ide-mcp--make-response id response)))

(defun omp-ide-mcp--prepare-schema-for-json (schema)
  "Prepare SCHEMA for JSON encoding.
Converts :json-empty to empty hash tables which json-encode will
turn into {}. Recursively processes nested structures."
  (cond
   ;; If it's :json-empty, return an empty alist which json-encode will convert to {}
   ((eq schema :json-empty)
    (make-hash-table :test 'equal))
   ;; If it's a list, recursively process each element
   ((listp schema)
    (mapcar (lambda (item)
              (if (consp item)
                  (cons (car item) (omp-ide-mcp--prepare-schema-for-json (cdr item)))
                item))
            schema))
   ;; Otherwise return as-is
   (t schema)))

(defun omp-ide-mcp--handle-tools-list (id _params)
  "Handle the tools/list request with ID."
  (omp-ide-debug "Handling tools/list request with id: %s" id)
  ;; Rebuild tool lists to respect current settings
  (setq omp-ide-mcp-tools (omp-ide-mcp--build-tool-list))
  (setq omp-ide-mcp-tool-schemas (omp-ide-mcp--build-tool-schemas))
  (setq omp-ide-mcp-tool-descriptions (omp-ide-mcp--build-tool-descriptions))
  ;; Ensure handlers are loaded
  (omp-ide-debug "Building tools list from %d registered tools"
                 (length omp-ide-mcp-tools))
  (let ((tools '()))
    (dolist (tool-entry omp-ide-mcp-tools)
      (let* ((name (car tool-entry))
             (schema (alist-get name omp-ide-mcp-tool-schemas nil nil #'string=))
             (prepared-schema (omp-ide-mcp--prepare-schema-for-json schema))
             (description (alist-get name omp-ide-mcp-tool-descriptions nil nil #'string=)))
        (omp-ide-debug "  Tool: %s (has schema: %s, has description: %s)"
                       name
                       (if schema "yes" "no")
                       (if description "yes" "no"))
        (push `((name . ,name)
                (description . ,description)
                (inputSchema . ,prepared-schema))
              tools)))
    (let* ((tools-array (vconcat (nreverse tools)))
           (response `((tools . ,tools-array))))
      (omp-ide-debug "Returning %d tools in response" (length tools-array))
      (omp-ide-mcp--make-response id response))))

(defun omp-ide-mcp--handle-prompts-list (id _params)
  "Handle the prompts/list request with ID."
  ;; Return empty prompts list for now - Claude Code doesn't require any prompts
  (omp-ide-mcp--make-response id '((prompts . []))))

(defun omp-ide-mcp--handle-tools-call (id params &optional session)
  "Handle the tools/call request with ID and PARAMS.
Optional SESSION contains the MCP session context."
  (omp-ide-debug "Handling tools/call request with id: %s" id)
  ;; Ensure handlers are loaded
  (let* ((tool-name (alist-get 'name params))
         (arguments (alist-get 'arguments params))
         (handler (alist-get tool-name omp-ide-mcp-tools nil nil #'string=)))
    (omp-ide-debug "Tool call: %s with arguments: %S" tool-name arguments)
    (if handler
        (condition-case err
            (progn
              (omp-ide-debug "Found handler for tool: %s" tool-name)
              (let ((result (if (member tool-name '("getDiagnostics"))
                                ;; Pass session to handlers that need it
                                (funcall handler arguments session)
                              (funcall handler arguments))))
                ;; Check if this is a deferred response
                (if (alist-get 'deferred result)
                    (progn
                      (omp-ide-debug "Tool %s returned deferred, storing id %s" tool-name id)
                      ;; Store the request ID for later in the current session
                      (let* ((unique-key (alist-get 'unique-key result))
                             (storage-key (if unique-key
                                              (format "%s-%s" tool-name unique-key)
                                            tool-name))
                             ;; Get session from result or try to find current session
                             (result-session (alist-get 'session result))
                             (session (or result-session
                                          (omp-ide-mcp--get-current-session))))
                        (if session
                            (let ((session-deferred (omp-ide-mcp-session-deferred session)))
                              (puthash storage-key id session-deferred)
                              (omp-ide-debug "Stored deferred response in session for %s"
                                             (omp-ide-mcp-session-project-dir session)))
                          (omp-ide-debug "Warning: No session found, cannot store deferred response")))
                      ;; Don't send a response yet
                      nil)
                  ;; Normal response
                  (omp-ide-debug "Tool %s returned result: %S" tool-name result)
                  (omp-ide-mcp--make-response id `((content . ,result))))))
          (mcp-error
           (omp-ide-debug "Tool %s threw MCP error: %S" tool-name err)
           (omp-ide-mcp--make-error-response
            id -32603 (if (listp (cdr err))
                          (car (cdr err))
                        (cdr err))))
          (error
           (omp-ide-debug "Tool %s threw error: %S" tool-name err)
           (omp-ide-mcp--make-error-response
            id -32603 (format "Tool execution failed: %s" (error-message-string err)))))
      (progn
        (omp-ide-debug "Unknown tool requested: %s" tool-name)
        (omp-ide-mcp--make-error-response
         id -32601 (format "Unknown tool: %s" tool-name))))))

(defun omp-ide-mcp--handle-message (message &optional session)
  "Handle incoming JSON-RPC MESSAGE from SESSION."
  (let ((omp-ide-mcp--current-message-session
         (or session omp-ide-mcp--current-message-session)))
    (when message
      (omp-ide-debug "Processing message with method: %s, id: %s"
                     (alist-get 'method message)
                     (alist-get 'id message))
      (let* ((method (alist-get 'method message))
             (id (alist-get 'id message))
             (params (alist-get 'params message))
             (response
              (cond
               ;; Request handlers
               ((string= method "initialize")
                (omp-ide-debug "Handling initialize request")
                (omp-ide-mcp--handle-initialize id params session))
               ((string= method "tools/list")
                (omp-ide-debug "Handling tools/list request")
                (omp-ide-mcp--handle-tools-list id params))
               ((string= method "tools/call")
                (omp-ide-debug "Handling tools/call request")
                (omp-ide-mcp--handle-tools-call id params session))
               ((string= method "prompts/list")
                (omp-ide-debug "Handling prompts/list request")
                (omp-ide-mcp--handle-prompts-list id params))
               ;; Unknown method
               (id
                (omp-ide-debug "Unknown method: %s (sending error response)" method)
                (omp-ide-mcp--make-error-response
                 id -32601 (format "Method not found: %s" method)))
               ;; Notification (no id) - ignore
               (t
                (omp-ide-debug "Received notification (no response needed): %s" method)
                nil))))
        ;; Send response if we have one
        (cond
         ;; We have a response to send
         (response
          (let ((client (if session
                            (omp-ide-mcp-session-client session)
                          ;; Fallback: try to find session from current buffer using cache
                          (when-let* ((s (or (when (and omp-ide-mcp--buffer-cache-valid
                                                        omp-ide-mcp--buffer-session-cache)
                                               omp-ide-mcp--buffer-session-cache)
                                             (omp-ide-mcp--resolve-buffer-session))))
                            (omp-ide-mcp-session-client s)))))
            (if client
                (let ((response-text (json-encode response)))
                  (omp-ide-debug "Sending response for method %s (id %s): %s" method id response-text)
                  (omp-ide-debug "MCP sending response for %s: %s" method response-text)
                  (condition-case err
                      (websocket-send-text client response-text)
                    (error
                     (omp-ide-debug "Error sending response: %s" err)
                     (omp-ide-debug "Error sending MCP response: %s" err))))
              (omp-ide-debug "No client connected, cannot send response"))))
         ;; No response but we have an ID (deferred response)
         ((and id (not response))
          (omp-ide-debug "No response generated for method %s (id %s) - likely deferred" method id)
          ;; Check if it's stored as deferred in any session
          (let ((tool-name (alist-get 'name params))
                (found nil))
            (when tool-name
              (maphash (lambda (_proj-dir s)
                         (when (gethash tool-name (omp-ide-mcp-session-deferred s))
                           (setq found t)))
                       omp-ide-mcp--sessions)
              (when found
                (omp-ide-debug "Confirmed: %s is waiting for deferred response" tool-name)))))
         ;; No response and no ID (notification)
         (t
          (omp-ide-debug "No response needed for notification: %s" method)))))))

;;; WebSocket Server


(defun omp-ide-mcp--find-free-port (&optional session-id)
  "Find a free port, binding callbacks to SESSION-ID when provided."
  (let ((min-port (car omp-ide-mcp-port-range))
        (max-port (cdr omp-ide-mcp-port-range))
        (max-attempts omp-ide-mcp-max-port-attempts)
        (attempts 0)
        (found-port nil))
    (omp-ide-debug "Starting port search in range %d-%d" min-port max-port)
    (while (and (< attempts max-attempts) (not found-port))
      (let* ((port (+ min-port (random (- max-port min-port))))
             (server (condition-case err
                         (progn
                           (omp-ide-debug "Trying to bind to port %d" port)
                           (let ((ws-server (websocket-server
                                             port
                                             :host "127.0.0.1"
                                             :on-open (if session-id
                                                          (lambda (ws)
                                                            (omp-ide-mcp--on-open
                                                             ws session-id))
                                                        #'omp-ide-mcp--on-open)
                                             :on-message (if session-id
                                                             (lambda (ws frame)
                                                               (omp-ide-mcp--on-message
                                                                ws frame session-id))
                                                           #'omp-ide-mcp--on-message)
                                             :on-error #'omp-ide-mcp--on-error
                                             :on-close (if session-id
                                                           (lambda (ws)
                                                             (omp-ide-mcp--on-close
                                                              ws session-id))
                                                         #'omp-ide-mcp--on-close)
                                             :on-ping #'omp-ide-mcp--on-ping
                                             :protocol '("mcp"))))
                             ;; Add debug filter to see raw data (only if debugging)
                             (when (and ws-server omp-ide-debug)
                               (set-process-filter ws-server
                                                   (lambda (proc string)
                                                     ;; Only log if it looks like text (not binary WebSocket frames)
                                                     (if (string-match-p "^[[:print:][:space:]]+$" string)
                                                         (omp-ide-debug "Server received text data: %S" string)
                                                       (omp-ide-debug "Server received binary frame (%d bytes)" (length string)))
                                                     (websocket-server-filter proc string))))
                             ws-server))
                       (error
                        (omp-ide-debug "Failed to bind to port %d: %s" port err)
                        (omp-ide-debug "Failed to start server on port %d: %s" port err)
                        nil))))
        (if server
            (progn
              (setq found-port (cons server port))
              (omp-ide-debug "Successfully bound to port %d" port)
              (omp-ide-debug "Server object: %S" server)
              (omp-ide-debug "WebSocket server started on port %d" port))
          (cl-incf attempts))))
    (or found-port
        (error "Could not find free port in range %d-%d" min-port max-port))))

(defun omp-ide-mcp--on-open (ws &optional session-id)
  "Handle new WebSocket connection WS for SESSION-ID."
  (omp-ide-debug "=== WebSocket connection opened ===")
  (omp-ide-debug "WebSocket object: %S" ws)
  (omp-ide-debug "WebSocket state: %s" (websocket-ready-state ws))
  (omp-ide-debug "WebSocket URL: %s" (websocket-url ws))
  (let ((session (and session-id
                      (omp-ide-mcp--get-session session-id))))
    ;; Retain port discovery for direct legacy callback users.
    (unless session
      (let ((ws-string (format "%s" ws)))
        (when (string-match "on port \\([0-9]+\\)" ws-string)
          (let ((port (string-to-number (match-string 1 ws-string))))
            (maphash (lambda (_id candidate)
                       (when (eq (omp-ide-mcp-session-port candidate) port)
                         (setq session candidate)))
                     omp-ide-mcp--sessions)))))
    (if session
        (progn
          (setf (omp-ide-mcp-session-client session) ws)
          (omp-ide-debug "Claude Code connected to MCP server for %s"
                         (file-name-nondirectory
                          (directory-file-name (omp-ide-mcp-session-project-dir session))))
          (let* ((project-dir (omp-ide-mcp-session-project-dir session))
                 (active-buffer
                  (and (buffer-live-p
                        (omp-ide-mcp-session-last-buffer session))
                       (omp-ide-mcp-session-last-buffer session))))
            (when (and (buffer-live-p active-buffer)
                       (with-current-buffer active-buffer
                         (and buffer-file-name
                              (string-prefix-p
                               (expand-file-name project-dir)
                               (expand-file-name buffer-file-name)))))
              (setf (omp-ide-mcp-session-last-buffer session) active-buffer)
              (omp-ide-mcp-server-update-last-active-buffer
               (or (omp-ide-mcp-session-id session) session-id)
               active-buffer)
              (run-at-time
               omp-ide-mcp-initial-notification-delay nil
               (lambda ()
                 (when (buffer-live-p active-buffer)
                   (with-current-buffer active-buffer
                     (omp-ide-mcp--send-notification-to-session
                      session
                      "workspace/didChangeActiveEditor"
                      `((uri . ,(concat "file://" buffer-file-name))
                        (path . ,buffer-file-name)
                        (name . ,(buffer-name active-buffer)))))))))))
      (omp-ide-debug
       "Warning: Could not find session for WebSocket connection"))))

(defun omp-ide-mcp--on-message (ws frame &optional session-id)
  "Handle incoming WebSocket message from WS in FRAME for SESSION-ID."
  (omp-ide-debug "=== Received WebSocket frame ===")

  ;; Check if frame is actually a frame struct
  ;; In some edge cases, the websocket library might pass something else
  (condition-case err
      (progn
        ;; Try to get the opcode - this will fail if frame is not a proper struct
        (omp-ide-debug "Frame opcode: %s" (websocket-frame-opcode frame))

        ;; Find the session for this websocket
        (let ((session (or (and session-id
                                (when-let* ((candidate
                                             (omp-ide-mcp--get-session
                                              session-id)))
                                  (and (eq ws
                                           (omp-ide-mcp-session-client
                                            candidate))
                                       candidate)))
                           (omp-ide-mcp--find-session-by-websocket ws))))
          (if session
              (progn
                (let* ((text (websocket-frame-text frame))
                       (message (condition-case err
                                    (json-read-from-string text)
                                  (error
                                   (omp-ide-debug "JSON parse error: %s" err)
                                   (omp-ide-debug "Raw text: %s" text)
                                   (omp-ide-debug "Failed to parse JSON: %s" err)
                                   nil))))
                  (omp-ide-debug "Received: %s" text)
                  (omp-ide-debug "MCP received: %s" text)
                  (when message
                    (let ((omp-ide-mcp--current-message-session session))
                      (omp-ide-mcp--handle-message message session)))))
            (omp-ide-debug "Warning: Could not find session for WebSocket message"))))
    (error
     ;; If we get an error accessing frame properties, log it and continue
     (omp-ide-debug "Error processing WebSocket frame: %s" err)
     (omp-ide-debug "Frame type: %s, Frame value: %S" (type-of frame) frame)
     ;; If frame is a string, it might be raw text data
     (when (stringp frame)
       (omp-ide-debug "Received raw string instead of frame: %s" frame))
     ;; Don't crash the connection, just skip this message
     nil)))

(defun omp-ide-mcp--on-error (ws type err)
  "Handle WebSocket error from WS of TYPE with ERR."
  (omp-ide-debug "=== WebSocket error ===")
  (omp-ide-debug "Error type: %s" type)
  (omp-ide-debug "Error details: %S" err)
  (omp-ide-debug "WebSocket state: %s" (websocket-ready-state ws))
  (omp-ide-log "MCP WebSocket error (%s): %s" type err))

(defun omp-ide-mcp--on-close (ws &optional session-id)
  "Handle WebSocket close for WS owned by SESSION-ID."
  (omp-ide-debug "=== WebSocket connection closed ===")

  ;; Find the session for this websocket
  (let ((session (or (and session-id
                          (omp-ide-mcp--get-session session-id))
                     (omp-ide-mcp--find-session-by-websocket ws))))
    (when (and session
               (eq ws (omp-ide-mcp-session-client session)))
      ;; Clear the client in the session
      (setf (omp-ide-mcp-session-client session) nil)
      ;; Stop the ping timer for this session
      (omp-ide-mcp--stop-ping-timer session)
      (omp-ide-debug "Final WebSocket state: %s" (websocket-ready-state ws))
      (omp-ide-debug "Claude Code disconnected from MCP server for %s"
                     (file-name-nondirectory
                      (directory-file-name (omp-ide-mcp-session-project-dir session)))))))

(defun omp-ide-mcp--on-ping (_ws _frame)
  "Handle WebSocket ping from WS in FRAME."
  (omp-ide-debug "Received ping frame, sending pong")
  ;; websocket.el automatically sends pong response, we just log it
  )

;;; Ping/Pong Keepalive

(defun omp-ide-mcp--start-ping-timer (session)
  "Start the ping timer for keepalive for SESSION."
  (omp-ide-mcp--stop-ping-timer session)
  (let ((timer (run-with-timer omp-ide-mcp-ping-interval omp-ide-mcp-ping-interval
                               (lambda ()
                                 (omp-ide-mcp--send-ping session)))))
    (setf (omp-ide-mcp-session-ping-timer session) timer)))

(defun omp-ide-mcp--stop-ping-timer (session)
  "Stop the ping timer for SESSION."
  (when-let* ((timer (omp-ide-mcp-session-ping-timer session)))
    (cancel-timer timer)
    (setf (omp-ide-mcp-session-ping-timer session) nil)))

(defun omp-ide-mcp--send-ping (session)
  "Send a ping frame to keep connection alive for SESSION."
  (when-let* ((client (omp-ide-mcp-session-client session)))
    (condition-case err
        (websocket-send client
                        (make-websocket-frame :opcode 'ping
                                              :payload ""))
      (error
       (omp-ide-debug "Failed to send ping: %s" err)))))

;;; Cache Management

(defun omp-ide-mcp--invalidate-buffer-cache ()
  "Invalidate the buffer-local cache for project and session.
This should be called when the buffer's context might have changed."
  (interactive)
  (setq omp-ide-mcp--buffer-project-cache nil
        omp-ide-mcp--buffer-session-cache nil
        omp-ide-mcp--buffer-cache-valid nil))

(defun omp-ide-mcp--setup-buffer-cache-hooks ()
  "Set up hooks to invalidate cache when buffer context changes."
  ;; Invalidate cache when file is saved to a new location
  (add-hook 'after-save-hook #'omp-ide-mcp--invalidate-buffer-cache nil t)
  ;; Invalidate cache when buffer's file association changes
  (add-hook 'after-change-major-mode-hook #'omp-ide-mcp--invalidate-buffer-cache nil t))

;;; Selection and Buffer Tracking

(defun omp-ide-mcp--track-selection ()
  "Track selection changes and notify Claude for the current buffer's project."
  ;; Early exit for non-file buffers
  (when (buffer-file-name)
    ;; Try to use cached session first
    (let ((session (if (and omp-ide-mcp--buffer-cache-valid
                            omp-ide-mcp--buffer-session-cache)
                       ;; Use cached session (only if non-nil)
                       omp-ide-mcp--buffer-session-cache
                     (omp-ide-mcp--resolve-buffer-session))))
      ;; Only proceed if we have a session
      (when session
        ;; Cancel any existing timer for this session
        (when-let* ((timer (omp-ide-mcp-session-selection-timer session)))
          (cancel-timer timer))
        ;; Set new timer for this session
        (let ((project-dir (omp-ide-mcp-session-project-dir session))
              (current-buffer (current-buffer)))
          (setf (omp-ide-mcp-session-selection-timer session)
                (run-with-timer omp-ide-mcp-selection-delay nil
                                (lambda ()
                                  ;; Make sure we're in the right buffer context when timer fires
                                  (when (buffer-live-p current-buffer)
                                    (with-current-buffer current-buffer
                                      (omp-ide-mcp--send-selection-for-project project-dir)))))))))))

(defun omp-ide-mcp--send-selection-for-project (project-dir)
  "Send current selection to Claude for PROJECT-DIR."
  (let* ((sessions (omp-ide-mcp--sessions-for-project project-dir))
         (file-path (buffer-file-name))
         (file-in-project
          (and file-path
               (string-prefix-p (expand-file-name project-dir)
                                (expand-file-name file-path))))
         (cursor-pos (point))
         (current-state
          (and file-in-project
               (cond
                ((and (fboundp 'evil-visual-state-p)
                      (evil-visual-state-p)
                      (memq (evil-visual-type) '(line screen-line)))
                 (let ((range (evil-contract-range (evil-visual-range))))
                   (list cursor-pos (nth 0 range) (nth 1 range))))
                ((use-region-p)
                 (list cursor-pos (region-beginning) (region-end)))
                (t (list cursor-pos cursor-pos cursor-pos)))))
         (selection (and current-state
                         (omp-ide-mcp-handle-get-current-selection nil))))
    (dolist (session sessions)
      (setf (omp-ide-mcp-session-selection-timer session) nil)
      (if (not current-state)
          (setf (omp-ide-mcp-session-last-selection session) nil)
        (when (and (omp-ide-mcp-session-client session)
                   (not (equal current-state
                               (omp-ide-mcp-session-last-selection session))))
          (setf (omp-ide-mcp-session-last-selection session) current-state)
          (omp-ide-mcp--send-notification-to-session
           session "selection_changed" selection))))))

(defun omp-ide-mcp--send-selection ()
  "Send current selection to Claude."
  ;; Try to use cached session first to avoid redundant project lookups
  (let ((session (if (and omp-ide-mcp--buffer-cache-valid
                          omp-ide-mcp--buffer-session-cache)
                     ;; Use cached session (only if non-nil)
                     omp-ide-mcp--buffer-session-cache
                   (omp-ide-mcp--resolve-buffer-session))))
    (when session
      (let ((project-dir (omp-ide-mcp-session-project-dir session)))
        (omp-ide-mcp--send-selection-for-project project-dir)))))

(defun omp-ide-mcp--track-active-buffer ()
  "Track active buffer changes and notify Claude for the current buffer's project."
  (let ((current-buffer (current-buffer))
        (file-path (buffer-file-name)))
    (when file-path
      (let ((session (if (and omp-ide-mcp--buffer-cache-valid
                              omp-ide-mcp--buffer-session-cache)
                         omp-ide-mcp--buffer-session-cache
                       (omp-ide-mcp--resolve-buffer-session))))
        (when session
          (let ((project-dir (omp-ide-mcp-session-project-dir session)))
            (when (string-prefix-p (expand-file-name project-dir)
                                   (expand-file-name file-path))
              (dolist (sibling
                       (omp-ide-mcp--sessions-for-project project-dir))
                (let ((changed
                       (not (eq current-buffer
                                (omp-ide-mcp-session-last-buffer sibling)))))
                  (setf (omp-ide-mcp-session-last-buffer sibling)
                        current-buffer)
                  (omp-ide-mcp-server-update-last-active-buffer
                   (omp-ide-mcp-session-id sibling) current-buffer)
                  (when (and changed
                             (omp-ide-mcp-session-client sibling))
                    (omp-ide-mcp--send-notification-to-session
                     sibling
                     "workspace/didChangeActiveEditor"
                     `((uri . ,(concat "file://" file-path))
                       (path . ,file-path)
                       (name . ,(buffer-name current-buffer))))))))))))))

;;; Public API

(defun omp-ide-mcp-start (&optional project-directory session-id)
  "Start an MCP server for SESSION-ID in PROJECT-DIRECTORY.
When SESSION-ID is nil, retain the legacy directory key."
  (omp-ide-debug "=== Starting MCP server ===")

  (let* ((project-dir (expand-file-name (or project-directory default-directory)))
         (session-id (or session-id project-dir))
         (existing-session (gethash session-id omp-ide-mcp--sessions)))

    ;; If there's an existing session for this project, return its port
    (if existing-session
        (progn
          (omp-ide-debug "Reusing existing session for %s" project-dir)
          (omp-ide-mcp-session-port existing-session))

      ;; Create new session
      (let* ((session (make-omp-ide-mcp-session
                       :id session-id
                       :project-dir project-dir
                       :last-buffer
                       (and buffer-file-name
                            (omp-ide-mcp--directory-contains-p
                             project-dir buffer-file-name)
                            (current-buffer))
                       :deferred (make-hash-table :test 'equal)
                       :active-diffs (make-hash-table :test 'equal)
                       :original-tab (when (fboundp 'tab-bar--current-tab)
                                       (tab-bar--current-tab))))
             (server-and-port (omp-ide-mcp--find-free-port session-id))
             (server (car server-and-port))
             (port (cdr server-and-port)))

        ;; Set port and server in session
        (setf (omp-ide-mcp-session-port session) port
              (omp-ide-mcp-session-server session) server)

        ;; Store session
        (puthash session-id session omp-ide-mcp--sessions)
        (condition-case err
            (progn
              (omp-ide-debug "Project directory: %s" project-dir)
              (omp-ide-debug "Creating lockfile for port %d" port)
              (omp-ide-mcp--create-lockfile port project-dir)
              (add-hook 'post-command-hook #'omp-ide-mcp--track-selection)
              (add-hook 'post-command-hook #'omp-ide-mcp--track-active-buffer)
              (omp-ide-debug "MCP server ready on port %d" port)
              (omp-ide-debug "MCP server started on port %d for %s" port
                             (file-name-nondirectory
                              (directory-file-name project-dir)))
              port)
          (error
           (omp-ide-mcp-stop-session session-id)
           (signal (car err) (cdr err))))))))

(defun omp-ide-mcp-stop-session (session-id)
  "Stop the MCP session identified by SESSION-ID."
  (when-let* ((session (gethash session-id omp-ide-mcp--sessions)))
    (let ((project-dir (omp-ide-mcp-session-project-dir session)))
      (omp-ide-debug "Stopping MCP session %s for %s"
                     session-id project-dir)

      ;; Close server and client
      (when-let* ((server (omp-ide-mcp-session-server session)))
        (websocket-server-close server))

      ;; Stop timers
      (when-let* ((ping-timer (omp-ide-mcp-session-ping-timer session)))
        (cancel-timer ping-timer))
      (when-let* ((sel-timer (omp-ide-mcp-session-selection-timer session)))
        (cancel-timer sel-timer))

      ;; Remove lockfile
      (when-let* ((port (omp-ide-mcp-session-port session)))
        (omp-ide-debug "Removing lockfile for port %d" port)
        (omp-ide-mcp--remove-lockfile port))

      ;; Remove session from registry
      (remhash session-id omp-ide-mcp--sessions)

      ;; Invalidate cache in all buffers that belong to this project.
      ;; After the last session, also drop the buffer-local hooks that
      ;; `openFile' added, since nothing reads the cache any more.
      (let ((last-session-p (= 0 (hash-table-count omp-ide-mcp--sessions))))
        (dolist (buffer (buffer-list))
          (with-current-buffer buffer
            (when (or (eq omp-ide-mcp--buffer-session-cache session)
                      (and omp-ide-mcp--buffer-project-cache
                           (string= omp-ide-mcp--buffer-project-cache
                                    project-dir)))
              (omp-ide-mcp--invalidate-buffer-cache))
            (when last-session-p
              (remove-hook 'after-save-hook
                           #'omp-ide-mcp--invalidate-buffer-cache t)
              (remove-hook 'after-change-major-mode-hook
                           #'omp-ide-mcp--invalidate-buffer-cache t))))

        ;; Remove hooks if no more sessions
        (when last-session-p
          (remove-hook 'post-command-hook #'omp-ide-mcp--track-selection)
          (remove-hook 'post-command-hook #'omp-ide-mcp--track-active-buffer)))

      (omp-ide-debug "MCP server stopped for %s"
                     (file-name-nondirectory
                      (directory-file-name project-dir))))))

(defun omp-ide-mcp-stop ()
  "Stop the MCP server for the current project or directory."
  (omp-ide-debug "Stopping MCP server...")

  (let* ((owner (and (fboundp 'omp-ide--session-for-buffer)
                     (omp-ide--session-for-buffer)))
         (session (omp-ide-mcp--get-current-session)))
    (cond
     (session
      (omp-ide-mcp-stop-session
       (omp-ide-mcp-session-id session)))
     (owner
      (omp-ide-debug "No MCP server for the current session"))
     (t
      ;; No specific project - stop all sessions (backward compatibility).
      (let ((sessions (hash-table-keys omp-ide-mcp--sessions)))
        (if sessions
            (dolist (id sessions)
              (omp-ide-mcp-stop-session id))
          (omp-ide-debug "No MCP servers running")))))))

(defun omp-ide-mcp-send-at-mentioned (&optional session)
  "Send at-mentioned notification.
If a region is selected, send the selected lines.
Otherwise, send the current line.  Optional SESSION is the exact target."
  (let* ((file-path (or (buffer-file-name) ""))
         (start-line
          (cond
           ((and (fboundp 'evil-visual-state-p)
                 (evil-visual-state-p)
                 (memq (evil-visual-type) '(line screen-line)))
            (1- (line-number-at-pos
                 (nth 0 (evil-contract-range (evil-visual-range))))))
           ((use-region-p)
            (1- (line-number-at-pos (region-beginning))))
           (t (1- (line-number-at-pos (point))))))
         (end-line
          (cond
           ((and (fboundp 'evil-visual-state-p)
                 (evil-visual-state-p)
                 (memq (evil-visual-type) '(line screen-line)))
            (1- (line-number-at-pos
                 (nth 1 (evil-contract-range (evil-visual-range))))))
           ((use-region-p)
            (1- (line-number-at-pos (region-end))))
           (t (1- (line-number-at-pos (point)))))))
    (let ((params `((filePath . ,file-path)
                    (lineStart . ,start-line)
                    (lineEnd . ,end-line))))
      (if session
          (omp-ide-mcp--send-notification-to-session
           session "at_mentioned" params)
        (omp-ide-mcp--send-notification "at_mentioned" params)))))

(defun omp-ide-mcp-complete-deferred (session tool-name result &optional unique-key)
  "Complete a deferred response for SESSION and TOOL-NAME with RESULT.
SESSION is the MCP session that owns the deferred response.
If UNIQUE-KEY is provided, it's used to disambiguate multiple deferred
responses."
  (let* ((lookup-key (if unique-key
                         (format "%s-%s" tool-name unique-key)
                       tool-name)))
    (omp-ide-debug "Complete deferred for %s" lookup-key)
    (if (not session)
        (omp-ide-debug "No session provided for completing deferred response %s" lookup-key)
      ;; Use the provided session directly
      (let* ((session-deferred (omp-ide-mcp-session-deferred session))
             (id (gethash lookup-key session-deferred)))
        (if id
            (let ((client (omp-ide-mcp-session-client session)))
              (omp-ide-debug "Found deferred response id %s in session for %s"
                             id (omp-ide-mcp-session-project-dir session))
              (remhash lookup-key session-deferred)
              (if client
                  (let* ((response (omp-ide-mcp--make-response id `((content . ,result))))
                         (json-response (json-encode response)))
                    (omp-ide-debug "Sending deferred response: %s" json-response)
                    ;; The socket may close while the user answers the
                    ;; diff prompt; that must not abort their command.
                    (condition-case err
                        (progn
                          (websocket-send-text client json-response)
                          (omp-ide-debug "Deferred response sent"))
                      (error
                       (omp-ide-debug "Failed to send deferred response %s: %s"
                                      lookup-key err))))
                (omp-ide-debug "No client connected for session, cannot send deferred response")))
          (omp-ide-debug "No deferred response found for %s" lookup-key))))))

;;; Cleanup on exit

(defun omp-ide-mcp--cleanup ()
  "Cleanup all MCP sessions on Emacs exit."
  (dolist (session-id (hash-table-keys omp-ide-mcp--sessions))
    (omp-ide-mcp-stop-session session-id)))

(add-hook 'kill-emacs-hook #'omp-ide-mcp--cleanup)

(provide 'omp-ide-mcp)

;;; omp-ide-mcp.el ends here
