;;; omp-ade-intake.el --- Pull Launches from a Session Intake -*- lexical-binding: t; -*-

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

;; Optional pull path for Sessions that a Session Intake launched.
;; `omp-ade-intake-mode' opens the Intake event stream, then
;; reads the running Launches once, and calls
;; `omp-ade-adopt-session' for each running Launch that names
;; a host for this Emacs.  Both requests run the outside program
;; `curl', which reads the bearer token on stdin, so no process
;; argument holds the token.  A lost stream reconnects after 1, 2, 4
;; ... up to 60 seconds, and each reconnect reads the list again.
;;
;; `omp-ade-master' starts or shows the Master Session through
;; the Intake.  `omp-ade-intake-confirm' answers a Launch that
;; the Intake holds until the user confirms it.

;;; Code:

(require 'subr-x)
(require 'url-parse)
(require 'url-util)

(declare-function omp-ade-adopt-session "omp-ade" (host name))
(declare-function omp-ade--live-session-for-target "omp-ade" (host zmx-name))
(declare-function omp-ade-session-id "omp-ade" (session))
(declare-function omp-ade-manager-switch-to-session "omp-ade-manager"
                  (session-key &optional keep-manager-focus scope))

(defvar omp-ade--master-open-pending)
(defvar omp-ade--pending-adoptions)
(defvar omp-ade--adopted-sessions)

(defgroup omp-ade-intake nil
  "Pull Sessions that a Session Intake launched."
  :group 'omp-ade
  :prefix "omp-ade-intake-")

(defcustom omp-ade-intake-url nil
  "Base URL of the Session Intake, for example \"http://127.0.0.1:7311\".
When nil, pull is off and Emacs never contacts the Intake."
  :type '(choice (const :tag "Off" nil) string))

(defcustom omp-ade-intake-token-file "~/.config/oa-intake/token"
  "File that holds the Intake bearer token.  Emacs reads it at each connect."
  :type 'file)

(defcustom omp-ade-intake-client (system-name)
  "The `[[emacs]]' name that the Intake knows this Emacs by."
  :type 'string)

