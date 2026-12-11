;;; omp-ide-intake.el --- Pull Launches from a Session Intake -*- lexical-binding: t; -*-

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
;; `omp-ide-intake-mode' opens the Intake event stream, then
;; reads the running Launches once, and calls
;; `omp-ide-adopt-session' for each running Launch that names
;; a host for this Emacs.  Both requests run the outside program
;; `curl', which reads the bearer token on stdin, so no process
;; argument holds the token.  A lost stream reconnects after 1, 2, 4
;; ... up to 60 seconds, and each reconnect reads the list again.
;;
;; `omp-ide-master' starts or shows the Master Session through
;; the Intake.  `omp-ide-intake-confirm' answers a Launch that
;; the Intake holds until the user confirms it.

;;; Code:

(require 'subr-x)
(require 'url-parse)
(require 'url-util)

(declare-function omp-ide-adopt-session "omp-ide" (host name))
(declare-function omp-ide--live-session-for-target "omp-ide" (host zmx-name))
(declare-function omp-ide-session-id "omp-ide" (session))
(declare-function omp-ide-manager-switch-to-session "omp-ide-manager"
                  (session-key &optional keep-manager-focus scope))

(defvar omp-ide--master-open-pending)
(defvar omp-ide--pending-adoptions)
(defvar omp-ide--adopted-sessions)

(defgroup omp-ide-intake nil
  "Pull Sessions that a Session Intake launched."
  :group 'omp-ide
  :prefix "omp-ide-intake-")

(defcustom omp-ide-intake-url nil
  "Base URL of the Session Intake, for example \"http://127.0.0.1:7311\".
When nil, pull is off and Emacs never contacts the Intake."
  :type '(choice (const :tag "Off" nil) string))

(defcustom omp-ide-intake-token-file "~/.config/oi-intake/token"
  "File that holds the Intake bearer token.  Emacs reads it at each connect."
  :type 'file)

(defcustom omp-ide-intake-client (system-name)
  "The `[[emacs]]' name that the Intake knows this Emacs by."
  :type 'string)

