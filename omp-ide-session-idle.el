;;; omp-ide-session-idle.el --- Session idle core for OMP IDE  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, sessions, idle

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Generic session idle infrastructure for OMP IDE.
;; This module owns the package-level idle timer state, enable/disable
;; commands, timer reset/fire helpers, and the hook that initializes
;; session-local idle monitoring when a session buffer is set up.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'omp-ide-debug)

(declare-function omp-ide--get-related-session-directories "omp-ide" (&optional directory))
(declare-function omp-ide-session-buffer-p "omp-ide-session" (buffer))
(declare-function omp-ide--get-session-buffer "omp-ide" (&optional directory))

(defvar omp-ide-session-setup-hook)
(defvar omp-ide-enable-ide-integration)

(defgroup omp-ide-session-idle nil
  "Idle monitoring for OMP IDE sessions."
  :group 'omp-ide-session
  :prefix "omp-ide-session-idle-")

(defcustom omp-ide-session-idle-delay 5
  "Idle delay in seconds before the session idle hook runs."
  :type 'number
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-idle-default-enabled nil
  "Whether session idle monitoring is enabled by default."
  :type 'boolean
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-working-delay 3
  "Seconds a session stays in working state after terminal output."
  :type 'number
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-working-resize-suppress-delay 0.75
  "Seconds to ignore working detection after a terminal resize."
  :type 'number
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-tracking-start-delay 10
  "Seconds to ignore idle and working tracking after session setup."
  :type 'number
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-idle-notification-policy 'manager
  "How idle transitions should notify the user.

`nil' means keep idle state only.
`manager' means rely on manager/sidebar idle state only.
`alert' means emit alerts in addition to idle state changes.
`manager-and-alert' means preserve manager idle state and emit alerts."
  :type '(choice (const :tag "Idle state only" nil)
                 (const :tag "Manager only" manager)
                 (const :tag "Alert only" alert)
                 (const :tag "Manager and alert" manager-and-alert))
  :group 'omp-ide-session-idle)

(defcustom omp-ide-session-idle-suppressed-predicate nil
  "Predicate function used to suppress session idle monitoring.
When non-nil, it is called with the session buffer.  A non-nil return value
prevents idle timer scheduling and idle hook execution."
  :type '(choice (const :tag "Disabled" nil)
                 (function :tag "Predicate"))
  :group 'omp-ide-session-idle)

(defvar omp-ide-session-idle-hook nil
  "Hook run when a session idle timer fires.")

(defvar omp-ide-session-working-hook nil
  "Hook run when a session's working state changes.")

(defvar-local omp-ide-session-idle-enabled nil
  "Non-nil when idle monitoring is enabled for the current session buffer.")

(defvar-local omp-ide-session-idle-p nil
  "Non-nil when the current session buffer is idle.")

(defvar-local omp-ide-session-working-p nil
  "Non-nil when the current session buffer has seen recent terminal output.")

