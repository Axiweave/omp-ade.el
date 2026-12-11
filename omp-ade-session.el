;;; omp-ade-session.el --- Session core for OMP ADE  -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Yoav Orot
;; Copyright (C) 2026 Yu-Fu Fu

;; Author: Yoav Orot
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, sessions, terminal

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Package-owned session support for OMP ADE.
;; This module owns the Session minor mode, Session buffer detection,
;; Ghostel input, and buffer-local Session hooks.

;;; Code:

(require 'cl-lib)
(require 'subr-x)

;; External declarations shared with the main package.
(defvar ghostel-enable-url-detection)
(defvar ghostel-enable-file-detection)
(defvar ghostel--process)
(defvar ghostel-mode-hook)
(defvar ghostel-module-auto-install)


(declare-function ghostel-mode "ghostel" ())
(declare-function ghostel-create "ghostel" (&optional name display identity))
(declare-function ghostel--send-string "ghostel" (string))
(declare-function ghostel-paste-string "ghostel" (string))
(declare-function ghostel-send-C-c "ghostel" ())
(declare-function ghostel-send-C-g "ghostel" ())
(declare-function ghostel-yank "ghostel" ())
(declare-function ghostel-paste-events-supported-p "ghostel" (&optional buffer))
(declare-function ghostel-paste-clipboard "ghostel" (&optional buffer))

(declare-function ghostel--on-user-input "ghostel" ())
(declare-function with-editor-mode "with-editor" (&optional arg))
(declare-function omp-ade-remote-project-open-file
                  "omp-ade-remote-project" (host path callback))
(declare-function omp-ade-remote-project-target-available-p
                  "omp-ade-remote-project" ())
(defvar ghostel-eval-cmds)
(defvar omp-ade-remote-hosts)

(declare-function omp-ade--current-cli-type "omp-ade" ())
(declare-function omp-ade--session-for-buffer "omp-ade" (&optional buffer))
(declare-function omp-ade-session-host "omp-ade" (session))
(declare-function omp-ade-session-directory "omp-ade" (session))
(declare-function omp-ade-session-zmx-name "omp-ade" (session))
(declare-function omp-ade-session-process "omp-ade" (session))
(declare-function omp-ade-zmx--require-input-leader
                  "omp-ade-zmx" (host name marker))
(declare-function omp-ade-session-idle-record-activity
                  "omp-ade-session-idle" (&optional buffer))
(declare-function omp-ade--touch-session-for-buffer
                  "omp-ade" (&optional buffer))
(declare-function omp-ade--format-insertion "omp-ade" (body))
(declare-function omp-ade-session-cli-type "omp-ade" (session))
(declare-function omp-ade-zmx--valid-name-p "omp-ade-zmx" (name))
(declare-function omp-ade--adopt-spawned-session "omp-ade"
                  (host name &optional on-done parent))

(defgroup omp-ade-session nil
  "Session support for OMP ADE."
  :group 'omp-ade
  :prefix "omp-ade-session-")

(defun omp-ade-session--default-command-reader (_buffer)
  "Read a command string for the current session buffer."
  (read-string "Claude command: "))

(defun omp-ade-session--default-file-reference-reader (_buffer)
  "Read a file reference string for the current session buffer."
  (read-file-name "File reference: " nil nil t))

(defcustom omp-ade-session-command-reader-function
  #'omp-ade-session--default-command-reader
  "Function used by `omp-ade-session-insert-command'.

The function is called with the current session buffer and must
return the string to insert."
  :type 'function
  :group 'omp-ade-session)

(defcustom omp-ade-session-file-reference-reader-function
  #'omp-ade-session--default-file-reference-reader
  "Function used by `omp-ade-session-insert-file-reference'.

The function is called with the current session buffer and must
return the string to insert."
  :type 'function
  :group 'omp-ade-session)

(defcustom omp-ade-session-buffer-predicate-functions
  '(omp-ade-session--default-reader)
  "Predicate functions used to recognize Session buffers."
  :type '(repeat function)
  :group 'omp-ade-session)

(defvar omp-ade-session-setup-hook nil
  "Hook run after a Session buffer has been configured.")

(defvar omp-ade-session-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'omp-ade-session-send-interrupt)
    (define-key map (kbd "s-v") #'omp-ade-session-paste-clipboard)
    (define-key map (kbd "H-v") #'omp-ade-session-paste-clipboard)
    map)
  "Keymap for `omp-ade-session-mode'.")

(defvar omp-ade-session--emulation-mode-map-alist
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "s-v") #'omp-ade-session-paste-clipboard)
    (define-key map (kbd "H-v") #'omp-ade-session-paste-clipboard)
    `((omp-ade-session-mode . ,map)))
  "Emulation map that gives session paste keys precedence over terminal maps.")

(defvar-local omp-ade-session--configured-p nil
  "Non-nil when the current session buffer has been configured.")


(defun omp-ade-session--default-reader (buffer)
  "Return non-nil when BUFFER has the standard Session name."
  (when-let* ((name (if (stringp buffer) buffer (buffer-name buffer))))
    (string-prefix-p "*omp[" name)))

(defun omp-ade-session-buffer-p (buffer)
  "Return non-nil when BUFFER belongs to a Session."
  (cl-some (lambda (reader)
             (when (functionp reader)
               (funcall reader buffer)))
           omp-ade-session-buffer-predicate-functions))

(defalias 'omp-ade--session-buffer-p #'omp-ade-session-buffer-p)


(defun omp-ade-session--ensure-ghostel ()
  "Check Ghostel and its native support without installing software."
  (let ((ghostel-module-auto-install nil))
    (unless (condition-case err
                (require 'ghostel nil t)
              (error
               (user-error "Cannot load Ghostel: %s. Check its installation"
                           (error-message-string err))))
      (user-error "Install Ghostel before starting a terminal"))
    (unless (fboundp 'ghostel--new)
      (user-error "Ghostel native support is unavailable. Install its native module before starting a terminal"))))

(defun omp-ade-session--ensure-ghostel-buffer ()
  "Reject terminal operations outside actual Ghostel mode."
  (unless (derived-mode-p 'ghostel-mode)
    (user-error "This command needs a Ghostel terminal. After an upgrade, restart Emacs and open a new Session")))

(defun omp-ade-session--live-ghostel-process-p (buffer process)
  "Return non-nil when PROCESS is BUFFER's own live Ghostel process."
  (and (buffer-live-p buffer)
       (with-current-buffer buffer (derived-mode-p 'ghostel-mode))
       (processp process)
       (process-live-p process)
       (eq (process-buffer process) buffer)))

(defun omp-ade-session--companion-shell-live-p (buffer)
  "Return non-nil when BUFFER has its own live Ghostel process."
  (and (buffer-live-p buffer)
       (local-variable-p 'ghostel--process buffer)
       (omp-ade-session--live-ghostel-process-p
        buffer (buffer-local-value 'ghostel--process buffer))))

(defun omp-ade-session--create-companion-shell (directory name)
  "Start an ordinary Ghostel shell in DIRECTORY with a unique NAME."
  (unless (and (stringp directory)
               (file-name-absolute-p directory)
               (file-accessible-directory-p directory))
    (user-error "Session directory is not accessible: %s" directory))
  (let ((ghostel-module-auto-install nil))
    (omp-ade-session--ensure-ghostel)
    (let* ((default-directory (file-name-as-directory directory))
           buffer
           (ghostel-mode-hook
            (cons (lambda () (unless buffer (setq buffer (current-buffer))))
                  ghostel-mode-hook)))
      (condition-case err
          (let ((created (ghostel-create (generate-new-buffer-name name) nil)))
            (unless (omp-ade-session--companion-shell-live-p created)
              (user-error "Ghostel did not start a live shell"))
            created)
        ((error quit)
         (when (buffer-live-p buffer)
           (if (process-live-p (get-buffer-process buffer))
               (message "Shell startup stopped. The live shell remains in %s" (buffer-name buffer))
             (kill-buffer buffer)))
         (signal (car err) (cdr err)))))))


(defun omp-ade-session--configure-ghostel-buffer ()
  "Configure ghostel for Session buffers."
  (omp-ade-session--ensure-ghostel-buffer)
  (setq-local cursor-in-non-selected-windows nil)
  (setq-local blink-cursor-mode nil)
  (setq-local cursor-type nil)
  (setq-local ghostel-enable-url-detection nil)
  (setq-local ghostel-enable-file-detection nil)
  (when (featurep 'hl-line)
    (hl-line-mode -1))
  (face-remap-add-relative 'nobreak-space :inherit 'default))

(defun omp-ade-session-setup-buffer ()
  "Apply package-owned session configuration to the current buffer."
  (when (and (derived-mode-p 'ghostel-mode)
             (omp-ade-session-buffer-p (current-buffer)))
    (unless omp-ade-session--configured-p
      (setq omp-ade-session--configured-p t)
      (omp-ade-session--configure-ghostel-buffer)
      (omp-ade-session-setup-terminal-keybindings)
      (run-hooks 'omp-ade-session-setup-hook))))

(define-minor-mode omp-ade-session-mode
  "Minor mode for Session buffers."
  :lighter " CC-Session"
  :keymap omp-ade-session-mode-map
  (when (and omp-ade-session-mode
             (not (derived-mode-p 'ghostel-mode)))
    (setq omp-ade-session-mode nil)
    (omp-ade-session--ensure-ghostel-buffer))
  (if omp-ade-session-mode
      (progn
        (unless (memq 'omp-ade-session--emulation-mode-map-alist
                      emulation-mode-map-alists)
          (setq-local emulation-mode-map-alists
                      (cons 'omp-ade-session--emulation-mode-map-alist
                            emulation-mode-map-alists)))
        (omp-ade-session-setup-buffer)
        (add-hook 'post-command-hook
                  #'omp-ade-session--touch-current-session nil t))
    (remove-hook 'post-command-hook
                 #'omp-ade-session--touch-current-session t)
    (setq-local emulation-mode-map-alists
                (delq 'omp-ade-session--emulation-mode-map-alist
                      emulation-mode-map-alists))
    (setq omp-ade-session--configured-p nil)))

(defun omp-ade--maybe-enable-session-mode ()
  "Enable session mode in the current buffer when it is package-owned."
  (when (and (derived-mode-p 'ghostel-mode)
             (omp-ade-session-buffer-p (current-buffer)))
    (omp-ade-session-mode 1)))

(defalias 'omp-ade-session--maybe-enable
  #'omp-ade--maybe-enable-session-mode)

(defun omp-ade-session--ensure-session-buffer ()
  "Signal an error unless this is a Ghostel Session buffer."
  (omp-ade-session--ensure-ghostel-buffer)
  (unless (omp-ade-session-buffer-p (current-buffer))
    (user-error "This command only applies to Session buffers")))

(defun omp-ade-session--read-command ()
  "Read a command string for the current session buffer."
  (funcall omp-ade-session-command-reader-function
           (current-buffer)))

(defun omp-ade-session--read-file-reference ()
  "Read a file reference string for the current session buffer."
  (funcall omp-ade-session-file-reference-reader-function
           (current-buffer)))

(defun omp-ade-session--touch-current-session ()
  "Make the current terminal's exact live session preferred."
  (when (omp-ade-session-buffer-p (current-buffer))
    (when (fboundp 'omp-ade--touch-session-for-buffer)
      (omp-ade--touch-session-for-buffer (current-buffer)))))

(defun omp-ade-session--record-activity ()
  "Record shared idle activity after a package-owned input action."
  (when (omp-ade-session-buffer-p (current-buffer))
    (omp-ade-session--touch-current-session)
    (omp-ade-session-idle-record-activity)))

(defun omp-ade-session-send-omp-packet (kind value)
  "Send an Oh My Pi `pi:KIND;VALUE' APC packet to the current session buffer.

KIND is \"prompt\" (set the leading slash command), \"keyword\"
(insert a standalone magic keyword at the cursor), or \"action\"
(run a named omp action such as \"fork-spawn\")."
  (omp-ade-session-send-string
   (concat "\e_pi:" kind ";" value "\e\\")))

(defun omp-ade-session-insert-command (&optional command in-place)
  "Insert COMMAND into the current Session buffer.

When COMMAND is nil, use
`omp-ade-session-command-reader-function'.  For Oh My Pi, a
bare `/name' sets the prompt's slash command and a bare word inserts
a magic keyword, both through `pi:' APC packets instead of a paste.

With IN-PLACE non-nil, interactively a prefix argument, paste COMMAND
at the cursor instead.  The paste keeps a leading space unless the
cursor already follows whitespace, and always adds a trailing space."
  (interactive (list nil current-prefix-arg))
  (omp-ade-session--ensure-session-buffer)
  (let ((text (or command (omp-ade-session--read-command))))
    (unless (string-empty-p text)
      (cond
       (in-place
        (omp-ade-session-send-string
         (omp-ade--format-insertion (string-trim text)) t))
       ((not (eq (omp-ade--current-cli-type) 'omp))
        (omp-ade-session-send-string text t))
       ((string-match "\\`/\\([^[:space:]/[:cntrl:]]+\\)[[:space:]]*\\'" text)
        (omp-ade-session-send-omp-packet "prompt" (match-string 1 text)))
       ((string-match "\\`\\([^[:space:]/[:cntrl:]]+\\)[[:space:]]*\\'" text)
        (omp-ade-session-send-omp-packet "keyword" (match-string 1 text)))
       (t
        (omp-ade-session-send-string text t))))))

(defun omp-ade-session-insert-file-reference (&optional reference)
  "Insert REFERENCE into the current Session buffer.

When REFERENCE is nil, use
`omp-ade-session-file-reference-reader-function'."
  (interactive)
  (omp-ade-session--ensure-session-buffer)
  (let ((text (or reference (omp-ade-session--read-file-reference))))
    (unless (string-empty-p text)
      (omp-ade-session-send-string text t))))

(defun omp-ade-session-send-string (string &optional paste)
  "Send STRING to the current Ghostel terminal.
Use paste input when PASTE is non-nil."
  (omp-ade-session--ensure-ghostel-buffer)
  (prog1
      (if paste
          (ghostel-paste-string string)
        (ghostel--send-string string))
    (omp-ade-session--record-activity)))

(defun omp-ade-session--clipboard-image-p (&optional require-data)
  "Return non-nil when the GUI clipboard advertises an image target.
When REQUIRE-DATA is non-nil, refuse unavailable or empty clipboard data."
  (let ((targets
         (condition-case nil
             (gui-get-selection 'CLIPBOARD 'TARGETS)
           (error
            (when require-data
              (user-error "The GUI clipboard is unavailable. Copy an image in a graphical session before another paste"))))))
    (when (and require-data
               (not (and (or (listp targets) (vectorp targets))
                         (cl-some
                          (lambda (target)
                            (and (or (symbolp target) (stringp target))
                                 (not (member target
                                              '(nil "" TARGETS "TARGETS"
                                                    TIMESTAMP "TIMESTAMP"
                                                    MULTIPLE "MULTIPLE"
                                                    SAVE_TARGETS "SAVE_TARGETS")))))
                          targets))))
      (if (display-graphic-p)
          (user-error "The clipboard has no usable data. Copy an image or text before another paste")
        (user-error "The GUI clipboard is unavailable. Copy an image in a graphical session before another paste")))
    (and (or (listp targets) (vectorp targets))
         (cl-some
          (lambda (target)
            (when (symbolp target)
              (setq target (symbol-name target)))
            (and (stringp target)
                 (let ((name (downcase target)))
                   (or (string-prefix-p "image/" name)
                       (member name '("png" "jpeg" "jpg" "gif" "tiff"
                                      "webp" "bmp" "public.png"
                                      "public.jpeg" "public.jpg"
                                      "public.gif" "public.tiff"
                                      "public.webp" "public.bmp"
                                      "bitmap" "dib" "dibv5"))))))
          targets))))

(defconst omp-ade-session--paste-event-clis '(omp)
  "CLIs with the verified terminal clipboard receiver.")

(defvar-local omp-ade-session--paste-preflight nil
  "Non-nil while this Session command checks the clipboard and input owner.")

(defun omp-ade-session-paste-clipboard ()
  "Paste the clipboard into this Session.
Use terminal image delivery for remote OMP.  Keep local image and text routes."
  (interactive)
  (omp-ade-session--ensure-ghostel-buffer)
  (let* ((buffer (current-buffer))
         (session (omp-ade--session-for-buffer))
         (host (and session (omp-ade-session-host session)))
         (directory (and session (omp-ade-session-directory session)))
         (name (and session (omp-ade-session-zmx-name session)))
         (process (and (boundp 'ghostel--process) ghostel--process))
         (marker (and (processp process) (process-get process 'oa-zmx-client)))
         (cli-type (omp-ade--current-cli-type))
         (remote-image-cli
          (and host (memq cli-type omp-ade-session--paste-event-clis))))
    (when remote-image-cli
      (when omp-ade-session--paste-preflight
        (user-error "An image paste check is already active. Wait for its outcome before another paste"))
      (setq omp-ade-session--paste-preflight t))
    (unwind-protect
        (cl-labels
            ((same-attachment-p
               ()
               (and (buffer-live-p buffer)
                    (eq buffer (current-buffer))
                    (eq session (omp-ade--session-for-buffer buffer))
                    (equal host (omp-ade-session-host session))
                    (equal directory (omp-ade-session-directory session))
                    (equal name (omp-ade-session-zmx-name session))
                    (eq process (omp-ade-session-process session))
                    (eq process (and (boundp 'ghostel--process) ghostel--process))
                    (process-live-p process)
                    (equal marker (process-get process 'oa-zmx-client))
                    (eq cli-type (omp-ade--current-cli-type)))))
          (let ((image (save-current-buffer
                         (omp-ade-session--clipboard-image-p remote-image-cli))))
            (cond
             ((and image remote-image-cli)
              (unless (same-attachment-p)
                (user-error "The Session attachment changed. Select the intended Session before another image paste"))
              (unless (and (fboundp 'ghostel-paste-events-supported-p)
                           (fboundp 'ghostel-paste-clipboard)
                           (save-current-buffer
                             (ghostel-paste-events-supported-p buffer)))
                (user-error "This Ghostel build cannot deliver clipboard images. Use a local Session or install native paste support"))
              (save-current-buffer
                (omp-ade-zmx--require-input-leader host name marker))
              (unless (same-attachment-p)
                (user-error "The Session attachment changed. Select the intended Session before another image paste"))
              (when (ghostel-paste-clipboard buffer)
                (omp-ade-session--record-activity)))
             ((and image (memq cli-type '(claude codex omp)))
              (omp-ade-session-send-string "\026"))
             (t (ghostel-yank)))))
      (when (and remote-image-cli (buffer-live-p buffer))
        (with-current-buffer buffer
          (setq omp-ade-session--paste-preflight nil))))))

(defun omp-ade-session-send-escape ()
  "Send Escape to the terminal in the current Session buffer."
  (omp-ade-session-send-string "\e"))

(defun omp-ade-session-send-return ()
  "Send Return to the terminal in the current Session buffer."
  (omp-ade-session-send-string "\r"))

(defun omp-ade-session-send-interrupt ()
  "Send an interrupt to the terminal in the current Session buffer."
  (interactive)
  (omp-ade-session--ensure-session-buffer)
  (prog1 (ghostel-send-C-c)
    (omp-ade-session--record-activity)))

;;; Editor handoff (Oh My Pi)

(defvar omp-ade-session--editor-nonce nil
  "Per-client random nonce that marks this Emacs's editor keystrokes.")

(defvar omp-ade-session--editor-requests nil
  "Accepted editor requests awaiting an answer, as (REQUEST-ID . SESSION-BUFFER).
Each prompt buffer answers only its own request, so a prompt that never
answers blocks no later request.")

(defvar omp-ade-session--editor-window nil
  "Session buffer and window that last received an editor key, as a cons.
The prompt of that Session opens in that window, so a binding that
selects another window first opens the prompt there.  A request from
another Session keeps its own window.")

(defun omp-ade-session--editor-nonce ()
  "Return this client's editor nonce, creating it once."
  (or omp-ade-session--editor-nonce
      (setq omp-ade-session--editor-nonce
            (format "%x%x" (random most-positive-fixnum) (emacs-pid)))))

(defun omp-ade-session--shadowed-binding (key)
  "Return KEY's binding with the package emulation map removed."
  (let ((emulation-mode-map-alists
         (delq 'omp-ade-session--emulation-mode-map-alist
               (copy-sequence emulation-mode-map-alists))))
    (key-binding key t)))

(defun omp-ade-session--editor-handoff-p (binding)
  "Return non-nil when BINDING is raw terminal input in an Oh My Pi Session."
  (and (memq binding '(ghostel-send-C-g ghostel--send-event))
       (omp-ade-session-buffer-p (current-buffer))
       (eq (omp-ade--current-cli-type) 'omp)))

(defun omp-ade-session-send-control-g ()
  "Send C-g to the terminal in the current Session buffer.
In an Oh My Pi Session the key carries this client's editor nonce, so
a prompt buffer the Agent opens lands in this Emacs, in the window this
key was pressed in.  The key goes as the kitty CSI-u sequence: zmx
forwards a non-leader client's write only when it holds a printable,
CR, or a CSI key, and a raw BEL is neither.  The Agent accepts CSI-u
ctrl+g in legacy mode too."
  (interactive)
  (omp-ade-session--ensure-session-buffer)
  (if (eq (omp-ade--current-cli-type) 'omp)
      (progn
        (setq quit-flag nil)
        (deactivate-mark)
        (setq omp-ade-session--editor-window
              (cons (current-buffer) (selected-window)))
        (omp-ade-session-send-string
         (concat "\e_pi:editor-open;" (omp-ade-session--editor-nonce)
                 "\e\\\e[103;5u")))
    (prog1 (ghostel-send-C-g)
      (omp-ade-session--record-activity))))

(defun omp-ade-session-send-control-g-marked ()
  "Send C-g through `omp-ade-session-send-control-g'.
Fall through to the shadowed binding outside terminal-input mode or
outside an Oh My Pi Session.  The shadowed binding receives the prefix
argument, so a binding that acts on it still does."
  (interactive)
  (let ((binding (omp-ade-session--shadowed-binding (kbd "C-g"))))
    (if (omp-ade-session--editor-handoff-p binding)
        (omp-ade-session-send-control-g)
      (when binding (call-interactively binding)))))

(defun omp-ade-session-send-return-marked ()
  "Send Return to the terminal, marked with this client's editor nonce.
Fall through to the shadowed binding outside terminal-input mode or
outside an Oh My Pi Session.  Like C-g, the key records its window for
the prompt buffer the Agent may open in answer."
  (interactive)
  (let ((binding (omp-ade-session--shadowed-binding (kbd "RET"))))
    (if (omp-ade-session--editor-handoff-p binding)
        (progn
          (ghostel--on-user-input)
          (setq omp-ade-session--editor-window
                (cons (current-buffer) (selected-window)))
          ;; ponytail: raw default \r; Kitty keyboard mode would need ghostel--send-encoded.
          (omp-ade-session-send-string
           (concat "\e_pi:editor-submit;" (omp-ade-session--editor-nonce)
                   "\e\\\r")))
      (when binding (call-interactively binding)))))

(defun omp-ade-session--editor-answer (request kind)
  "Send the KIND answer packet for the accepted REQUEST, at most once."
  (when (memq request omp-ade-session--editor-requests)
    (setq omp-ade-session--editor-requests
          (delq request omp-ade-session--editor-requests))
    (when (buffer-live-p (cdr request))
      (with-current-buffer (cdr request)
        (when (derived-mode-p 'ghostel-mode)
          (omp-ade-session-send-omp-packet
           (concat "editor-" kind) (car request)))))))

(defun omp-ade-session--editor-target-window (request)
  "Return the window REQUEST should open its prompt in.
That is the window that received its editor key, when that key belongs
to REQUEST's Session and the window is still alive.  Otherwise use the
Session's own window, so a slow open cannot take over a window the user
selected meanwhile."
  (let* ((session (cdr request))
         (record omp-ade-session--editor-window)
         (window (and (eq (car-safe record) session) (cdr record))))
    (if (window-live-p window)
        window
      (get-buffer-window session))))

(defun omp-ade-session--editor-visit (request buffer)
  "Show BUFFER as the prompt buffer for the accepted REQUEST.
On any error, answer `cancel', kill BUFFER, and re-signal."
  (condition-case err
      (progn
        (with-current-buffer buffer
          (with-editor-mode 1)
          (add-hook 'with-editor-post-finish-hook
                    (lambda () (omp-ade-session--editor-answer request "done"))
                    nil t)
          (add-hook 'with-editor-post-cancel-hook
                    (lambda () (omp-ade-session--editor-answer request "cancel"))
                    nil t))
        ;; Replace the buffer of the window the key was pressed in.  Killing
        ;; the prompt restores that window's previous buffer, and the Session
        ;; keeps its own window.
        (when-let* ((window (omp-ade-session--editor-target-window request)))
          (select-window window))
        (switch-to-buffer buffer))
    ((error quit)
     (omp-ade-session--editor-answer request "cancel")
     (when (buffer-live-p buffer)
       (with-current-buffer buffer
         (with-editor-mode -1)
         (remove-hook 'kill-buffer-query-functions
                      #'with-editor-kill-buffer-noop t)
         (set-buffer-modified-p nil))
       (kill-buffer buffer))
     (signal (car err) (cdr err)))))

(defun omp-ade-session--editor-remote-preflight (host)
  "Signal a `user-error' unless HOST can be visited over RPC now."
  (unless (or (fboundp 'omp-ade-remote-project-open-file)
              (and (require 'omp-ade-remote-project nil t)
                   (fboundp 'omp-ade-remote-project-open-file)))
    (user-error "Editing a remote prompt needs omp-ade-remote-project"))
  (unless (member host omp-ade-remote-hosts)
    (user-error "Host %s is not in `omp-ade-remote-hosts'" host))
  (unless (omp-ade-remote-project-target-available-p)
    (user-error "Remote file access requires Emacs 30.1 and a compatible RPC client")))

(defun omp-ade-session--editor-visit-or-cancel (request thunk)
  "Call THUNK to visit the buffer for REQUEST when it is still accepted.
On any error answer `cancel' once and show one message."
  (when (memq request omp-ade-session--editor-requests)
    (condition-case err
        (funcall thunk)
      ((error quit)
       (omp-ade-session--editor-answer request "cancel")
       (message "Prompt open failed: %s" (error-message-string err))))))

(defun omp-ade-session--editor-local-visit (request path)
  "Visit local PATH for REQUEST on a timer, off Ghostel's VT callback."
  (run-at-time
   0 nil
   #'omp-ade-session--editor-visit-or-cancel request
   (lambda ()
     ;; `find-file-noselect' returns whatever buffer a `find-file-hook'
     ;; left current, so look the prompt up by its file name.
     (find-file-noselect path)
     (omp-ade-session--editor-visit
      request (or (find-buffer-visiting path)
                  (error "No buffer visits %s" path))))))

(defun omp-ade-session--editor-remote-visit (request host path)
  "Visit PATH on HOST for REQUEST through the remote Project RPC transport."
  ;; ponytail: no Agent->Emacs abort during a slow open; a late buffer answers
  ;; with a stale id the Agent ignores.  Add an editor-abort OSC if this bites.
  (omp-ade-remote-project-open-file
   host path
   (lambda (result)
     (omp-ade-session--editor-visit-or-cancel
      request
      (lambda ()
        (if (eq (plist-get result :status) 'completed)
            (omp-ade-session--editor-visit request (plist-get result :buffer))
          (error "Remote prompt open failed: %s" (plist-get result :error))))))))

(defun omp-ade-session-editor-request (request-id nonce path)
  "Answer an Oh My Pi editor request from the current Session buffer.
Accept only when NONCE is this client's and REQUEST-ID is not already
accepted, so two buffers attached to one Session open one prompt.
Run every synchronous guard first, so a `user-error' sends no `ack'
and the Agent falls back to its own editor.  Then send `ack' for
REQUEST-ID and visit PATH locally or through the Session's remote host.
Both visits run later, outside Ghostel's native VT callback."
  (when (and (stringp nonce)
             (not (string-empty-p nonce))
             (equal nonce omp-ade-session--editor-nonce)
             (not (assoc request-id omp-ade-session--editor-requests)))
    (when-let* ((session (omp-ade--session-for-buffer)))
      (let ((host (omp-ade-session-host session))
            (request (cons request-id (current-buffer))))
        (when host
          (omp-ade-session--editor-remote-preflight host))
        (push request omp-ade-session--editor-requests)
        (omp-ade-session-send-omp-packet "editor-ack" request-id)
        (condition-case err
            (if host
                (omp-ade-session--editor-remote-visit request host path)
              (omp-ade-session--editor-local-visit request path))
          ((error quit)
           (omp-ade-session--editor-answer request "cancel")
           (signal (car err) (cdr err))))))))

(defun omp-ade-session-spawn-announce (name)
  "Attach the Sibling Session NAME that this Oh My Pi Session announced.
Ghostel calls this inside its VT parser, so only check the caller and
NAME here and schedule `omp-ade--adopt-spawned-session' with
the Session's host and zmx name.  The adopt step attaches NAME only
when its `oa-parent' label is that zmx name.  Terminal text cannot
set a zmx label, so a fake announcement can attach only a child that
this Session spawned.
Return nil."
  (when-let* ((session (omp-ade--session-for-buffer))
              ((eq (omp-ade-session-cli-type session) 'omp))
              (parent (omp-ade-session-zmx-name session))
              ((omp-ade-zmx--valid-name-p name)))
    (run-at-time 0 nil #'omp-ade--adopt-spawned-session
                 (omp-ade-session-host session) name nil parent))
  nil)

(with-eval-after-load 'ghostel
  (when (boundp 'ghostel-eval-cmds)
    (dolist (command '("omp-ade-session-editor-request"
                       "omp-ade-session-spawn-announce"))
      (unless (assoc command ghostel-eval-cmds)
        (push (list command (intern command)) ghostel-eval-cmds)))))

;; `<return>' reaches RET through `function-key-map', so RET alone covers both.
(let ((map (cdar omp-ade-session--emulation-mode-map-alist)))
  (define-key map (kbd "C-g") #'omp-ade-session-send-control-g-marked)
  (define-key map (kbd "RET") #'omp-ade-session-send-return-marked))

(defun omp-ade-session-setup-terminal-keybindings ()
  "Set up package-owned keybindings for the current Session buffer."
  (omp-ade-session--ensure-ghostel-buffer)
  (local-set-key (kbd "S-<return>") #'omp-ade-insert-newline)
  (local-set-key (kbd "C-<escape>") #'omp-ade-send-escape))

(defalias 'omp-ade--configure-ghostel-buffer
  #'omp-ade-session--configure-ghostel-buffer)
(defalias 'omp-ade--terminal-send-string
  #'omp-ade-session-send-string)
(defalias 'omp-ade--terminal-send-escape
  #'omp-ade-session-send-escape)
(defalias 'omp-ade--terminal-send-return
  #'omp-ade-session-send-return)
(defalias 'omp-ade--setup-terminal-keybindings
  #'omp-ade-session-setup-terminal-keybindings)

(defun omp-ade-session--install-hook-wiring ()
  "Install Ghostel Session hooks."
  (with-eval-after-load 'ghostel
    (add-hook 'ghostel-mode-hook #'omp-ade--maybe-enable-session-mode)))

(omp-ade-session--install-hook-wiring)

(require 'omp-ade-session-idle)

(provide 'omp-ade-session)

;;; omp-ade-session.el ends here