(defcustom omp-ide-intake-command nil
  "Program and arguments that start the Intake on this machine, or nil.
Emacs runs them in the home directory, for example
  (\"/path/to/bun\" \"run\" \"/path/to/oi-intake/src/main.ts\").
When nil, Emacs never starts the Intake."
  :type '(choice (const :tag "Off" nil) (repeat string)))

(defvar omp-ide-intake-mode)

(defvar omp-ide-intake--processes nil
  "The live curl processes of `omp-ide-intake-mode'.")

(defvar omp-ide-intake--timer nil
  "The timer that reconnects the event stream.")

(defvar omp-ide-intake--retry-delay 1
  "Seconds before the next reconnect of the event stream.")

(defvar omp-ide-intake--partial ""
  "Stream text after the last complete event.")

(defun omp-ide-intake--config-string (text)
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

(defun omp-ide-intake--curl (path callback &optional filter method body)
  "Run curl on PATH under `omp-ide-intake-url' and return the process.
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
                  (insert-file-contents omp-ide-intake-token-file)
                  (string-trim (buffer-string))))
         (chunks nil)
         (process
          (make-process
           :name "omp-ide-intake"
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
               (setq omp-ide-intake--processes
                     (delq process omp-ide-intake--processes))
               ;; With --fail, curl exits 22 on an HTTP error status: a bad
               ;; token or a client name with no `[[emacs]]' entry.
               (when (string-match-p "exited abnormally with code 22" event)
                 (message "Intake refused %s: check `omp-ide-intake-client' and `omp-ide-intake-token-file'"
                          path))
               (let ((output (and (equal event "finished\n")
                                  (apply #'concat (nreverse chunks)))))
                 (funcall callback
                          (if (and method output)
                              (omp-ide-intake--status-reply output)
                            output))))))))
    (push process omp-ide-intake--processes)
    (process-send-string
     process
     (mapconcat
      (lambda (line)
        (format "%s = %s\n" (car line) (omp-ide-intake--config-string (cdr line))))
      `(("header" . ,(concat "Authorization: Bearer " token))
        ("url" . ,(concat (string-remove-suffix "/" omp-ide-intake-url) path))
        ,@(when method
            `(("request" . ,method)
              ("write-out" . "\n%{http_code}")))
        ,@(when body
            `(("header" . "Content-Type: application/json")
              ("data-binary" . ,body))))
      ""))
    (process-send-eof process)
    process))

(defun omp-ide-intake--status-reply (output)
  "Return (STATUS TEXT) from OUTPUT, an answer text that ends with its status.
Return nil when OUTPUT has no status line."
  (when (string-match "\n\\([0-9]+\\)\\'" output)
    (list (string-to-number (match-string 1 output))
          (substring output 0 (match-beginning 0)))))

(defun omp-ide-intake--adopt (launch)
  "Adopt LAUNCH, a parsed Launch alist, when it is running and names a host."
  (when-let* (((equal (alist-get 'state launch) "running"))
              (host (assq 'emacs_host launch)))
    (omp-ide-adopt-session (unless (eq (cdr host) :null) (cdr host))
                           (alist-get 'name launch))))

(defun omp-ide-intake--parse (text)
  "Return TEXT parsed as a JSON object alist, or nil when it is not JSON."
  (condition-case nil
      (json-parse-string text :object-type 'alist)
    (json-error nil)))

(defun omp-ide-intake--event (block)
  "Handle BLOCK, the text of one stream event without its blank line."
  (let (event data)
    (dolist (line (split-string block "\n"))
      (cond ((string-prefix-p "event:" line)
             (setq event (string-trim (substring line 6))))
            ((string-prefix-p "data:" line)
             (setq data (concat data (string-trim-left (substring line 5)))))))
    (when-let* (((equal event "launch"))
                (data)
                (launch (omp-ide-intake--parse data)))
      (if (equal (alist-get 'state launch) "held")
          (message "Launch %s for %s waits: M-x omp-ide-intake-confirm"
                   (alist-get 'id launch) (omp-ide-intake--place launch))
        (omp-ide-intake--adopt launch)))))

(defun omp-ide-intake--place (launch)
  "Return \"PROJECT@HOST\" for LAUNCH."
  (format "%s@%s" (alist-get 'project launch) (alist-get 'host launch)))

(defun omp-ide-intake--filter (_process chunk)
  "Add CHUNK to the stream text and handle each complete event."
  (setq omp-ide-intake--partial (concat omp-ide-intake--partial chunk))
  (while (string-match "\n\n" omp-ide-intake--partial)
    (let ((block (substring omp-ide-intake--partial 0 (match-beginning 0))))
      (setq omp-ide-intake--partial
            (substring omp-ide-intake--partial (match-end 0))
            omp-ide-intake--retry-delay 1)
      (omp-ide-intake--event block))))

(defun omp-ide-intake--catch-up (output)
  "Adopt each running Launch in OUTPUT, a `GET /v1/launches' body."
  (when-let* ((omp-ide-intake-mode)
              (output)
              (body (omp-ide-intake--parse output)))
    (mapc #'omp-ide-intake--adopt (alist-get 'launches body))))

(defun omp-ide-intake--stream-ended (_output)
  "Reconnect after the current delay, then double the delay up to 60."
  (when omp-ide-intake-mode
    (setq omp-ide-intake--timer
          (run-at-time omp-ide-intake--retry-delay nil
                       #'omp-ide-intake--connect)
          omp-ide-intake--retry-delay
          (min 60 (* 2 omp-ide-intake--retry-delay)))))

(defun omp-ide-intake--connect ()
  "Open the event stream, then read the running Launches once."
  (setq omp-ide-intake--timer nil
        omp-ide-intake--partial "")
  (let ((client (url-hexify-string omp-ide-intake-client)))
    (condition-case err
        (progn
          (omp-ide-intake--curl (concat "/v1/events?client=" client)
                                #'omp-ide-intake--stream-ended
                                #'omp-ide-intake--filter)
          (omp-ide-intake--curl
           (concat "/v1/launches?state=running&client=" client)
           #'omp-ide-intake--catch-up))
      (error
       (message "Intake connect failed: %s" (error-message-string err))
       (omp-ide-intake--stream-ended nil)))))

(defun omp-ide-intake--stop ()
  "Delete the curl processes and cancel the reconnect timer."
  (when omp-ide-intake--timer
    (cancel-timer omp-ide-intake--timer)
    (setq omp-ide-intake--timer nil))
  (dolist (process omp-ide-intake--processes)
    (set-process-sentinel process #'ignore)
    (delete-process process))
  (setq omp-ide-intake--processes nil))

;;;###autoload
(define-minor-mode omp-ide-intake-mode
  "Adopt the Sessions that a Session Intake launches for this Emacs.
The mode follows the Intake at `omp-ide-intake-url' with
`curl' and calls `omp-ide-adopt-session' for each running
Launch."
  :global t
  :group 'omp-ide-intake
  (omp-ide-intake--stop)
  (when omp-ide-intake-mode
    (unless (and omp-ide-intake-url (executable-find "curl"))
      (setq omp-ide-intake-mode nil)
      (user-error (if omp-ide-intake-url
                      "Intake pull needs `curl'"
                    "Set `omp-ide-intake-url' to turn on Intake pull")))
    (require 'omp-ide)
    (setq omp-ide-intake--retry-delay 1)
    (when (and omp-ide-intake-command
               (omp-ide-intake--loopback-p omp-ide-intake-url))
      (omp-ide-intake--start t))
    (omp-ide-intake--connect)))

(defun omp-ide-intake--check ()
  "Signal a `user-error' unless the URL, curl, and the token file are ready."
  (unless omp-ide-intake-url
    (user-error "Set `omp-ide-intake-url' to use the Intake"))
  (unless (executable-find "curl")
    (user-error "The Intake commands need `curl'"))
  (unless (file-readable-p omp-ide-intake-token-file)
    (user-error "Cannot read %s: check `omp-ide-intake-token-file'"
                omp-ide-intake-token-file)))

(defun omp-ide-intake--answer (reply)
  "Return the parsed body of REPLY, a (STATUS TEXT) list, for a 2xx STATUS.
For nil, the result of a failed connection, or for another STATUS, show
one message and return nil."
  (pcase reply
    ('nil
     (message "Intake at %s is not reachable" omp-ide-intake-url)
     nil)
    (`(,status ,text)
     (let ((body (omp-ide-intake--parse text)))
       (if (and (<= 200 status 299) (consp body))
           body
         (let ((error-text (and (consp body) (alist-get 'error body))))
           (message "Intake at %s answered HTTP %d%s" omp-ide-intake-url status
                    (if (stringp error-text) (concat ": " error-text) "")))
         nil)))))

(defun omp-ide-intake--client-query ()
  "Return the `client' query for `omp-ide-intake-client'."
  (concat "client=" (url-hexify-string omp-ide-intake-client)))

;;;###autoload
(defun omp-ide-master ()
  "Start the Master Session through the Intake, or show it when it runs.
The Intake configuration names the master directory, prompt, and
command.  Emacs asks the Intake once, then checks the Launch every
second for up to 45 seconds, and shows the Session when it runs."
  (interactive)
  (omp-ide-intake--check)
  (require 'omp-ide)
  (omp-ide-intake--curl
   (concat "/v1/master?" (omp-ide-intake--client-query))
   (lambda (reply) (omp-ide-intake--master-reply reply 0))
   nil "POST"))

(defun omp-ide-intake--master-reply (reply polls)
  "Handle REPLY, the answer about the master Launch after POLLS checks.
Show a running master.  Check a queued or starting master again after
one second, up to 45 checks."
  (when-let* ((launch (omp-ide-intake--answer reply)))
    (let ((state (alist-get 'state launch))
          (reason (alist-get 'reason launch)))
      (cond
       ((equal state "running")
        (omp-ide-intake--master-show launch))
       ((and (member state '("queued" "starting")) (< polls 45))
        (run-at-time
         1 nil
         (lambda ()
           (omp-ide-intake--curl
            (format "/v1/launches/%s?%s" (url-hexify-string (alist-get 'id launch))
                    (omp-ide-intake--client-query))
            (lambda (reply) (omp-ide-intake--master-reply reply (1+ polls)))
            nil "GET"))))
       (t
        (setq omp-ide--master-open-pending nil)
        (message "Master Session state: %s%s%s" state
                 (if (member state '("queued" "starting")) " after 45 seconds" "")
                 (if (stringp reason) (concat ": " reason) "")))))))

(defun omp-ide-intake--master-show (launch)
  "Show the running master LAUNCH, and attach it first when needed."
  (if-let* ((host (assq 'emacs_host launch)))
      (let* ((pair (cons (unless (eq (cdr host) :null) (cdr host))
                         (alist-get 'name launch)))
             (live (omp-ide--live-session-for-target (car pair) (cdr pair))))
        ;; The switch rule shows the Session when its attach ends.
        (setq omp-ide--master-open-pending pair)
        (cond
         (live
          (setq omp-ide--master-open-pending nil)
          (omp-ide-manager-switch-to-session (omp-ide-session-id live)))
         ;; The push or the pull of the Intake attaches it now.
         ((member pair omp-ide--pending-adoptions))
         (t
          ;; Attach again a master that the user disconnected.
          (setq omp-ide--adopted-sessions
                (delete pair omp-ide--adopted-sessions))
          (unless (eq (omp-ide-intake--adopt launch) 'adopting)
            (setq omp-ide--master-open-pending nil)))))
    (message "No `[[emacs]]' target in the Intake config maps host %s of the Master Session"
             (alist-get 'host launch))))

;;;###autoload
(defun omp-ide-intake-confirm ()
  "Confirm or decline a Launch that waits for the user.
The Intake holds a Launch of the Master Session when its `[master]'
table sets `confirm'.  Choose a held Launch, read its prompt, and
answer yes to start it or no to refuse it."
  (interactive)
  (omp-ide-intake--check)
  (omp-ide-intake--curl "/v1/launches?state=held"
                        #'omp-ide-intake--confirm-list nil "GET"))

(defun omp-ide-intake--confirm-list (reply)
  "Ask about one held Launch from REPLY, the answer to the held list."
  (when-let* ((body (omp-ide-intake--answer reply)))
    (let* ((choices (mapcar (lambda (launch)
                              (cons (format "%s %s" (alist-get 'id launch)
                                            (omp-ide-intake--place launch))
                                    launch))
                            (alist-get 'launches body)))
           (launch (if (cdr choices)
                       (cdr (assoc (completing-read "Held Launch: " choices nil t)
                                   choices))
                     (cdar choices))))
      (if (not launch)
          (message "No Launch waits for confirmation")
        (let ((id (alist-get 'id launch)))
          (omp-ide-intake--curl
           (format "/v1/launches/%s/%s" (url-hexify-string id)
                   (if (yes-or-no-p
                        (format "Start Launch %s for %s with this prompt?\n%s\n"
                                id (omp-ide-intake--place launch)
                                (alist-get 'prompt launch)))
                       "confirm"
                     "decline"))
           (lambda (reply)
             (when-let* ((answer (omp-ide-intake--answer reply)))
               (message "Launch %s is %s" id (alist-get 'state answer))))
           nil "POST"))))))

;;; The Intake process

(defconst omp-ide-intake--buffer "*omp-ide-intake*"
  "The output buffer of the Intake that this Emacs started.")

(defvar omp-ide-intake--managed nil
  "The Intake process that this Emacs started, or nil.")

(defvar omp-ide-intake--stopping nil
  "Non-nil while `omp-ide-intake-stop' ends the managed Intake.")

(defvar omp-ide-intake--wait-timer nil
  "The timer of the next start-wait step.")

(defun omp-ide-intake--loopback-p (url)
  "Return non-nil when the host of URL is this machine."
  (when-let* ((host (url-host (url-generic-parse-url url))))
    (or (member host '("localhost" "[::1]"))
        (string-match-p "\\`127\\.[0-9]+\\.[0-9]+\\.[0-9]+\\'" host))))

(defun omp-ide-intake--answers (callback)
  "Call CALLBACK with t when the Intake URL accepts a connection, else nil.
The check does not block and needs no token."
  (let* ((url (url-generic-parse-url omp-ide-intake-url))
         (called nil)
         (done (lambda (process answers)
                 (unless called
                   (setq called t)
                   (when process (delete-process process))
                   (funcall callback answers)))))
    (condition-case nil
        (make-network-process
         :name "omp-ide-intake-check"
         :host (string-trim (url-host url) "\\[" "\\]")
         :service (url-port url)
         :nowait t
         :noquery t
         :sentinel (lambda (process event)
                     (funcall done process (equal event "open\n"))))
      (error (funcall done nil nil)))))

(defun omp-ide-intake--start (quiet)
  "Start the Intake unless the managed Intake runs or an Intake answers.
With QUIET, show no message for those two cases."
  (let ((runs (lambda ()
                (when (process-live-p omp-ide-intake--managed)
                  (unless quiet
                    (message "The Intake that Emacs started already runs"))
                  t))))
    (unless (funcall runs)
      (omp-ide-intake--answers
       (lambda (answers)
         ;; Check again: another start step can have started it meanwhile.
         (cond
          ((funcall runs))
          (answers
           (unless quiet
             (message "An Intake already answers at %s; Emacs starts no second one"
                      omp-ide-intake-url)))
          (t (omp-ide-intake--spawn))))))))

(defun omp-ide-intake--spawn ()
  "Run `omp-ide-intake-command' in the home directory, then wait."
  (let ((buffer (get-buffer-create omp-ide-intake--buffer))
        (default-directory (expand-file-name "~/")))
    (with-current-buffer buffer
      (erase-buffer)
      (setq mode-line-process '(":%s")))
    (condition-case err
        (progn
          (setq omp-ide-intake--managed
                (make-process :name "oi-intake"
                              :buffer buffer
                              :command omp-ide-intake-command
                              :connection-type 'pipe
                              :coding 'utf-8
                              :noquery t
                              :sentinel #'omp-ide-intake--sentinel))
          (omp-ide-intake--wait omp-ide-intake--managed 1))
      (error (message "Intake start failed: %s" (error-message-string err))))))

(defun omp-ide-intake--wait (process checks)
  "Check after 0.5 seconds whether the Intake of PROCESS answers.
CHECKS counts the checks, up to 20.  A step for a PROCESS that is no
longer the managed Intake does nothing."
  (setq omp-ide-intake--wait-timer
        (run-at-time
         0.5 nil
         (lambda ()
           (when (eq process omp-ide-intake--managed)
             (omp-ide-intake--answers
              (lambda (answers)
                (when (eq process omp-ide-intake--managed)
                  (cond
                   (answers
                    (message "Intake answers at %s" omp-ide-intake-url))
                   ((< checks 20)
                    (omp-ide-intake--wait process (1+ checks)))
                   (t
                    (message "Intake started but does not answer yet; see %s"
                             omp-ide-intake--buffer)))))))))))

(defun omp-ide-intake--cancel-wait ()
  "Cancel the next start-wait step."
  (when omp-ide-intake--wait-timer
    (cancel-timer omp-ide-intake--wait-timer)
    (setq omp-ide-intake--wait-timer nil)))

(defun omp-ide-intake--error-line (text)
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

(defun omp-ide-intake--sentinel (process event)
  "Forget the managed PROCESS when it ends, and report an unasked end.
EVENT is the process event text, which holds the exit code."
  (when (and (not (process-live-p process))
             (eq process omp-ide-intake--managed))
    (setq omp-ide-intake--managed nil)
    (omp-ide-intake--cancel-wait)
    (unless omp-ide-intake--stopping
      (message "Intake ended (%s): %s"
               (cond ((string-match "exited abnormally with code \\([0-9]+\\)" event)
                      (concat "exit " (match-string 1 event)))
                     ((string-prefix-p "finished" event) "exit 0")
                     (t (string-trim event)))
               (omp-ide-intake--error-line
                (if-let* ((buffer (get-buffer omp-ide-intake--buffer)))
                    (with-current-buffer buffer (buffer-string))
                  ""))))))

(defun omp-ide-intake--end (process)
  "Send SIGTERM to PROCESS, then SIGKILL after about 5 seconds, and wait.
The wait counts steps, not clock time."
  (setq omp-ide-intake--stopping t)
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
    (omp-ide-intake--cancel-wait)
    (setq omp-ide-intake--managed nil
          omp-ide-intake--stopping nil)))

;;;###autoload
(defun omp-ide-intake-start ()
  "Start the Intake with `omp-ide-intake-command'.
Emacs starts nothing when its Intake already runs or when an Intake
answers at `omp-ide-intake-url', and starts it only when that
URL names this machine."
  (interactive)
  (unless omp-ide-intake-command
    (user-error "Set `omp-ide-intake-command' to start the Intake from Emacs"))
  (unless omp-ide-intake-url
    (user-error "Set `omp-ide-intake-url' to use the Intake"))
  (unless (omp-ide-intake--loopback-p omp-ide-intake-url)
    (user-error "Emacs starts the Intake only on this machine; %s is not a loopback address"
                omp-ide-intake-url))
  (omp-ide-intake--start nil))

;;;###autoload
(defun omp-ide-intake-stop ()
  "Stop the Intake that this Emacs started.
Emacs never stops an Intake that it did not start."
  (interactive)
  (if (process-live-p omp-ide-intake--managed)
      (progn
        (omp-ide-intake--end omp-ide-intake--managed)
        (message "Intake stopped"))
    (setq omp-ide-intake--managed nil)
    (if (not omp-ide-intake-url)
        (message "No Intake runs")
      (omp-ide-intake--answers
       (lambda (answers)
         (message (if answers
                      "Emacs did not start the running Intake; stop it where it was started"
                    "No Intake runs")))))))

;;;###autoload
(defun omp-ide-intake-restart ()
  "Stop the Intake that this Emacs started, then start it again."
  (interactive)
  (when (process-live-p omp-ide-intake--managed)
    (omp-ide-intake--end omp-ide-intake--managed))
  (omp-ide-intake-start))

;;;###autoload
(defun omp-ide-intake-log ()
  "Show the output of the Intake that this Emacs started."
  (interactive)
  (if-let* ((buffer (get-buffer omp-ide-intake--buffer)))
      (display-buffer buffer)
    (message "Emacs has not started the Intake")))

(provide 'omp-ide-intake)
;;; omp-ide-intake.el ends here