(defcustom omp-ade-intake-command nil
  "Program and arguments that start the Intake on this machine, or nil.
Emacs runs them in the home directory, for example
  (\"/path/to/bun\" \"run\" \"/path/to/oa-intake/src/main.ts\").
When nil, Emacs never starts the Intake."
  :type '(choice (const :tag "Off" nil) (repeat string)))

(defvar omp-ade-intake-mode)

(defvar omp-ade-intake--processes nil
  "The live curl processes of `omp-ade-intake-mode'.")

(defvar omp-ade-intake--timer nil
  "The timer that reconnects the event stream.")

(defvar omp-ade-intake--retry-delay 1
  "Seconds before the next reconnect of the event stream.")

(defvar omp-ade-intake--partial ""
  "Stream text after the last complete event.")

(defun omp-ade-intake--config-string (text)
  "Return TEXT as a quoted value for a curl configuration line."
  (concat "\""
          (replace-regexp-in-string
           "[\"\\\n\r\t]"
           (lambda (char)
             (pcase char
               ("\n" "\\n")
               ("\r" "\\r")
               ("\t" "\\t")
               (_ (concat "\\" char))))
           text t t)
          "\""))

(defun omp-ade-intake--curl (path callback &optional filter method body)
  "Run curl on PATH under `omp-ade-intake-url' and return the process.
FILTER, when non-nil, gets each output chunk as a process filter.
Without METHOD, call CALLBACK when curl ends with the collected output,
or with nil when curl failed.  With FILTER, the collected output is
empty.
With METHOD, such as \"GET\" or \"POST\", send BODY, when non-nil, as
JSON, and call CALLBACK with (STATUS TEXT), the HTTP status number and
the answer text, or with nil when curl cannot connect.
The token, the method, and the body go to curl on stdin, never in a
process argument."
  (let* ((token (with-temp-buffer
                  (insert-file-contents omp-ade-intake-token-file)
                  (string-trim (buffer-string))))
         (chunks nil)
         (process
          (make-process
           :name "omp-ade-intake"
           :command (if method
                        '("curl" "-s" "--config" "-")
                      '("curl" "-sN" "--fail" "--config" "-"))
           :connection-type 'pipe
           :coding 'utf-8
           :noquery t
           :filter (or filter (lambda (_process chunk) (push chunk chunks)))
           :sentinel
           (lambda (process event)
             (unless (process-live-p process)
               (setq omp-ade-intake--processes
                     (delq process omp-ade-intake--processes))
               ;; With --fail, curl exits 22 on an HTTP error status: a bad
               ;; token or a client name with no `[[emacs]]' entry.
               (when (string-match-p "exited abnormally with code 22" event)
                 (message "Intake refused %s: check `omp-ade-intake-client' and `omp-ade-intake-token-file'"
                          path))
               (let ((output (and (equal event "finished\n")
                                  (apply #'concat (nreverse chunks)))))
                 (funcall callback
                          (if (and method output)
                              (omp-ade-intake--status-reply output)
                            output))))))))
    (push process omp-ade-intake--processes)
    (process-send-string
     process
     (mapconcat
      (lambda (line)
        (format "%s = %s\n" (car line) (omp-ade-intake--config-string (cdr line))))
      `(("header" . ,(concat "Authorization: Bearer " token))
        ("url" . ,(concat (string-remove-suffix "/" omp-ade-intake-url) path))
        ,@(when method
            `(("request" . ,method)
              ("write-out" . "\n%{http_code}")))
        ,@(when body
            `(("header" . "Content-Type: application/json")
              ("data-binary" . ,body))))
      ""))
    (process-send-eof process)
    process))

(defun omp-ade-intake--status-reply (output)
  "Return (STATUS TEXT) from OUTPUT, an answer text that ends with its status.
Return nil when OUTPUT has no status line."
  (when (string-match "\n\\([0-9]+\\)\\'" output)
    (list (string-to-number (match-string 1 output))
          (substring output 0 (match-beginning 0)))))

(defun omp-ade-intake--adopt (launch)
  "Adopt LAUNCH, a parsed Launch alist, when it is running and names a host."
  (when-let* (((equal (alist-get 'state launch) "running"))
              (host (assq 'emacs_host launch)))
    (omp-ade-adopt-session (unless (eq (cdr host) :null) (cdr host))
                           (alist-get 'name launch))))

(defun omp-ade-intake--parse (text)
  "Return TEXT parsed as a JSON object alist, or nil when it is not JSON."
  (condition-case nil
      (json-parse-string text :object-type 'alist)
    (json-error nil)))

(defun omp-ade-intake--event (block)
  "Handle BLOCK, the text of one stream event without its blank line."
  (let (event data)
    (dolist (line (split-string block "\n"))
      (cond ((string-prefix-p "event:" line)
             (setq event (string-trim (substring line 6))))
            ((string-prefix-p "data:" line)
             (setq data (concat data (string-trim-left (substring line 5)))))))
    (when-let* (((equal event "launch"))
                (data)
                (launch (omp-ade-intake--parse data)))
      (if (equal (alist-get 'state launch) "held")
          (message "Launch %s for %s waits: M-x omp-ade-intake-confirm"
                   (alist-get 'id launch) (omp-ade-intake--place launch))
        (omp-ade-intake--adopt launch)))))

(defun omp-ade-intake--place (launch)
  "Return \"PROJECT@HOST\" for LAUNCH."
  (format "%s@%s" (alist-get 'project launch) (alist-get 'host launch)))

(defun omp-ade-intake--filter (_process chunk)
  "Add CHUNK to the stream text and handle each complete event."
  (setq omp-ade-intake--partial (concat omp-ade-intake--partial chunk))
  (while (string-match "\n\n" omp-ade-intake--partial)
    (let ((block (substring omp-ade-intake--partial 0 (match-beginning 0))))
      (setq omp-ade-intake--partial
            (substring omp-ade-intake--partial (match-end 0))
            omp-ade-intake--retry-delay 1)
      (omp-ade-intake--event block))))

(defun omp-ade-intake--catch-up (output)
  "Adopt each running Launch in OUTPUT, a `GET /v1/launches' body."
  (when-let* ((omp-ade-intake-mode)
              (output)
              (body (omp-ade-intake--parse output)))
    (mapc #'omp-ade-intake--adopt (alist-get 'launches body))))

(defun omp-ade-intake--stream-ended (_output)
  "Reconnect after the current delay, then double the delay up to 60."
  (when omp-ade-intake-mode
    (setq omp-ade-intake--timer
          (run-at-time omp-ade-intake--retry-delay nil
                       #'omp-ade-intake--connect)
          omp-ade-intake--retry-delay
          (min 60 (* 2 omp-ade-intake--retry-delay)))))

(defun omp-ade-intake--connect ()
  "Open the event stream, then read the running Launches once."
  (setq omp-ade-intake--timer nil
        omp-ade-intake--partial "")
  (let ((client (url-hexify-string omp-ade-intake-client)))
    (condition-case err
        (progn
          (omp-ade-intake--curl (concat "/v1/events?client=" client)
                                #'omp-ade-intake--stream-ended
                                #'omp-ade-intake--filter)
          (omp-ade-intake--curl
           (concat "/v1/launches?state=running&client=" client)
           #'omp-ade-intake--catch-up))
      (error
       (message "Intake connect failed: %s" (error-message-string err))
       (omp-ade-intake--stream-ended nil)))))

(defun omp-ade-intake--stop ()
  "Delete the curl processes and cancel the reconnect timer."
  (when omp-ade-intake--timer
    (cancel-timer omp-ade-intake--timer)
    (setq omp-ade-intake--timer nil))
  (dolist (process omp-ade-intake--processes)
    (set-process-sentinel process #'ignore)
    (delete-process process))
  (setq omp-ade-intake--processes nil))

;;;###autoload
(define-minor-mode omp-ade-intake-mode
  "Adopt the Sessions that a Session Intake launches for this Emacs.
The mode follows the Intake at `omp-ade-intake-url' with
`curl' and calls `omp-ade-adopt-session' for each running
Launch."
  :global t
  :group 'omp-ade-intake
  (omp-ade-intake--stop)
  (when omp-ade-intake-mode
    (unless (and omp-ade-intake-url (executable-find "curl"))
      (setq omp-ade-intake-mode nil)
      (user-error (if omp-ade-intake-url
                      "Intake pull needs `curl'"
                    "Set `omp-ade-intake-url' to turn on Intake pull")))
    (require 'omp-ade)
    (setq omp-ade-intake--retry-delay 1)
    (when (and omp-ade-intake-command
               (omp-ade-intake--loopback-p omp-ade-intake-url))
      (omp-ade-intake--start t))
    (omp-ade-intake--connect)))

(defun omp-ade-intake--check ()
  "Signal a `user-error' unless the URL, curl, and the token file are ready."
  (unless omp-ade-intake-url
    (user-error "Set `omp-ade-intake-url' to use the Intake"))
  (unless (executable-find "curl")
    (user-error "The Intake commands need `curl'"))
  (unless (file-readable-p omp-ade-intake-token-file)
    (user-error "Cannot read %s: check `omp-ade-intake-token-file'"
                omp-ade-intake-token-file)))

(defun omp-ade-intake--answer (reply)
  "Return the parsed body of REPLY, a (STATUS TEXT) list, for a 2xx STATUS.
For nil, the result of a failed connection, or for another STATUS, show
one message and return nil."
  (pcase reply
    ('nil
     (message "Intake at %s is not reachable" omp-ade-intake-url)
     nil)
    (`(,status ,text)
     (let ((body (omp-ade-intake--parse text)))
       (if (and (<= 200 status 299) (consp body))
           body
         (let ((error-text (and (consp body) (alist-get 'error body))))
           (message "Intake at %s answered HTTP %d%s" omp-ade-intake-url status
                    (if (stringp error-text) (concat ": " error-text) "")))
         nil)))))

(defun omp-ade-intake--client-query ()
  "Return the `client' query for `omp-ade-intake-client'."
  (concat "client=" (url-hexify-string omp-ade-intake-client)))

;;;###autoload
(defun omp-ade-master ()
  "Start the Master Session through the Intake, or show it when it runs.
The Intake configuration names the master directory, prompt, and
command.  Emacs asks the Intake once, then checks the Launch every
second for up to 45 seconds, and shows the Session when it runs."
  (interactive)
  (omp-ade-intake--check)
  (require 'omp-ade)
  (omp-ade-intake--curl
   (concat "/v1/master?" (omp-ade-intake--client-query))
   (lambda (reply) (omp-ade-intake--master-reply reply 0))
   nil "POST"))

(defun omp-ade-intake--master-reply (reply polls)
  "Handle REPLY, the answer about the master Launch after POLLS checks.
Show a running master.  Check a queued or starting master again after
one second, up to 45 checks."
  (when-let* ((launch (omp-ade-intake--answer reply)))
    (let ((state (alist-get 'state launch))
          (reason (alist-get 'reason launch)))
      (cond
       ((equal state "running")
        (omp-ade-intake--master-show launch))
       ((and (member state '("queued" "starting")) (< polls 45))
        (run-at-time
         1 nil
         (lambda ()
           (omp-ade-intake--curl
            (format "/v1/launches/%s?%s" (url-hexify-string (alist-get 'id launch))
                    (omp-ade-intake--client-query))
            (lambda (reply) (omp-ade-intake--master-reply reply (1+ polls)))
            nil "GET"))))
       (t
        (setq omp-ade--master-open-pending nil)
        (message "Master Session state: %s%s%s" state
                 (if (member state '("queued" "starting")) " after 45 seconds" "")
                 (if (stringp reason) (concat ": " reason) "")))))))

(defun omp-ade-intake--master-show (launch)
  "Show the running master LAUNCH, and attach it first when needed."
  (if-let* ((host (assq 'emacs_host launch)))
      (let* ((pair (cons (unless (eq (cdr host) :null) (cdr host))
                         (alist-get 'name launch)))
             (live (omp-ade--live-session-for-target (car pair) (cdr pair))))
        ;; The switch rule shows the Session when its attach ends.
        (setq omp-ade--master-open-pending pair)
        (cond
         (live
          (setq omp-ade--master-open-pending nil)
          (omp-ade-manager-switch-to-session (omp-ade-session-id live)))
         ;; The push or the pull of the Intake attaches it now.
         ((member pair omp-ade--pending-adoptions))
         (t
          ;; Attach again a master that the user disconnected.
          (setq omp-ade--adopted-sessions
                (delete pair omp-ade--adopted-sessions))
          (unless (eq (omp-ade-intake--adopt launch) 'adopting)
            (setq omp-ade--master-open-pending nil)))))
    (message "No `[[emacs]]' target in the Intake config maps host %s of the Master Session"
             (alist-get 'host launch))))

;;;###autoload
(defun omp-ade-intake-confirm ()
  "Confirm or decline a Launch that waits for the user.
The Intake holds a Launch of the Master Session when its `[master]'
table sets `confirm'.  Choose a held Launch, read its prompt, and
answer yes to start it or no to refuse it."
  (interactive)
  (omp-ade-intake--check)
  (omp-ade-intake--curl "/v1/launches?state=held"
                        #'omp-ade-intake--confirm-list nil "GET"))

(defun omp-ade-intake--confirm-list (reply)
  "Ask about one held Launch from REPLY, the answer to the held list."
  (when-let* ((body (omp-ade-intake--answer reply)))
    (let* ((choices (mapcar (lambda (launch)
                              (cons (format "%s %s" (alist-get 'id launch)
                                            (omp-ade-intake--place launch))
                                    launch))
                            (alist-get 'launches body)))
           (launch (if (cdr choices)
                       (cdr (assoc (completing-read "Held Launch: " choices nil t)
                                   choices))
                     (cdar choices))))
      (if (not launch)
          (message "No Launch waits for confirmation")
        (let ((id (alist-get 'id launch)))
          (omp-ade-intake--curl
           (format "/v1/launches/%s/%s" (url-hexify-string id)
                   (if (yes-or-no-p
                        (format "Start Launch %s for %s with this prompt?\n%s\n"
                                id (omp-ade-intake--place launch)
                                (alist-get 'prompt launch)))
                       "confirm"
                     "decline"))
           (lambda (reply)
             (when-let* ((answer (omp-ade-intake--answer reply)))
               (message "Launch %s is %s" id (alist-get 'state answer))))
           nil "POST"))))))

;;; The Intake process

(defconst omp-ade-intake--buffer "*omp-ade-intake*"
  "The output buffer of the Intake that this Emacs started.")

(defvar omp-ade-intake--managed nil
  "The Intake process that this Emacs started, or nil.")

(defvar omp-ade-intake--stopping nil
  "Non-nil while `omp-ade-intake-stop' ends the managed Intake.")

(defvar omp-ade-intake--wait-timer nil
  "The timer of the next start-wait step.")

(defun omp-ade-intake--loopback-p (url)
  "Return non-nil when the host of URL is this machine."
  (when-let* ((host (url-host (url-generic-parse-url url))))
    (or (member host '("localhost" "[::1]"))
        (string-match-p "\\`127\\.[0-9]+\\.[0-9]+\\.[0-9]+\\'" host))))

(defun omp-ade-intake--answers (callback)
  "Call CALLBACK with t when the Intake URL accepts a connection, else nil.
The check does not block and needs no token."
  (let* ((url (url-generic-parse-url omp-ade-intake-url))
         (called nil)
         (done (lambda (process answers)
                 (unless called
                   (setq called t)
                   (when process (delete-process process))
                   (funcall callback answers)))))
    (condition-case nil
        (make-network-process
         :name "omp-ade-intake-check"
         :host (string-trim (url-host url) "\\[" "\\]")
         :service (url-port url)
         :nowait t
         :noquery t
         :sentinel (lambda (process event)
                     (funcall done process (equal event "open\n"))))
      (error (funcall done nil nil)))))

(defun omp-ade-intake--start (quiet)
  "Start the Intake unless the managed Intake runs or an Intake answers.
With QUIET, show no message for those two cases."
  (let ((runs (lambda ()
                (when (process-live-p omp-ade-intake--managed)
                  (unless quiet
                    (message "The Intake that Emacs started already runs"))
                  t))))
    (unless (funcall runs)
      (omp-ade-intake--answers
       (lambda (answers)
         ;; Check again: another start step can have started it meanwhile.
         (cond
          ((funcall runs))
          (answers
           (unless quiet
             (message "An Intake already answers at %s; Emacs starts no second one"
                      omp-ade-intake-url)))
          (t (omp-ade-intake--spawn))))))))

(defun omp-ade-intake--spawn ()
  "Run `omp-ade-intake-command' in the home directory, then wait."
  (let ((buffer (get-buffer-create omp-ade-intake--buffer))
        (default-directory (expand-file-name "~/")))
    (with-current-buffer buffer
      (erase-buffer)
      (setq mode-line-process '(":%s")))
    (condition-case err
        (progn
          (setq omp-ade-intake--managed
                (make-process :name "oa-intake"
                              :buffer buffer
                              :command omp-ade-intake-command
                              :connection-type 'pipe
                              :coding 'utf-8
                              :noquery t
                              :sentinel #'omp-ade-intake--sentinel))
          (omp-ade-intake--wait omp-ade-intake--managed 1))
      (error (message "Intake start failed: %s" (error-message-string err))))))

(defun omp-ade-intake--wait (process checks)
  "Check after 0.5 seconds whether the Intake of PROCESS answers.
CHECKS counts the checks, up to 20.  A step for a PROCESS that is no
longer the managed Intake does nothing."
  (setq omp-ade-intake--wait-timer
        (run-at-time
         0.5 nil
         (lambda ()
           (when (eq process omp-ade-intake--managed)
             (omp-ade-intake--answers
              (lambda (answers)
                (when (eq process omp-ade-intake--managed)
                  (cond
                   (answers
                    (message "Intake answers at %s" omp-ade-intake-url))
                   ((< checks 20)
                    (omp-ade-intake--wait process (1+ checks)))
                   (t
                    (message "Intake started but does not answer yet; see %s"
                             omp-ade-intake--buffer)))))))))))

(defun omp-ade-intake--cancel-wait ()
  "Cancel the next start-wait step."
  (when omp-ade-intake--wait-timer
    (cancel-timer omp-ade-intake--wait-timer)
    (setq omp-ade-intake--wait-timer nil)))

(defun omp-ade-intake--error-line (text)
  "Return the last line of TEXT that starts with \"error:\".
Without one, return the last non-blank line, or \"\"."
  (let (error-line last-line)
    (dolist (line (split-string text "\n"))
      (setq line (string-trim line))
      (unless (string-empty-p line)
        (setq last-line line)
        (when (string-prefix-p "error:" line)
          (setq error-line line))))
    (or error-line last-line "")))

(defun omp-ade-intake--sentinel (process event)
  "Forget the managed PROCESS when it ends, and report an unasked end.
EVENT is the process event text, which holds the exit code."
  (when (and (not (process-live-p process))
             (eq process omp-ade-intake--managed))
    (setq omp-ade-intake--managed nil)
    (omp-ade-intake--cancel-wait)
    (unless omp-ade-intake--stopping
      (message "Intake ended (%s): %s"
               (cond ((string-match "exited abnormally with code \\([0-9]+\\)" event)
                      (concat "exit " (match-string 1 event)))
                     ((string-prefix-p "finished" event) "exit 0")
                     (t (string-trim event)))
               (omp-ade-intake--error-line
                (if-let* ((buffer (get-buffer omp-ade-intake--buffer)))
                    (with-current-buffer buffer (buffer-string))
                  ""))))))

(defun omp-ade-intake--end (process)
  "Send SIGTERM to PROCESS, then SIGKILL after about 5 seconds, and wait.
The wait counts steps, not clock time."
  (setq omp-ade-intake--stopping t)
  (unwind-protect
      (let ((steps 0))
        (signal-process process 'SIGTERM)
        (while (and (process-live-p process) (< steps 50))
          (accept-process-output process 0.1)
          (setq steps (1+ steps)))
        (when (process-live-p process)
          (signal-process process 'SIGKILL)
          (while (process-live-p process)
            (accept-process-output process 0.1))))
    (omp-ade-intake--cancel-wait)
    (setq omp-ade-intake--managed nil
          omp-ade-intake--stopping nil)))

;;;###autoload
(defun omp-ade-intake-start ()
  "Start the Intake with `omp-ade-intake-command'.
Emacs starts nothing when its Intake already runs or when an Intake
answers at `omp-ade-intake-url', and starts it only when that
URL names this machine."
  (interactive)
  (unless omp-ade-intake-command
    (user-error "Set `omp-ade-intake-command' to start the Intake from Emacs"))
  (unless omp-ade-intake-url
    (user-error "Set `omp-ade-intake-url' to use the Intake"))
  (unless (omp-ade-intake--loopback-p omp-ade-intake-url)
    (user-error "Emacs starts the Intake only on this machine; %s is not a loopback address"
                omp-ade-intake-url))
  (omp-ade-intake--start nil))

;;;###autoload
(defun omp-ade-intake-stop ()
  "Stop the Intake that this Emacs started.
Emacs never stops an Intake that it did not start."
  (interactive)
  (if (process-live-p omp-ade-intake--managed)
      (progn
        (omp-ade-intake--end omp-ade-intake--managed)
        (message "Intake stopped"))
    (setq omp-ade-intake--managed nil)
    (if (not omp-ade-intake-url)
        (message "No Intake runs")
      (omp-ade-intake--answers
       (lambda (answers)
         (message (if answers
                      "Emacs did not start the running Intake; stop it where it was started"
                    "No Intake runs")))))))

;;;###autoload
(defun omp-ade-intake-restart ()
  "Stop the Intake that this Emacs started, then start it again."
  (interactive)
  (when (process-live-p omp-ade-intake--managed)
    (omp-ade-intake--end omp-ade-intake--managed))
  (omp-ade-intake-start))

;;;###autoload
(defun omp-ade-intake-log ()
  "Show the output of the Intake that this Emacs started."
  (interactive)
  (if-let* ((buffer (get-buffer omp-ade-intake--buffer)))
      (display-buffer buffer)
    (message "Emacs has not started the Intake")))

(provide 'omp-ade-intake)
;;; omp-ade-intake.el ends here
