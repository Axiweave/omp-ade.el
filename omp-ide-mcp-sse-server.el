;;; omp-ide-mcp-sse-server.el --- Legacy MCP HTTP+SSE server for omp  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yu-Fu Fu <yufu@yfu.tw>
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, mcp, sse, omp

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

;; This module lets oh-my-pi (omp) receive the user's active Emacs
;; selection, using the legacy MCP HTTP+SSE transport (protocol
;; revision 2024-11-05).  omp has no WebSocket MCP transport, so the
;; existing `omp-ide-mcp.el' WebSocket server cannot serve it.
;; stdio is impossible: omp spawns the lockfile `command' and owns its
;; stdin/stdout, and a live Emacs cannot be that child.  This server
;; therefore speaks `transport: "sse"', the same transport omp already
;; uses against the real VS Code Claude Code extension.
;;
;; It advertises itself through a lockfile in ~/.omp/ide/, accepts a
;; GET /sse connection per omp client, and pushes `selection_changed'
;; notifications to every session whose `roots/list' answer contains
;; the selected file.  It also accepts the inbound `session_state_changed'
;; notification that omp sends for its own lifecycle (idle, working,
;; needs-input, done, failed) and stores that state on the matching Emacs
;; session buffer.  It exposes no MCP tools; the empty `capabilities'
;; object returned from `initialize' is what keeps omp from calling
;; `tools/list', `resources/list', and `prompts/list'.
;;
;; Known ceiling: omp attaches to the *first* supported lockfile it
;; finds in sorted order, so with two Emacs instances running
;; simultaneously an omp client may attach to the other one.  The pid
;; sweep in `omp-ide-mcp-sse--sweep-stale-lockfiles' only
;; removes lockfiles left behind by a dead Emacs.

;;; Code:

(require 'json)
(require 'cl-lib)
(require 'subr-x)
(require 'eieio)
(require 'url-util)
(require 'omp-ide-debug)
(require 'omp-ide-mcp)

;; Require web-server at runtime to avoid batch mode issues
(unless (featurep 'web-server)
  (condition-case err
      (require 'web-server)
    (error
     (omp-ide-debug "Failed to load web-server package: %s" (error-message-string err)))))

;; Web-server declarations
(declare-function ws-start "web-server" (handlers port &optional log-buffer &rest network-args))
(declare-function ws-stop "web-server" (server))
(declare-function ws-process "web-server" (object))
(declare-function ws-requests "web-server" (server))
(declare-function ws-headers "web-server" (request))
(declare-function ws-body "web-server" (request))
(declare-function ws-response-header "web-server" (proc code &rest headers))
(declare-function omp-ide--session-buffer-for-agent "omp-ide" (zmx-name buffer-name))
(declare-function omp-ide-session-buffer-p "omp-ide-session" (buffer))
(declare-function omp-ide-session-idle-set-agent-state "omp-ide-session-idle" (state &optional acknowledged))
(declare-function omp-ide-session-relocate "omp-ide" (buffer directory))

;;; Constants

(defconst omp-ide-mcp-sse-lockfile-directory (expand-file-name "~/.omp/ide/")
  "Directory where omp discovers IDE MCP lockfiles.
This is omp's own fixed home-relative convention; it is not routed
through XDG.")

;;; State

(defvar omp-ide-mcp-sse--server nil
  "The `ws-start' server object, or nil when not running.")

(defvar omp-ide-mcp-sse--port nil
  "The port the SSE server is actually listening on, or nil.")