(defvar-local omp-ide-session-agent-state nil
  "Agent state reported by the CLI over MCP for the current session buffer.
One of nil, `idle', `working', `needs-input', `done', or `failed'.
nil means the CLI has not reported, so terminal-output detection applies.")

(defvar-local omp-ide-session-acknowledged-agent-state nil
  "Terminal agent state already acknowledged in the current session.
This suppresses reconnect replays until a new turn starts.  The special
value `pending' means the user acknowledged the session explicitly while
no terminal state had been reported yet (or it had already folded to
`idle'): the next `done' or `failed' report is treated as already seen
and folds straight to `idle', recording that concrete state in place of
`pending'.")

(defvar-local omp-ide-session-idle-generation 0
  "Monotonic token for the currently scheduled idle callback.")

(defvar-local omp-ide-session-working-generation 0
  "Monotonic token for the currently scheduled working callback.")

(defvar-local omp-ide-session-tracking-start-generation 0
  "Monotonic token for the currently scheduled tracking-start callback.")

(defvar-local omp-ide-session-idle-timer nil
  "Idle timer object for the current session buffer.")

(defvar-local omp-ide-session-working-timer nil
  "Working timer object for the current session buffer.")

(defvar-local omp-ide-session-working-suppress-until nil
  "Absolute time in seconds until working detection stays suppressed.")

(defvar-local omp-ide-session-tracking-start-timer nil
  "Timer object that enables tracking after the startup grace window.")

(defvar-local omp-ide-session-tracking-started-p t
  "Non-nil when idle and working tracking are active for this session.")

(defvar omp-ide-session-idle--in-visibility-refresh nil
  "Non-nil while visible-session idle state is being refreshed.")

(defvar-local omp-ide-session-idle--prompt-owner-directory nil
  "Cached session directory that owns the current prompt-edit buffer.")

(defun omp-ide-session-idle--suppressed-p (&optional buffer)
  "Return non-nil when idle monitoring should be suppressed."
  (or (omp-ide-session-idle--prompt-edit-suppressed-p
       (or buffer (current-buffer)))
      (and (functionp omp-ide-session-idle-suppressed-predicate)
           (funcall omp-ide-session-idle-suppressed-predicate
                    (or buffer (current-buffer))))))

(defun omp-ide-session-idle--clear-timer ()
  "Cancel the current session idle timer, if any."
  (when (timerp omp-ide-session-idle-timer)
    (cancel-timer omp-ide-session-idle-timer))
  (setq omp-ide-session-idle-generation
        (1+ omp-ide-session-idle-generation)
        omp-ide-session-idle-timer nil
        omp-ide-session-idle-p nil))

(defun omp-ide-session-working--set-state (state)
  "Set the current session buffer's working STATE and run hooks on change."
  (let ((new-state (and state t)))
    (unless (eq omp-ide-session-working-p new-state)
      (setq omp-ide-session-working-p new-state)
      (run-hook-with-args 'omp-ide-session-working-hook
                          (current-buffer)))))

(defun omp-ide-session-working--clear-timer ()
  "Cancel the current session working timer, if any."
  (when (timerp omp-ide-session-working-timer)
    (cancel-timer omp-ide-session-working-timer))
  (setq omp-ide-session-working-generation
        (1+ omp-ide-session-working-generation)
        omp-ide-session-working-timer nil))

(defun omp-ide-session-working-clear-state ()
  "Clear working state in the current session buffer."
  (omp-ide-session-working--clear-timer)
  (omp-ide-session-working--set-state nil))

(defun omp-ide-session-tracking--active-p ()
  "Return non-nil when idle and working tracking are active."
  omp-ide-session-tracking-started-p)

(defun omp-ide-session-tracking--clear-timer ()
  "Cancel the current session tracking-start timer, if any."
  (when (timerp omp-ide-session-tracking-start-timer)
    (cancel-timer omp-ide-session-tracking-start-timer))
  (setq omp-ide-session-tracking-start-generation
        (1+ omp-ide-session-tracking-start-generation)
        omp-ide-session-tracking-start-timer nil))

(defun omp-ide-session-tracking--arm-start-timer ()
  "Arm the startup grace timer for the current session buffer."
  (when (> omp-ide-session-tracking-start-delay 0)
    (setq omp-ide-session-tracking-start-timer
          (run-with-timer omp-ide-session-tracking-start-delay nil
                          #'omp-ide-session-tracking--fire-start-timer
                          (current-buffer)
                          omp-ide-session-tracking-start-generation))))

(defun omp-ide-session-tracking--fire-start-timer (buffer &optional generation)
  "Enable tracking for BUFFER when GENERATION is still current."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (or (null generation)
                (= generation omp-ide-session-tracking-start-generation))
        (setq omp-ide-session-tracking-start-timer nil
              omp-ide-session-tracking-started-p t)
        (unless (omp-ide-session-idle--buffer-visible-in-focused-frame-p
                 buffer)
          (omp-ide-session-idle--arm-timer))))))

(defun omp-ide-session-working--arm-timer ()
  "Arm the working timer for the current session buffer."
  (when (> omp-ide-session-working-delay 0)
    (setq omp-ide-session-working-timer
          (run-with-timer omp-ide-session-working-delay nil
                          #'omp-ide-session-working--fire-timer
                          (current-buffer)
                          omp-ide-session-working-generation)))
  omp-ide-session-working-timer)

(defun omp-ide-session-working--suppressed-p ()
  "Return non-nil when working detection is temporarily suppressed."
  (and omp-ide-session-working-suppress-until
       (< (float-time (current-time))
          omp-ide-session-working-suppress-until)))

(defun omp-ide-session-working-suppress-after-resize (&optional buffer)
  "Suppress working detection briefly for session BUFFER after a resize."
  (let ((target-buffer (or buffer (current-buffer))))
    (when (and (buffer-live-p target-buffer)
               (omp-ide-session-buffer-p target-buffer))
      (with-current-buffer target-buffer
        (setq omp-ide-session-working-suppress-until
              (when (> omp-ide-session-working-resize-suppress-delay 0)
                (+ (float-time (current-time))
                   omp-ide-session-working-resize-suppress-delay)))))))

(defun omp-ide-session-working-record-output (&optional buffer)
  "Record terminal output activity for BUFFER."
  (let ((target-buffer (or buffer (current-buffer))))
    (when (and (buffer-live-p target-buffer)
               (omp-ide-session-buffer-p target-buffer))
      (with-current-buffer target-buffer
        (when (and (omp-ide-session-tracking--active-p)
                   (not (omp-ide-session-working--suppressed-p)))
          (omp-ide-session-working--clear-timer)
          (omp-ide-session-working--set-state t)
          (omp-ide-session-working--arm-timer))))))

(defun omp-ide-session-working--fire-timer (buffer &optional generation)
  "Clear BUFFER's working state if GENERATION is still current."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (or (null generation)
                (= generation omp-ide-session-working-generation))
        (setq omp-ide-session-working-timer nil)
        (omp-ide-session-working--set-state nil)))))

(defun omp-ide-session-idle-clear-state (&optional acknowledged)
  "Clear idle state in the current session buffer without rearming a timer.
With no ACKNOWLEDGED argument, this only clears the idle timer, the
behavior every automatic output and visibility path relies on.
When ACKNOWLEDGED is non-nil, also mark the current agent state as seen:
a `done' or `failed' state folds to `idle' and that exact state is
remembered so a stale reconnect replay of it folds again instead of
reappearing.  A `working' or `needs-input' state is left alone.  When no
terminal state has been recorded yet and none is already acknowledged,
a `pending' sentinel is recorded instead, so the very first `done' or
`failed' report to arrive afterward is treated as already acknowledged."
  (interactive)
  (omp-ide-session-idle--ensure-session-buffer)
  (omp-ide-session-idle--clear-timer)
  (when acknowledged
    (cond
     ((memq omp-ide-session-agent-state '(done failed))
      (setq omp-ide-session-acknowledged-agent-state
            omp-ide-session-agent-state
            omp-ide-session-agent-state 'idle))
     ((memq omp-ide-session-agent-state '(working needs-input)))
     ((not omp-ide-session-acknowledged-agent-state)
      (setq omp-ide-session-acknowledged-agent-state 'pending)))))

(defun omp-ide-session-idle-set-agent-state (state &optional acknowledged)
  "Record STATE as the current session buffer's agent state.
A `done' or `failed' STATE becomes `idle' when the buffer is already
visible in a focused frame, because the user already sees the result.
When ACKNOWLEDGED is non-nil, mark the current terminal state as seen.
A nil STATE clears the display but keeps the acknowledgment: an SSE
reconnect replays the same terminal state under a new owner."
  (omp-ide-session-idle--ensure-session-buffer)
  (when acknowledged
    (setq omp-ide-session-acknowledged-agent-state
          (and (memq omp-ide-session-agent-state '(done failed))
               omp-ide-session-agent-state)))
  (cond
   ((null state)
    (setq omp-ide-session-agent-state nil))
   ((memq state '(working needs-input))
    (setq omp-ide-session-acknowledged-agent-state nil
          omp-ide-session-agent-state state))
   ((eq state omp-ide-session-acknowledged-agent-state)
    (setq omp-ide-session-agent-state 'idle))
   ((and (memq state '(done failed))
         (or (eq omp-ide-session-acknowledged-agent-state 'pending)
             (omp-ide-session-idle--buffer-visible-in-focused-frame-p)))
    (setq omp-ide-session-acknowledged-agent-state state
          omp-ide-session-agent-state 'idle))
   (t
    (setq omp-ide-session-agent-state state)))
  (force-mode-line-update t))

(defun omp-ide-session-needs-attention-p (&optional buffer)
  "Return non-nil when BUFFER's session waits for the user.
A reported agent state of `needs-input', `done', or `failed' counts.
With no agent state, an output-idle session counts instead.  This is
the rule the manager sidebar uses for its attention markers."
  (let ((buffer (or buffer (current-buffer))))
    (and (buffer-live-p buffer)
         (omp-ide-session-buffer-p buffer)
         (let ((state (buffer-local-value 'omp-ide-session-agent-state buffer)))
           (if state
               (and (memq state '(needs-input done failed)) t)
             (and (buffer-local-value 'omp-ide-session-idle-enabled buffer)
                  (buffer-local-value 'omp-ide-session-idle-p buffer)
                  t))))))

(defun omp-ide-session-idle--ensure-session-buffer ()
  "Signal a user error unless the current buffer is a session buffer."
  (unless (omp-ide-session-buffer-p (current-buffer))
    (user-error "Idle monitoring only applies to Claude Code session buffers")))

(defun omp-ide-session-idle--arm-timer ()
  "Arm the idle timer for the current session buffer."
  (when (and omp-ide-session-idle-enabled
             (omp-ide-session-tracking--active-p)
             (not (omp-ide-session-idle--suppressed-p (current-buffer)))
             (omp-ide-session-buffer-p (current-buffer)))
    (setq omp-ide-session-idle-timer
          (run-with-timer omp-ide-session-idle-delay nil
                          #'omp-ide-session-idle--fire-timer
                          (current-buffer)
                          omp-ide-session-idle-generation)))
  omp-ide-session-idle-timer)

(defun omp-ide-session-idle-record-activity (&optional buffer)
  "Record output activity for BUFFER and rearm only when hidden.
The current idle state is cleared first so stale idle state never survives
fresh output from the session backend."
  (let ((target-buffer (or buffer (current-buffer))))
    (when (and (buffer-live-p target-buffer)
               (omp-ide-session-buffer-p target-buffer))
      (with-current-buffer target-buffer
        (when (omp-ide-session-tracking--active-p)
          (omp-ide-session-idle-clear-state)
          (unless (omp-ide-session-idle--buffer-visible-in-focused-frame-p
                   target-buffer)
            (omp-ide-session-idle--arm-timer)))))))

(defun omp-ide-session-idle--buffer-visible-in-focused-frame-p (&optional buffer)
  "Return non-nil when BUFFER is visible in a focused frame."
  (let ((target-buffer (or buffer (current-buffer))))
    (cl-some (lambda (window)
               (frame-focus-state (window-frame window)))
             (get-buffer-window-list target-buffer nil t))))

(defun omp-ide-session-idle--visible-prompt-buffers ()
  "Return visible prompt-edit buffers shown in focused frames."
  (let (buffers)
    (walk-windows
     (lambda (window)
       (let ((buffer (window-buffer window)))
         (when (and (buffer-live-p buffer)
                    (frame-focus-state (window-frame window))
                    (with-current-buffer buffer
                      (bound-and-true-p leo/ai-tmp-prompt-file-mode))
                    (not (memq buffer buffers)))
           (push buffer buffers))))
     'no-minibuf
     'visible)
    (nreverse buffers)))

(defun omp-ide-session-idle--visible-session-buffers (&optional frame)
  "Return visible session buffers shown in focused FRAME or any focused frame."
  (let (buffers)
    (walk-windows
     (lambda (window)
       (let ((buffer (window-buffer window))
             (window-frame (window-frame window)))
         (when (and (buffer-live-p buffer)
                    (frame-focus-state window-frame)
                    (omp-ide-session-buffer-p buffer)
                    (or (null frame)
                        (eq frame window-frame))
                    (not (memq buffer buffers)))
           (push buffer buffers))))
     'no-minibuf
     'visible)
    (nreverse buffers)))

(defun omp-ide-session-idle--cache-prompt-owner (prompt-buffer session-buffer)
  "Cache SESSION-BUFFER ownership on PROMPT-BUFFER."
  (when (and (buffer-live-p prompt-buffer)
             (buffer-live-p session-buffer))
    (with-current-buffer prompt-buffer
      (setq-local omp-ide-session-idle--prompt-owner-directory
                  (file-name-as-directory
                   (expand-file-name
                    (with-current-buffer session-buffer
                      default-directory)))))))

(defun omp-ide-session-idle--prompt-buffer-cached-session-buffer (prompt-buffer)
  "Return the cached owner session buffer for PROMPT-BUFFER."
  (when (buffer-live-p prompt-buffer)
    (with-current-buffer prompt-buffer
      (when omp-ide-session-idle--prompt-owner-directory
        (when-let* ((buffer
                     (omp-ide--get-session-buffer
                      omp-ide-session-idle--prompt-owner-directory)))
          (and (buffer-live-p buffer)
               buffer))))))

(defun omp-ide-session-idle--prompt-buffer-window-history-session-buffer (prompt-buffer)
  "Return the owner session buffer for PROMPT-BUFFER from window history."
  (cl-some (lambda (window)
             (when (and (window-live-p window)
                        (frame-focus-state (window-frame window)))
               (cl-some (lambda (entry)
                          (let ((buffer (car entry)))
                            (and (buffer-live-p buffer)
                                 (omp-ide-session-buffer-p buffer)
                                 buffer)))
                        (window-prev-buffers window))))
           (get-buffer-window-list prompt-buffer nil t)))

(defun omp-ide-session-idle--prompt-buffer-visible-session-buffer (prompt-buffer)
  "Return the sole visible session buffer in PROMPT-BUFFER's focused frame."
  (cl-some (lambda (window)
             (when (and (window-live-p window)
                        (frame-focus-state (window-frame window)))
               (let ((buffers
                      (omp-ide-session-idle--visible-session-buffers
                       (window-frame window))))
                 (and (= (length buffers) 1)
                      (car buffers)))))
           (get-buffer-window-list prompt-buffer nil t)))

(defun omp-ide-session-idle--prompt-buffer-session-buffer (prompt-buffer)
  "Return the live session buffer owned by PROMPT-BUFFER."
  (when (buffer-live-p prompt-buffer)
    (let ((session-buffer
           (or (omp-ide-session-idle--prompt-buffer-cached-session-buffer
                prompt-buffer)
               (omp-ide-session-idle--prompt-buffer-window-history-session-buffer
                prompt-buffer)
               (omp-ide-session-idle--prompt-buffer-visible-session-buffer
                prompt-buffer)
               (when (and (fboundp 'omp-ide--get-related-session-directories)
                          (fboundp 'omp-ide--get-session-buffer))
                 (with-current-buffer prompt-buffer
                   (cl-some (lambda (directory)
                              (let ((buffer
                                     (omp-ide--get-session-buffer
                                      directory)))
                                (and (buffer-live-p buffer)
                                     buffer)))
                            (omp-ide--get-related-session-directories
                             default-directory)))))))
      (when session-buffer
        (omp-ide-session-idle--cache-prompt-owner
         prompt-buffer
         session-buffer))
      session-buffer)))

(defun omp-ide-session-idle--visible-prompt-session-buffers ()
  "Return live session buffers owned by visible prompt-edit buffers."
  (let (buffers)
    (dolist (prompt-buffer
             (omp-ide-session-idle--visible-prompt-buffers))
      (when-let* ((buffer
                   (omp-ide-session-idle--prompt-buffer-session-buffer
                    prompt-buffer)))
        (cl-pushnew buffer buffers)))
    (nreverse buffers)))

(defun omp-ide-session-idle--prompt-edit-suppressed-p (&optional buffer)
  "Return non-nil when BUFFER belongs to the session currently editing a prompt."
  (let ((target-buffer (or buffer (current-buffer)))
        (prompt-session-buffers
         (omp-ide-session-idle--visible-prompt-session-buffers)))
    (and (buffer-live-p target-buffer)
         (memq target-buffer prompt-session-buffers))))

(defun omp-ide-session-idle--clear-visible-prompt-session-idle-state ()
  "Clear idle state for sessions that own visible prompt-edit buffers."
  (dolist (buffer
           (omp-ide-session-idle--visible-prompt-session-buffers))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (when (and omp-ide-session-idle-enabled
                   (omp-ide-session-buffer-p buffer))
          (omp-ide-session-idle-clear-state))))))

(defun omp-ide-session-idle--refresh-visible-session-idle-state ()
  "Clear idle state for session buffers visible in a focused frame."
  (unless omp-ide-session-idle--in-visibility-refresh
    (let ((omp-ide-session-idle--in-visibility-refresh t)
          (seen-buffers nil))
      (walk-windows
       (lambda (window)
         (let ((buffer (window-buffer window)))
           (when (and (buffer-live-p buffer)
                      (frame-focus-state (window-frame window))
                      (omp-ide-session-buffer-p buffer)
                      (not (memq buffer seen-buffers)))
             (push buffer seen-buffers)
             (with-current-buffer buffer
               (omp-ide-session-idle-clear-state)
               (when (memq omp-ide-session-agent-state '(done failed))
                 (omp-ide-session-idle-set-agent-state 'idle t))))))
       'no-minibuf
       'visible))))

(defun omp-ide-session-idle--handle-visibility-change ()
  "Refresh idle state after focus or window visibility changes."
  (omp-ide-session-idle--refresh-visible-session-idle-state)
  (omp-ide-session-idle--clear-visible-prompt-session-idle-state))

(defun omp-ide-session-idle--notify (buffer)
  "Emit an idle notification for BUFFER when policy includes alerts."
  (when (memq omp-ide-session-idle-notification-policy
              '(alert manager-and-alert))
    (when (fboundp 'alert)
      (alert (format "Session idle: %s" (buffer-name buffer))
             :title "Claude Code"))))

(defun omp-ide-session-idle--real-activity-p (output)
  "Return non-nil when OUTPUT carries terminal bytes or a callback event.
A native PTY batch of only `()' means the native reader parsed new bytes
without a callback event; see
`omp-ide-session-idle--empty-batch-burst-p' for those."
  (and (stringp output)
       (not (string-match-p "\\`\\(?:()\\|[[:space:]]\\)*\\'" output))))

(defconst omp-ide-session-idle--burst-window 1.0
  "Seconds in which empty native batches must reach the burst count.")

;; ponytail: fixed rate threshold; output slower than 5 batches per
;; second never reads as working.  Measure again if an Agent's idle
;; screen starts to repaint faster.
(defconst omp-ide-session-idle--burst-count 5
  "Empty native batches within the burst window that count as output.
Observed live: an idle omp repaints its clock once per second, and a
working omp sends about 28 batches per second.")

(defvar-local omp-ide-session-idle--burst-start 0.0
  "Start time of the current empty native batch window.")

(defvar-local omp-ide-session-idle--burst-seen 0
  "Empty native batches seen in the current window.")

(defun omp-ide-session-idle--empty-batch-burst-p ()
  "Count one empty native batch in the current buffer.
Return non-nil once per window, when the count reaches
`omp-ide-session-idle--burst-count'.  A periodic idle repaint
never reaches it, and sustained output reports at most once a second."
  (let ((now (float-time)))
    (if (> (- now omp-ide-session-idle--burst-start)
           omp-ide-session-idle--burst-window)
        (setq omp-ide-session-idle--burst-start now
              omp-ide-session-idle--burst-seen 1)
      (setq omp-ide-session-idle--burst-seen
            (1+ omp-ide-session-idle--burst-seen)))
    (= omp-ide-session-idle--burst-seen
       omp-ide-session-idle--burst-count)))

(defun omp-ide-session-idle--observe-output (process output native)
  "Record Session activity for OUTPUT from PROCESS.
NATIVE non-nil means OUTPUT is a native PTY event batch, where an empty
batch still means new terminal bytes.  A bookkeeping error is logged
and never escapes."
  (condition-case err
      (let* ((real (omp-ide-session-idle--real-activity-p output))
             (target-buffer (and (or real (and native (stringp output)))
                                 (or (ignore-errors (process-buffer process))
                                     (current-buffer)))))
        (when (and target-buffer
                   (buffer-live-p target-buffer)
                   (with-current-buffer target-buffer (derived-mode-p 'ghostel-mode))
                   (omp-ide-session-buffer-p target-buffer))
          (with-current-buffer target-buffer
            (when (or real (omp-ide-session-idle--empty-batch-burst-p))
              (omp-ide-session-idle-record-activity)
              (omp-ide-session-working-record-output)))))
    (error (omp-ide-debug "Idle output bookkeeping failed: %S" err))))

(defun omp-ide-session-idle--filter-advice (orig-fn &rest args)
  "Forward real session-buffer activity to the idle helper, then run ORIG-FN.
Recording activity before ORIG-FN runs lets any idle marking ORIG-FN
triggers synchronously while processing this same output (e.g. a
completion notification via `leo/ghostel--notify-claude-idle') stand
as the final word, instead of being immediately clobbered by this
generic \"output arrived\" bookkeeping.  Whitespace-only output is
ignored.  ORIG-FN always runs and writes the terminal output."
  (omp-ide-session-idle--observe-output (car args) (nth 1 args) nil)
  (apply orig-fn args))

(defun omp-ide-session-idle--events-filter-advice (orig-fn &rest args)
  "Forward native PTY batch activity to the idle helper, then run ORIG-FN.
A batch with a callback event counts at once.  Empty `()' batches count
only as a burst, so a periodic idle repaint does not mark the Session
working.  ORIG-FN always runs and handles the batch."
  (omp-ide-session-idle--observe-output (car args) (nth 1 args) t)
  (apply orig-fn args))

(defvar-local omp-ide-session-idle--title-agent-state nil
  "Agent state last read from the terminal title of a Session without MCP.")

(defun omp-ide-session-idle--title-agent-state (title)
  "Return the agent state that omp encodes in TITLE, or nil.
omp writes `π SEP label', or `π SEP' without a label; in master mode
the brand is `π◆' instead of `π'.  SEP `!' means `needs-input', `✓'
`done', `✗' `failed', `>' `idle', and any other single glyph (spinner
frame or static `:') `working'.  A disabled run state writes
`π: label', which carries no state."
  (when (and (stringp title)
             (string-match "\\`π◆? \\(.\\)\\(?: \\|\\'\\)" title))
    (pcase (match-string 1 title)
      ("!" 'needs-input)
      ("✓" 'done)
      ("✗" 'failed)
      (">" 'idle)
      (_ 'working))))

(defun omp-ide-session-idle--title-advice (orig-fn &rest args)
  "Run ORIG-FN, then read an omp Session's state from its title.
A remote omp, or any omp when `omp-ide-enable-ide-integration'
is nil, has no IDE MCP connection, so its title is the only state
report.  A local Session with IDE integration keeps MCP as its source.
Only a state change reaches `omp-ide-session-idle-set-agent-state'.
A bookkeeping error is logged and never stops ORIG-FN."
  (prog1 (apply orig-fn args)
    (condition-case err
        (when-let* (((or (file-remote-p default-directory)
                         (not (bound-and-true-p omp-ide-enable-ide-integration))))
                    ((omp-ide-session-buffer-p (current-buffer)))
                    (state (omp-ide-session-idle--title-agent-state (car args)))
                    ((not (eq state omp-ide-session-idle--title-agent-state))))
          (setq omp-ide-session-idle--title-agent-state state)
          (omp-ide-session-idle-set-agent-state state))
      (error (omp-ide-debug "Title state bookkeeping failed: %S" err)))))

(defun omp-ide-session-working--ghostel-focus-advice (orig-fn &rest args)
  "Suppress working detection while Ghostel reports a focus change.
A suppression error is logged and never stops ORIG-FN."
  (condition-case err
      (when (and (derived-mode-p 'ghostel-mode)
                 (omp-ide-session-buffer-p (current-buffer)))
        (omp-ide-session-working-suppress-after-resize))
    (error (omp-ide-debug "Focus suppression failed: %S" err)))
  (apply orig-fn args))

(defun omp-ide-session-working--install-ghostel-focus-observer ()
  "Install working-state suppression around Ghostel focus reports."
  (when (and (fboundp 'ghostel--focus-event)
             (not (advice-member-p
                   #'omp-ide-session-working--ghostel-focus-advice
                   'ghostel--focus-event)))
    (advice-add 'ghostel--focus-event :around
                #'omp-ide-session-working--ghostel-focus-advice)))

(defun omp-ide-session-idle--install-output-observer (symbol advice)
  "Install ADVICE around SYMBOL when it is not installed yet."
  (unless (advice-member-p advice symbol)
    (advice-add symbol :around advice)))

(defun omp-ide-session-idle--install-output-observers ()
  "Install both Ghostel output observers and the focus observer."
  (with-eval-after-load 'ghostel
    (omp-ide-session-idle--install-output-observer
     'ghostel--filter #'omp-ide-session-idle--filter-advice)
    ;; Native PTY Sessions use the events filter instead of the text filter.
    (omp-ide-session-idle--install-output-observer
     'ghostel--events-filter #'omp-ide-session-idle--events-filter-advice)
    (omp-ide-session-idle--install-output-observer
     'ghostel--set-title #'omp-ide-session-idle--title-advice)
    (omp-ide-session-working--install-ghostel-focus-observer)))

(defun omp-ide-session-idle--fire-timer (buffer &optional generation)
  "Run the idle hook for BUFFER if monitoring is still active."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (or (null generation)
                (= generation omp-ide-session-idle-generation))
        (setq omp-ide-session-idle-timer nil)
        (cond
         ((omp-ide-session-idle--buffer-visible-in-focused-frame-p buffer)
          (omp-ide-session-idle-clear-state))
         ((not (omp-ide-session-tracking--active-p))
          nil)
         ((and omp-ide-session-idle-enabled
               (not (omp-ide-session-idle--suppressed-p buffer)))
          (omp-ide-session-working-clear-state)
          (setq omp-ide-session-idle-p t)
          (omp-ide-session-idle--notify buffer)
          (run-hook-with-args 'omp-ide-session-idle-hook buffer)))))))

(defun omp-ide-session-idle-reset-timer ()
  "Reset the idle timer for the current session buffer when hidden."
  (interactive)
  (omp-ide-session-idle--ensure-session-buffer)
  (omp-ide-session-idle--clear-timer)
  (unless (omp-ide-session-idle--buffer-visible-in-focused-frame-p
           (current-buffer))
    (omp-ide-session-idle--arm-timer))
  omp-ide-session-idle-timer)

(defun omp-ide-session-idle-enable ()
  "Enable idle monitoring in the current session buffer."
  (interactive)
  (omp-ide-session-idle--ensure-session-buffer)
  (setq omp-ide-session-idle-enabled t)
  (omp-ide-session-idle--clear-timer))

(defun omp-ide-session-idle-disable ()
  "Disable idle monitoring in the current session buffer."
  (interactive)
  (omp-ide-session-idle--ensure-session-buffer)
  (setq omp-ide-session-idle-enabled nil)
  (omp-ide-session-idle--clear-timer)
  (omp-ide-session-working-clear-state))

(defun omp-ide-session-idle-toggle ()
  "Toggle idle monitoring in the current session buffer."
  (interactive)
  (omp-ide-session-idle--ensure-session-buffer)
  (if omp-ide-session-idle-enabled
      (omp-ide-session-idle-disable)
    (omp-ide-session-idle-enable)))

(defun omp-ide-session-idle--setup-buffer ()
  "Initialize idle monitoring state for the current session buffer."
  (when (omp-ide-session-buffer-p (current-buffer))
    (omp-ide-session-tracking--clear-timer)
    (setq omp-ide-session-idle-enabled
          omp-ide-session-idle-default-enabled
          omp-ide-session-working-suppress-until nil
          omp-ide-session-tracking-started-p
          (<= omp-ide-session-tracking-start-delay 0))
    (omp-ide-session-idle--clear-timer)
    (omp-ide-session-working-clear-state)
    (unless omp-ide-session-tracking-started-p
      (omp-ide-session-tracking--arm-start-timer))))

(defun omp-ide-session-idle-unload-function ()
  "Clean up global hooks and timers installed by session idle."
  (remove-hook 'window-state-change-hook
               #'omp-ide-session-idle--handle-visibility-change)
  (remove-hook 'window-configuration-change-hook
               #'omp-ide-session-idle--handle-visibility-change)
  (remove-function after-focus-change-function
                   #'omp-ide-session-idle--handle-visibility-change)
  (when (fboundp 'ghostel--focus-event)
    (advice-remove 'ghostel--focus-event
                   #'omp-ide-session-working--ghostel-focus-advice))
  (when (fboundp 'ghostel--set-title)
    (advice-remove 'ghostel--set-title #'omp-ide-session-idle--title-advice))
  nil)

(omp-ide-session-idle--install-output-observers)

(unless (memq #'omp-ide-session-idle--handle-visibility-change
              window-state-change-hook)
  (add-hook 'window-state-change-hook
            #'omp-ide-session-idle--handle-visibility-change))

(unless (memq #'omp-ide-session-idle--handle-visibility-change
              window-configuration-change-hook)
  (add-hook 'window-configuration-change-hook
            #'omp-ide-session-idle--handle-visibility-change))

(unless (advice-member-p #'omp-ide-session-idle--handle-visibility-change
                         'after-focus-change-function)
  (add-function :after after-focus-change-function
                #'omp-ide-session-idle--handle-visibility-change))

(add-hook 'omp-ide-session-setup-hook
          #'omp-ide-session-idle--setup-buffer)

(provide 'omp-ide-session-idle)

;;; omp-ide-session-idle.el ends here