(defvar omp-ide-mcp-sse--sessions (make-hash-table :test 'equal)
  "Hash table mapping session-id strings to plists.
Each plist has the shape
\(:process PROC :root DIR-OR-NIL :buffer SESSION-BUFFER-OR-NIL).")

(defvar omp-ide-mcp-sse--session-counter 0
  "Counter used to mint unique session ids.")

(defvar omp-ide-mcp-sse--selection-timer nil
  "Debounce timer for selection tracking, or nil.")

(defvar omp-ide-mcp-sse--last-state nil
  "Identity of the last selection state that was flushed, or nil.")

(defvar omp-ide-mcp-sse--last-payload nil
  "The last `selection_changed' payload alist that was sent, or nil.")

(defvar omp-ide-mcp-sse--last-file nil
  "Absolute file name the last selection payload was computed from, or nil.")

(defvar-local omp-ide-mcp-sse--agent-state-owner nil
  "SSE session id whose `session_state_changed' report set this agent state.
Only that session may clear the state when it disconnects.  OMP closes the
old transport without waiting when it reconnects, so an old GET sentinel
can run after the replacement session already reported.")

;;; Frame + write primitives

(defun omp-ide-mcp-sse--frame (event data)
  "Format an SSE frame for EVENT and DATA.
EVENT may be nil to omit the `event:' line.  DATA must not contain a
newline."
  (if event
      (format "event: %s\ndata: %s\n\n" event data)
    (format "data: %s\n\n" data)))

(defun omp-ide-mcp-sse--write (proc string)
  "Send STRING to PROC if PROC is still a live process.
The web-server listener is created with `:coding \\='no-conversion', so
STRING is explicitly encoded as UTF-8 before sending.  A peer that
closed between the check and the send is dropped silently: a signal
here reaches web-server's error path, which writes a 500 to the same
dead socket and lands in the debugger from a process filter."
  (when (process-live-p proc)
    (condition-case err
        (process-send-string proc (encode-coding-string string 'utf-8))
      (error (omp-ide-debug "SSE peer %s gone during write: %S" proc err)))))

(defun omp-ide-mcp-sse--respond (proc code &rest headers)
  "Send a CODE response with HEADERS to PROC, ignoring a peer that left.
MCP clients close a POST as soon as they have sent it, so the answer
often meets a dead socket."
  (when (process-live-p proc)
    (condition-case err
        (apply #'ws-response-header proc code headers)
      (error (omp-ide-debug "SSE peer %s gone before %d: %S" proc code err)))))

(defun omp-ide-mcp-sse--send (session-id message)
  "Encode MESSAGE as JSON and write it to the SSE stream for SESSION-ID.
No-op, with a debug log, when the session is unknown or its process
has died."
  (let ((session (gethash session-id omp-ide-mcp-sse--sessions)))
    (if (and session (process-live-p (plist-get session :process)))
        (let* ((json-encoding-pretty-print nil)
               (json (json-encode message)))
          (omp-ide-mcp-sse--write
           (plist-get session :process)
           (omp-ide-mcp-sse--frame nil json)))
      (omp-ide-debug "SSE session %s is gone; dropping message" session-id))))

;;; Lockfile helpers

(defun omp-ide-mcp-sse--lockfile-path ()
  "Return this Emacs' own SSE lockfile path."
  (format "%semacs-%d.json" omp-ide-mcp-sse-lockfile-directory (emacs-pid)))

(defun omp-ide-mcp-sse--lockfile-content (port)
  "Return the lockfile content alist for PORT."
  `((pid . ,(emacs-pid))
    (ideName . "Emacs")
    (transport . "sse")
    (url . ,(format "http://127.0.0.1:%d/sse" port))))

(defun omp-ide-mcp-sse--write-lockfile (port)
  "Write this Emacs' lockfile advertising PORT."
  (make-directory omp-ide-mcp-sse-lockfile-directory t)
  (with-temp-file (omp-ide-mcp-sse--lockfile-path)
    (insert (json-encode (omp-ide-mcp-sse--lockfile-content port)))))

(defun omp-ide-mcp-sse--remove-lockfile ()
  "Remove this Emacs' SSE lockfile, if present."
  (let ((path (omp-ide-mcp-sse--lockfile-path)))
    (if (file-exists-p path)
        (progn
          (delete-file path)
          (omp-ide-debug "SSE lockfile deleted: %s" path))
      (omp-ide-debug "SSE lockfile not found: %s" path))))

(defun omp-ide-mcp-sse--sweep-stale-lockfiles ()
  "Delete `emacs-*.json' lockfiles in the omp IDE directory left by dead Emacsen.
Only files matching the `emacs-' prefix this module owns are ever
touched; other IDEs' lockfiles in the same directory are left alone.
A lockfile that cannot be read or parsed is treated as stale too."
  (let ((dir omp-ide-mcp-sse-lockfile-directory))
    (when (file-directory-p dir)
      (dolist (file (directory-files dir t "\\`emacs-.*\\.json\\'"))
        (condition-case err
            (let* ((content (with-temp-buffer
                              (insert-file-contents file)
                              (json-parse-string (buffer-string) :object-type 'alist)))
                   (pid (alist-get 'pid content)))
              (unless (and pid
                           (or (eql pid (emacs-pid))
                               (memq pid (list-system-processes))))
                (delete-file file)
                (omp-ide-debug "Swept stale SSE lockfile: %s" file)))
          (error
           (omp-ide-debug "Swept unreadable SSE lockfile %s: %s" file err)
           (ignore-errors (delete-file file))))))))

;;; Session containment

(defun omp-ide-mcp-sse--session-wants-file-p (session file)
  "Return non-nil when SESSION's root should receive selections from FILE.
A nil root means unfiltered (fail open)."
  (let ((root (plist-get session :root)))
    (or (null root)
        (string-prefix-p (expand-file-name root) (expand-file-name file)))))

;;; JSON-RPC dispatch

(defun omp-ide-mcp-sse--initialize-result ()
  "Return the `initialize' result alist.
The empty `capabilities' object suppresses omp's `tools/list',
`resources/list', and `prompts/list' calls."
  `((protocolVersion . ,omp-ide-mcp-version)
    (capabilities . ,(make-hash-table :test 'equal))
    (serverInfo . ((name . "omp-ide-emacs") (version . "0.1.0")))))

(defun omp-ide-mcp-sse--apply-roots (session-id result)
  "Apply the `roots/list' RESULT to SESSION-ID's stored root.
Leaves the root nil (fail open) when RESULT is missing, empty, or
malformed.  Then replays the cached selection to this session alone,
so a region selected before the client connected is not lost."
  (let* ((roots (alist-get 'roots result))
         (first-root (and (vectorp roots) (> (length roots) 0) (aref roots 0)))
         (uri (and first-root (alist-get 'uri first-root)))
         (root (and uri
                    (string-prefix-p "file://" uri)
                    (let ((path (substring uri (length "file://"))))
                      (file-name-as-directory
                       (expand-file-name
                        (decode-coding-string (url-unhex-string path) 'utf-8)))))))
    (let ((session (gethash session-id omp-ide-mcp-sse--sessions)))
      (when session
        (puthash session-id (plist-put session :root root) omp-ide-mcp-sse--sessions)))
    (when (and omp-ide-mcp-sse--last-payload
               omp-ide-mcp-sse--last-file
               (omp-ide-mcp-sse--session-wants-file-p
                (list :root root) omp-ide-mcp-sse--last-file))
      (omp-ide-mcp-sse--send
       session-id
       `((jsonrpc . "2.0")
         (method . "selection_changed")
         (params . ,omp-ide-mcp-sse--last-payload))))))

(defconst omp-ide-mcp-sse--agent-states
  '("idle" "working" "needs-input" "done" "failed")
  "Agent state strings accepted from `session_state_changed'.")

(defun omp-ide-mcp-sse--apply-session-state (session-id params)
  "Store the agent state in PARAMS on the session buffer reported by SESSION-ID.
PARAMS also carries the agent's working directory, which follows a
worktree switch inside a running Agent.  Moving the Session record
relabels its manager row with the new path and branch."
  (let* ((state (alist-get 'state params))
         (zmx-name (alist-get 'zmxSession params))
         (buffer-name (alist-get 'bufferName params))
         (buffer (omp-ide--session-buffer-for-agent
                  (and (stringp zmx-name) zmx-name)
                  (and (stringp buffer-name) buffer-name)))
         (session (gethash session-id omp-ide-mcp-sse--sessions)))
    (cond
     ((not (member state omp-ide-mcp-sse--agent-states))
      (omp-ide-debug "Ignoring unknown agent state: %S" state))
     ((null buffer)
      (omp-ide-debug "No session buffer for agent state: %S" params))
     (t
      (when session
        (puthash session-id (plist-put session :buffer buffer)
                 omp-ide-mcp-sse--sessions))
      (omp-ide-session-relocate buffer (alist-get 'directory params))
      (with-current-buffer buffer
        (setq omp-ide-mcp-sse--agent-state-owner session-id)
        (omp-ide-session-idle-set-agent-state (intern state)))))))

(defun omp-ide-mcp-sse--forget-session (session-id)
  "Drop SESSION-ID and clear the agent state it still owns."
  (let ((buffer (plist-get (gethash session-id omp-ide-mcp-sse--sessions) :buffer)))
    (remhash session-id omp-ide-mcp-sse--sessions)
    (when (and (buffer-live-p buffer)
               (omp-ide-session-buffer-p buffer)
               (equal (buffer-local-value 'omp-ide-mcp-sse--agent-state-owner buffer)
                      session-id))
      (with-current-buffer buffer
        (setq omp-ide-mcp-sse--agent-state-owner nil)
        (omp-ide-session-idle-set-agent-state nil)))))

(defun omp-ide-mcp-sse--dispatch (session-id message)
  "Dispatch a decoded JSON-RPC MESSAGE received for SESSION-ID."
  (let ((method (alist-get 'method message))
        (id (alist-get 'id message)))
    (cond
     ((equal method "initialize")
      (omp-ide-mcp-sse--send
       session-id
       `((jsonrpc . "2.0") (id . ,id) (result . ,(omp-ide-mcp-sse--initialize-result)))))
     ((equal method "notifications/initialized")
      (omp-ide-mcp-sse--send
       session-id
       `((jsonrpc . "2.0")
         (id . ,(format "emacs-roots-%s" session-id))
         (method . "roots/list")
         (params . ,(make-hash-table :test 'equal)))))
     ((equal method "session_state_changed")
      (omp-ide-mcp-sse--apply-session-state session-id (alist-get 'params message)))
     (method
      (if id
          (omp-ide-mcp-sse--send
           session-id
           `((jsonrpc . "2.0")
             (id . ,id)
             (error . ((code . -32601) (message . ,(format "Method not found: %s" method))))))
        (omp-ide-debug "Ignoring notification with unknown method: %s" method)))
     ((and (stringp id) (string-prefix-p "emacs-roots-" id))
      (omp-ide-mcp-sse--apply-roots session-id (alist-get 'result message)))
     (t
      (omp-ide-debug "Ignoring unrecognized SSE message: %S" message)))))

;;; Selection tracking

(defun omp-ide-mcp-sse--broadcast-selection ()
  "Send the cached selection payload to every session whose root wants it."
  (when (and omp-ide-mcp-sse--last-payload omp-ide-mcp-sse--last-file)
    (maphash
     (lambda (session-id session)
       (when (omp-ide-mcp-sse--session-wants-file-p session omp-ide-mcp-sse--last-file)
         (omp-ide-mcp-sse--send
          session-id
          `((jsonrpc . "2.0")
            (method . "selection_changed")
            (params . ,omp-ide-mcp-sse--last-payload)))))
     omp-ide-mcp-sse--sessions)))

(defun omp-ide-mcp-sse--flush-selection (buffer)
  "Compute and, if changed, broadcast the current selection state in BUFFER."
  (setq omp-ide-mcp-sse--selection-timer nil)
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (buffer-file-name)
        (let* ((start-end
                (cond
                 ((and (fboundp 'evil-visual-state-p)
                       (evil-visual-state-p)
                       (memq (evil-visual-type) '(line screen-line)))
                  (let ((range (evil-contract-range (evil-visual-range))))
                    (list (nth 0 range) (nth 1 range))))
                 ((use-region-p)
                  (list (region-beginning) (region-end)))
                 (t (list (point) (point)))))
               (state (list (buffer-file-name) (point) (nth 0 start-end) (nth 1 start-end))))
          (unless (equal state omp-ide-mcp-sse--last-state)
            (setq omp-ide-mcp-sse--last-state state
                  omp-ide-mcp-sse--last-file (buffer-file-name)
                  omp-ide-mcp-sse--last-payload
                  (omp-ide-mcp--get-current-selection-in-buffer nil))
            (omp-ide-mcp-sse--broadcast-selection)))))))

(defun omp-ide-mcp-sse--track-selection ()
  "`post-command-hook' entry that debounces a selection flush.
Deliberately not gated on there being connected sessions: the cache
must stay current so a client that connects later gets a fresh reply,
and so the user can move point into a non-file buffer (e.g. the omp
terminal) without losing the last real selection."
  (when (buffer-file-name)
    (when omp-ide-mcp-sse--selection-timer
      (cancel-timer omp-ide-mcp-sse--selection-timer))
    (setq omp-ide-mcp-sse--selection-timer
          (run-with-timer omp-ide-mcp-selection-delay nil
                          #'omp-ide-mcp-sse--flush-selection (current-buffer)))))

;;; Request handlers

(defun omp-ide-mcp-sse--handle-get (request)
  "Handle a GET /sse REQUEST, keeping the connection open as an SSE stream."
  (let ((process (ws-process request)))
    (let ((session-id (format "%d-%d" (emacs-pid) (cl-incf omp-ide-mcp-sse--session-counter))))
      (omp-ide-mcp-sse--respond process 200
                                '("Content-Type" . "text/event-stream")
                                '("Cache-Control" . "no-cache"))
      (puthash session-id (list :process process :root nil) omp-ide-mcp-sse--sessions)
      (omp-ide-mcp-sse--write
       process
       (omp-ide-mcp-sse--frame "endpoint" (format "/messages/%s" session-id)))
      (set-process-sentinel
       process
       (lambda (proc _event)
         (unless (process-live-p proc)
           (omp-ide-mcp-sse--forget-session session-id)
           (let ((server (plist-get (process-plist proc) :server)))
             (when server
               (setf (ws-requests server)
                     (cl-remove-if (lambda (r) (eq proc (ws-process r))) (ws-requests server))))))))
      (throw 'close-connection :keep-alive))))

(defun omp-ide-mcp-sse--handle-post (request)
  "Handle a POST /messages/SESSION-ID REQUEST carrying a JSON-RPC message."
  (let ((process (ws-process request)))
    (let* ((headers (ws-headers request))
           (body (ws-body request))
           (url (cdr (assoc :POST headers)))
           (session-id (and url
                            (string-match "^/messages/\\([^/]+\\)" url)
                            (match-string 1 url))))
      (if (or (null session-id) (not (gethash session-id omp-ide-mcp-sse--sessions)))
          (omp-ide-mcp-sse--respond process 404 '("Content-Length" . "0"))
        (condition-case err
            (let ((message (json-parse-string body :object-type 'alist)))
              (omp-ide-mcp-sse--dispatch session-id message)
              (omp-ide-mcp-sse--respond process 202 '("Content-Length" . "0")))
          (error
           (omp-ide-debug "SSE POST body failed to parse: %s (%S)" body err)
           (omp-ide-mcp-sse--respond process 400 '("Content-Length" . "0"))))))))

;;; Lifecycle

;;;###autoload
(defun omp-ide-mcp-sse-ensure-server ()
  "Ensure the SSE server is running and return its port, or nil on failure."
  (interactive)
  (if (and omp-ide-mcp-sse--server
           (process-live-p (ws-process omp-ide-mcp-sse--server)))
      omp-ide-mcp-sse--port
    (condition-case err
        (progn
          (require 'web-server)
          (unless (featurep 'web-server)
            (error "The web-server package is required for omp selection sync. Please install it with: M-x package-install RET web-server RET"))
          (omp-ide-mcp-sse--sweep-stale-lockfiles)
          (let* ((server (ws-start
                          `(((:GET . "^/sse$") . ,#'omp-ide-mcp-sse--handle-get)
                            ((:POST . "^/messages/") . ,#'omp-ide-mcp-sse--handle-post))
                          0
                          nil
                          :host "127.0.0.1"))
                 (port (process-contact (ws-process server) :service)))
            (setq omp-ide-mcp-sse--server server
                  omp-ide-mcp-sse--port port)
            (omp-ide-mcp-sse--write-lockfile port)
            (add-hook 'post-command-hook #'omp-ide-mcp-sse--track-selection)
            (omp-ide-debug "SSE server started on port %d" port)
            port))
      (error
       (omp-ide-debug "Failed to start SSE server: %s" (error-message-string err))
       (message "Warning: Failed to start omp selection-sync SSE server: %s" (error-message-string err))
       nil))))

;;;###autoload
(defun omp-ide-mcp-sse-stop ()
  "Stop the SSE server and clean up all of its state."
  (interactive)
  (omp-ide-mcp-sse--remove-lockfile)
  (dolist (session-id (hash-table-keys omp-ide-mcp-sse--sessions))
    (omp-ide-mcp-sse--forget-session session-id))
  (when omp-ide-mcp-sse--selection-timer
    (cancel-timer omp-ide-mcp-sse--selection-timer)
    (setq omp-ide-mcp-sse--selection-timer nil))
  (remove-hook 'post-command-hook #'omp-ide-mcp-sse--track-selection)
  (when omp-ide-mcp-sse--server
    (ws-stop omp-ide-mcp-sse--server)
    (setq omp-ide-mcp-sse--server nil
          omp-ide-mcp-sse--port nil
          omp-ide-mcp-sse--last-state nil
          omp-ide-mcp-sse--last-payload nil
          omp-ide-mcp-sse--last-file nil)))

(add-hook 'kill-emacs-hook #'omp-ide-mcp-sse-stop)

(provide 'omp-ide-mcp-sse-server)

;;; omp-ide-mcp-sse-server.el ends here
