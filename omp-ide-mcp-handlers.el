;;; omp-ide-mcp-handlers.el --- MCP tool handlers for OMP IDE  -*- lexical-binding: t; -*-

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

;; This file contains the MCP tool handler implementations for OMP IDE.
;; These handlers implement the actual functionality that Claude can invoke
;; through the MCP protocol.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'ediff)
(require 'omp-ide-diagnostics)
(require 'omp-ide-debug)

(declare-function omp-ide-mcp-complete-deferred "omp-ide-mcp" (session method result &optional unique-key))
(declare-function omp-ide-mcp--get-current-session "omp-ide-mcp" ())
(declare-function omp-ide-mcp--get-session-for-project "omp-ide-mcp" (project-dir))
(declare-function omp-ide-mcp--get-buffer-project "omp-ide-mcp" ())
(declare-function omp-ide-mcp-session-active-diffs "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-id "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-last-buffer "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-original-tab "omp-ide-mcp" (session))
(declare-function omp-ide-mcp-session-project-dir "omp-ide-mcp" (session))
(declare-function omp-ide-mcp--setup-buffer-cache-hooks "omp-ide-mcp" ())
(declare-function omp-ide--get-buffer-name "omp-ide" (&optional directory))
(declare-function omp-ide--get-session "omp-ide" (session-id))
(declare-function omp-ide-session-buffer "omp-ide" (session))
(declare-function omp-ide--display-buffer-in-side-window "omp-ide" (buffer))
(defvar ediff-control-buffer)
(defvar ediff-window-setup-function)
(defvar ediff-split-window-function)
(defvar ediff-control-buffer-suffix)
(defvar omp-ide-mcp--sessions)
(defvar omp-ide-mcp--current-message-session)
(defvar omp-ide-show-claude-window-in-ediff)
(defvar omp-ide-focus-claude-after-ediff)
(defvar omp-ide-switch-tab-on-ediff)
(defvar omp-ide-use-ide-diff)

;;; Tool Registry - Define variables first to ensure they're available

(defvar omp-ide-mcp-tools nil
  "Alist of tool names to handler functions.")

(defvar omp-ide-mcp-tool-schemas nil
  "Tool input schemas for MCP protocol.")

(defvar omp-ide-mcp-tool-descriptions nil
  "Tool descriptions for MCP protocol.")

;;; Constants

(defconst omp-ide-mcp-handlers-idle-timer-delay 0
  "Delay in seconds for idle timer when deferring responses.")

;;; Helper Functions

(defun omp-ide-mcp--find-session-for-file (file-path)
  "Find the MCP session that owns FILE-PATH.
When multiple sessions match (nested projects), returns the most
specific match (longest project directory).
Returns the session if found, nil otherwise."
  (let* ((expanded-file (expand-file-name file-path))
         (message-session omp-ide-mcp--current-message-session))
    (if message-session
        message-session
      (let (best-session best-directory
                         (best-length 0))
        (maphash
         (lambda (_session-id session)
           (let ((expanded-dir
                  (file-name-as-directory
                   (expand-file-name
                    (omp-ide-mcp-session-project-dir session)))))
             (when (and (string-prefix-p expanded-dir expanded-file)
                        (> (length expanded-dir) best-length))
               (setq best-session session
                     best-directory expanded-dir
                     best-length (length expanded-dir)))))
         omp-ide-mcp--sessions)
        (or (and best-directory
                 (omp-ide-mcp--get-session-for-project best-directory))
            best-session)))))

(defun omp-ide-mcp--find-claude-side-window ()
  "Find the Claude Code side window in the current frame.
Returns the window if found, nil otherwise."
  (let ((claude-buffer-name (omp-ide--get-buffer-name)))
    (cl-find-if (lambda (window)
                  (and (window-parameter window 'window-side)
                       (equal (buffer-name (window-buffer window))
                              claude-buffer-name)))
                (window-list))))


(defun omp-ide-mcp--get-active-diffs (&optional session)
  "Get the active diffs hash table for the current session.
If SESSION is provided, use it instead of looking up the current session."
  (if session
      (omp-ide-mcp-session-active-diffs session)
    (if-let* ((current-session (omp-ide-mcp--get-current-session)))
        (omp-ide-mcp-session-active-diffs current-session)
      ;; No session found - return nil
      nil)))

(defun omp-ide-mcp--create-diff-buffers (old-file-path new-file-contents tab-name)
  "Create buffers for diff comparison.
OLD-FILE-PATH is the path to the original file.
NEW-FILE-CONTENTS is the new content to diff against.
TAB-NAME is used for naming the new buffer.
Returns a cons cell (buffer-A . buffer-B)."
  (let ((file-exists (file-exists-p old-file-path))
        buffer-A buffer-B)
    ;; Create or find buffer A (original file)
    (if file-exists
        ;; File exists - use it
        (setq buffer-A (find-file-noselect old-file-path))
      ;; New file - create empty buffer
      (setq buffer-A (generate-new-buffer (format "*New file: %s*"
                                                  (file-name-nondirectory old-file-path))))
      (with-current-buffer buffer-A
        (setq buffer-file-name old-file-path)))

    ;; Create buffer B (new content)
    (setq buffer-B (generate-new-buffer (format "*%s*" tab-name)))
    (with-current-buffer buffer-B
      (insert new-file-contents)
      ;; Set the mode based on the file extension
      (let ((mode (assoc-default old-file-path auto-mode-alist 'string-match)))
        (when mode
          (condition-case err
              (funcall mode)
            (error
             ;; If mode activation fails (e.g., syntax errors), use fundamental-mode
             (omp-ide-debug "Failed to activate %s for diff buffer: %s. Using fundamental-mode."
                            mode (error-message-string err))
             (fundamental-mode))))))

    (cons buffer-A buffer-B)))

(defun omp-ide-mcp--setup-diff-hooks (tab-name session saved-winconf)
  "Set up ediff hooks for TAB-NAME with SESSION and SAVED-WINCONF.
Returns a cons cell (before-setup-hook-fn . startup-hook-fn)."
  (let* ((captured-tab-name tab-name)
         (captured-session session)
         (captured-winconf saved-winconf)
         (before-setup-hook-fn nil)
         (startup-hook-fn nil))

    ;; Define the before-setup hook function
    (setq before-setup-hook-fn
          (lambda ()
            ;; Remove this hook after use
            (remove-hook 'ediff-before-setup-hook before-setup-hook-fn)))

    ;; Define the startup hook function with lexical closure
    (setq startup-hook-fn
          (lambda ()
            (omp-ide-mcp--handle-ediff-startup
             captured-tab-name captured-session captured-winconf startup-hook-fn)))

    (cons before-setup-hook-fn startup-hook-fn)))

(defun omp-ide-mcp--handle-ediff-startup (tab-name session saved-winconf startup-hook-fn)
  "Handle ediff startup for TAB-NAME with SESSION and SAVED-WINCONF.
STARTUP-HOOK-FN is the hook function to remove after use."
  ;; Capture the control buffer and store it in diff-info
  (when ediff-control-buffer
    ;; Store the control buffer in our diff-info
    (let ((active-diffs (omp-ide-mcp--get-active-diffs session))
          (control-buffer ediff-control-buffer))
      (when-let* ((diff-info (gethash tab-name active-diffs)))
        (setf (alist-get 'control-buffer diff-info) control-buffer)
        (puthash tab-name diff-info active-diffs)))

    (with-current-buffer ediff-control-buffer
      ;; Set up quit hook with captured values in lexical closure
      (setq-local ediff-quit-hook
                  (list (lambda ()
                          ;; Check if this quit was initiated by Claude
                          (let* ((active-diffs (omp-ide-mcp--get-active-diffs session))
                                 (diff-info (gethash tab-name active-diffs))
                                 (quit-from-claude (alist-get 'quit-from-claude diff-info)))
                            (unless quit-from-claude
                              ;; Only handle quit if not initiated by Claude
                              (omp-ide-mcp--handle-ediff-quit
                               tab-name
                               session)))
                          ;; Always restore window configuration
                          (when saved-winconf
                            (condition-case nil
                                (set-window-configuration saved-winconf)
                              (error nil)))))))

    ;; Jump to the first difference if there are any
    (ignore-errors (ediff-next-difference))

    ;; Save the current window before any operations
    (let ((original-window (selected-window))
          (claude-window nil))
      ;; Restore Claude side window only if user wants it shown during ediff
      (when omp-ide-show-claude-window-in-ediff
        (when-let* ((project-dir
                     (omp-ide-mcp-session-project-dir session)))
          (let* ((core-session
                  (omp-ide--get-session
                   (omp-ide-mcp-session-id session)))
                 (claude-buffer
                  (or (and core-session
                           (buffer-live-p
                            (omp-ide-session-buffer core-session))
                           (omp-ide-session-buffer core-session))
                      (get-buffer
                       (omp-ide--get-buffer-name project-dir)))))
            (when (buffer-live-p claude-buffer)
              ;; Display Claude buffer in side window and save the window.
              (setq claude-window
                    (omp-ide--display-buffer-in-side-window
                     claude-buffer))))))

      ;; Handle focus based on user preference
      (cond
       ;; If user wants Claude window focus and it's visible, select it
       ((and omp-ide-focus-claude-after-ediff claude-window)
        (select-window claude-window))
       ;; Otherwise, restore the original window (which might be one of the ediff windows)
       (t
        (select-window original-window))))

    ;; Remove this startup hook after use
    (remove-hook 'ediff-startup-hook startup-hook-fn)))

;;; Tool Handler Functions

(defun omp-ide-mcp-handle-open-file (arguments)
  "Open a file with optional text selection.
ARGUMENTS should contain:
- `path': File path to open
- `startLine' (optional): Start line for selection
- `endLine' (optional): End line for selection
- `startText' (optional): Start text pattern for selection
- `endText' (optional): End text pattern for selection"
  (let ((path (alist-get 'path arguments))
        (start-line (alist-get 'startLine arguments))
        (end-line (alist-get 'endLine arguments))
        (start-text (alist-get 'startText arguments))
        (end-text (alist-get 'endText arguments)))
    (unless path
      (signal 'mcp-error '("Missing required parameter: path")))
    (condition-case err
        (progn
          (find-file path)
          ;; Set up buffer cache hooks for the newly opened file
          (with-current-buffer (current-buffer)
            (omp-ide-mcp--setup-buffer-cache-hooks))
          ;; Text pattern selection takes precedence over line numbers
          (cond
           ;; Both start and end text patterns provided
           ((and start-text end-text)
            (goto-char (point-min))
            (if (search-forward start-text nil t)
                (let ((start-pos (match-beginning 0)))
                  (if (search-forward end-text nil t)
                      (let ((end-pos (match-end 0)))
                        (goto-char start-pos)
                        (push-mark end-pos t t)
                        (activate-mark))
                    ;; End text not found, just go to start
                    (goto-char start-pos)))
              ;; Start text not found, fall back to line numbers if provided
              (when start-line
                (goto-char (point-min))
                (forward-line (1- start-line))
                (when end-line
                  (push-mark (point) t t)
                  (forward-line (- end-line start-line))
                  (end-of-line)
                  (activate-mark)))))
           ;; Only start text provided
           (start-text
            (goto-char (point-min))
            (when (search-forward start-text nil t)
              (goto-char (match-beginning 0))))
           ;; Line number selection
           (start-line
            (goto-char (point-min))
            (forward-line (1- start-line))
            (when end-line
              (push-mark (point) t t)
              (forward-line (- end-line start-line))
              (end-of-line)
              (activate-mark))))
          ;; Return in VS Code format
          (list `((type . "text")
                  (text . "FILE_OPENED"))))
      (error
       (signal 'mcp-error (list (format "Failed to open file: %s"
                                        (error-message-string err))))))))

(defun omp-ide-mcp--get-current-selection-in-buffer (_arguments)
  "Get the selected text and its context from the current buffer."
  (let ((file-path (or (buffer-file-name) ""))
        (file-url (when (buffer-file-name)
                    (concat "file://" (buffer-file-name)))))
    (cond
     ;; Evil visual line mode (handles single-line V selections where
     ;; use-region-p returns nil because start equals end)
     ((and (fboundp 'evil-visual-state-p)
           (evil-visual-state-p)
           (memq (evil-visual-type) '(line screen-line)))
      (let* ((range (evil-contract-range (evil-visual-range)))
             (start (nth 0 range))
             (end (nth 1 range))
             (text (buffer-substring-no-properties start end))
             (start-line (line-number-at-pos start))
             (end-line (line-number-at-pos end))
             (start-col 0)
             (end-col (save-excursion
                        (goto-char end)
                        (end-of-line)
                        (current-column))))
        `((text . ,text)
          (filePath . ,file-path)
          ,@(when file-url `((fileUrl . ,file-url)))
          (selection . ((start . ((line . ,start-line)
                                  (character . ,start-col)))
                        (end . ((line . ,end-line)
                                (character . ,end-col)))
                        (isEmpty . :json-false))))))
     ;; Regular region active
     ((use-region-p)
      (let* ((start (region-beginning))
             (end (region-end))
             (text (buffer-substring-no-properties start end))
             (start-line (line-number-at-pos start))
             (end-line (line-number-at-pos end))
             (start-col (save-excursion
                          (goto-char start)
                          (1+ (current-column))))
             (end-col (save-excursion
                        (goto-char end)
                        (1+ (current-column)))))
        `((text . ,text)
          (filePath . ,file-path)
          ,@(when file-url `((fileUrl . ,file-url)))
          (selection . ((start . ((line . ,start-line)
                                  (character . ,start-col)))
                        (end . ((line . ,end-line)
                                (character . ,end-col)))
                        (isEmpty . :json-false))))))
     ;; No selection - return cursor position
     (t
      (let* ((cursor-line (line-number-at-pos))
             (cursor-col (1+ (current-column))))
        `((text . "")
          (filePath . ,file-path)
          ,@(when file-url `((fileUrl . ,file-url)))
          (selection . ((start . ((line . ,cursor-line)
                                  (character . ,cursor-col)))
                        (end . ((line . ,cursor-line)
                                (character . ,cursor-col)))
                        (isEmpty . t)))))))))

(defun omp-ide-mcp-handle-get-current-selection (arguments)
  "Get the current selection for the session handling ARGUMENTS."
  (let ((owner-buffer
         (and omp-ide-mcp--current-message-session
              (omp-ide-mcp-session-last-buffer
               omp-ide-mcp--current-message-session))))
    (if (buffer-live-p owner-buffer)
        (with-current-buffer owner-buffer
          (omp-ide-mcp--get-current-selection-in-buffer arguments))
      (omp-ide-mcp--get-current-selection-in-buffer arguments))))

(defun omp-ide-mcp-handle-get-open-editors (_arguments)
  "Get list of all open editors/buffers with file paths."
  (let* ((owner omp-ide-mcp--current-message-session)
         (editors '())
         (project-dir
          (or (and owner
                   (omp-ide-mcp-session-project-dir owner))
              (omp-ide-mcp--get-buffer-project)))
         (active-buffer
          (or (and owner
                   (omp-ide-mcp-session-last-buffer owner))
              (current-buffer))))
    (dolist (buffer (buffer-list))
      (when-let* ((file (buffer-file-name buffer)))
        ;; Only include files within the project directory
        (when (or (not project-dir)
                  (string-prefix-p (expand-file-name project-dir)
                                   (expand-file-name file)))
          (push `((path . ,file)
                  (name . ,(buffer-name buffer))
                  (active . ,(eq buffer active-buffer))
                  (isDirty . ,(if (buffer-modified-p buffer) t :json-false))
                  (fileUrl . ,(concat "file://" file)))
                editors))))
    `((editors . ,(vconcat (nreverse editors))))))

(defun omp-ide-mcp-handle-get-workspace-folders (_arguments)
  "Get the current workspace folders (project roots)."
  ;; Return the specific project directory for this MCP instance
  (let ((project-dir (or (and omp-ide-mcp--current-message-session
                              (omp-ide-mcp-session-project-dir
                               omp-ide-mcp--current-message-session))
                         (omp-ide-mcp--get-buffer-project)
                         default-directory)))
    `((folders . ,(vconcat (list (expand-file-name project-dir)))))))

(defun omp-ide-mcp-handle-get-diagnostics (arguments &optional session)
  "Get diagnostics (errors/warnings) for the current workspace.
ARGUMENTS may contain an optional `uri' parameter.
Optional SESSION contains the MCP session context."
  (omp-ide-diagnostics-handler arguments session))

(defun omp-ide-mcp-handle-save-document (arguments)
  "Save a document.
ARGUMENTS should contain `path' of the file to save."
  (let ((path (alist-get 'path arguments)))
    (unless path
      (signal 'mcp-error '("Missing required parameter: path")))
    (condition-case err
        (let ((buffer (find-buffer-visiting path)))
          (if buffer
              (with-current-buffer buffer
                (save-buffer)
                ;; Return in VS Code format
                (list `((type . "text")
                        (text . "DOCUMENT_SAVED"))))
            (signal 'mcp-error (list (format "No buffer visiting %s" path)))))
      (error
       (signal 'mcp-error (list (format "Failed to save: %s"
                                        (error-message-string err))))))))

(defun omp-ide-mcp-handle-close-tab (arguments)
  "Close a tab/buffer.
ARGUMENTS should contain `path' or `tab_name' of the file to close."
  (let ((path (alist-get 'path arguments))
        (tab-name (alist-get 'tab_name arguments)))
    (cond
     (path
      (let ((buffer (find-buffer-visiting path)))
        (if buffer
            (progn
              (kill-buffer buffer)
              ;; Return in VS Code format
              (list `((type . "text")
                      (text . "TAB_CLOSED"))))
          ;; Error case
          (signal 'mcp-error (list (format "No buffer visiting %s" path))))))
     (tab-name
      (let* ((found-session nil)
             (found-diff-info nil))
        (if omp-ide-mcp--current-message-session
            (setq found-session omp-ide-mcp--current-message-session
                  found-diff-info
                  (gethash
                   tab-name
                   (omp-ide-mcp-session-active-diffs found-session)))
          ;; Legacy direct calls have no request owner, so search all sessions.
          (catch 'found
            (maphash (lambda (_session-id session)
                       (let* ((session-diffs
                               (omp-ide-mcp-session-active-diffs session))
                              (diff-info (gethash tab-name session-diffs)))
                         (when diff-info
                           (setq found-session session
                                 found-diff-info diff-info)
                           (throw 'found t))))
                     omp-ide-mcp--sessions)))
        (if found-diff-info
            (progn
              ;; Check if ediff is still active and quit it using stored control buffer
              (when-let* ((control-buf (alist-get 'control-buffer found-diff-info)))
                (when (buffer-live-p control-buf)
                  ;; Set a flag in diff-info to indicate this quit is from Claude
                  (setf (alist-get 'quit-from-claude found-diff-info) t)
                  ;; Store all ediff buffer references in diff-info before quitting
                  (with-current-buffer control-buf
                    (when (and (boundp 'ediff-error-buffer) ediff-error-buffer)
                      (setf (alist-get 'error-buffer found-diff-info) ediff-error-buffer))
                    (when (and (boundp 'ediff-diff-buffer) ediff-diff-buffer)
                      (setf (alist-get 'diff-buffer found-diff-info) ediff-diff-buffer))
                    (when (and (boundp 'ediff-fine-diff-buffer) ediff-fine-diff-buffer)
                      (setf (alist-get 'fine-diff-buffer found-diff-info) ediff-fine-diff-buffer))
                    (when (and (boundp 'ediff-custom-diff-buffer) ediff-custom-diff-buffer)
                      (setf (alist-get 'custom-diff-buffer found-diff-info) ediff-custom-diff-buffer)))
                  (puthash tab-name found-diff-info (omp-ide-mcp-session-active-diffs found-session))
                  ;; Use ediff's proper quit mechanism if available
                  (condition-case err
                      (if (fboundp 'ediff-really-quit)
                          ;; Properly quit ediff which will run our quit hooks
                          (with-current-buffer control-buf
                            (ediff-really-quit nil))
                        ;; Fallback: just kill the control buffer
                        (kill-buffer control-buf))
                    (error
                     ;; If ediff-really-quit fails (e.g., side window issues),
                     ;; just kill the control buffer directly
                     (omp-ide-debug "Error quitting ediff: %s. Killing control buffer directly."
                                    (error-message-string err))
                     (when (buffer-live-p control-buf)
                       (kill-buffer control-buf))))))

              ;; Clean up the diff buffers with the found session
              (omp-ide-mcp--cleanup-diff tab-name found-session)

              ;; Return in VS Code format
              (list `((type . "text")
                      (text . "TAB_CLOSED"))))
          ;; Not a diff - treat tab_name as buffer name
          (let ((buffer (get-buffer tab-name)))
            (if buffer
                (progn
                  (kill-buffer buffer)
                  ;; Return in VS Code format
                  (list `((type . "text")
                          (text . "TAB_CLOSED"))))
              ;; Error case - VS Code returns isError: true
              (signal 'mcp-error (list (format "No buffer named %s" tab-name))))))))
     (t
      (signal 'mcp-error '("Either 'path' or 'tab_name' must be provided"))))))

(defun omp-ide-mcp-handle-open-diff (arguments)
  "Open a diff view using ediff.
ARGUMENTS should contain:
- `old_file_path': Original file path
- `new_file_path': New file path (usually same as old)
- `new_file_contents': New content to diff against
- `tab_name': Name for the diff tab"
  (let ((old-file-path (alist-get 'old_file_path arguments))
        (new-file-path (alist-get 'new_file_path arguments))
        (new-file-contents (alist-get 'new_file_contents arguments))
        (tab-name (alist-get 'tab_name arguments))
        session)
    ;; Validate required parameters
    (unless (and old-file-path new-file-path new-file-contents tab-name)
      (signal 'mcp-error '("Missing required parameters for openDiff")))

    ;; Try to find session based on the file being diffed first
    (setq session (or (omp-ide-mcp--find-session-for-file old-file-path)
                      ;; Fall back to current buffer's session
                      (omp-ide-mcp--get-current-session)))

    ;; Ensure we have a valid session
    (unless session
      (signal 'mcp-error '("No active MCP session found")))

    ;; Get the active diffs for this specific session
    (let ((active-diffs (omp-ide-mcp--get-active-diffs session)))
      ;; Check if there's already a diff with this tab_name
      (when-let* ((existing-diff (gethash tab-name active-diffs)))
        ;; Clean up existing diff
        (omp-ide-mcp--cleanup-diff tab-name session)))

    ;; Switch to original tab if we're on a different one (when configured)
    (when (and omp-ide-switch-tab-on-ediff
               (omp-ide-mcp-session-original-tab session))
      (let ((original-tab (omp-ide-mcp-session-original-tab session)))
        (when (and (fboundp 'tab-bar-mode)
                   tab-bar-mode
                   (fboundp 'tab-bar--current-tab)
                   (fboundp 'tab-bar-select-tab-by-name))
          (let ((current-tab (tab-bar--current-tab)))
            ;; Compare tab names or indices
            (when (and original-tab current-tab
                       (not (equal (alist-get 'name original-tab)
                                   (alist-get 'name current-tab))))
              ;; Switch to the original tab
              (tab-bar-select-tab-by-name (alist-get 'name original-tab)))))))

    ;; Save current window configuration
    (let* ((saved-winconf (current-window-configuration))
           (buffers (omp-ide-mcp--create-diff-buffers
                     old-file-path new-file-contents tab-name))
           (buffer-A (car buffers))
           (buffer-B (cdr buffers))
           (file-exists (file-exists-p old-file-path)))

      ;; Store diff session info with session reference
      (let ((active-diffs (omp-ide-mcp--get-active-diffs session)))
        (puthash tab-name
                 `((buffer-A . ,buffer-A)
                   (buffer-B . ,buffer-B)
                   (old-file-path . ,old-file-path)
                   (new-file-path . ,new-file-path)
                   (file-exists . ,file-exists)
                   (saved-winconf . ,saved-winconf)
                   (session . ,session)  ; Store the session reference
                   (created-at . ,(current-time)))
                 active-diffs))

      ;; Set up startup hook to configure ediff after it's fully initialized
      (let* ((hooks (omp-ide-mcp--setup-diff-hooks tab-name session saved-winconf))
             (before-setup-hook-fn (car hooks))
             (startup-hook-fn (cdr hooks)))

        ;; Add hooks
        (add-hook 'ediff-before-setup-hook before-setup-hook-fn)
        (add-hook 'ediff-startup-hook startup-hook-fn)

        ;; Start ediff
        (condition-case err
            (progn
              ;; Delete all side windows before starting ediff
              ;; This prevents "Cannot split side window" errors
              (dolist (window (window-list))
                (when (window-parameter window 'window-side)
                  (delete-window window)))

              ;; Start ediff with plain window setup (control panel at bottom)
              ;; Set a unique control buffer suffix to avoid conflicts with other ediff sessions
              (let ((old-setup-fn ediff-window-setup-function)
                    (old-split-fn ediff-split-window-function)
                    ;; Use tab-name to create a unique suffix for this ediff session
                    (ediff-control-buffer-suffix (format "<%s>" tab-name)))
                (unwind-protect
                    (progn
                      (setq ediff-window-setup-function 'ediff-setup-windows-plain
                            ediff-split-window-function 'split-window-horizontally)
                      (ediff-buffers buffer-A buffer-B))
                  ;; Restore original values
                  (setq ediff-window-setup-function old-setup-fn
                        ediff-split-window-function old-split-fn))))
          (error
           ;; Handle ediff startup errors
           (when buffer-B
             (kill-buffer buffer-B))
           (let ((active-diffs (omp-ide-mcp--get-active-diffs session)))
             (remhash tab-name active-diffs))
           ;; Remove the hooks we added
           (remove-hook 'ediff-before-setup-hook before-setup-hook-fn)
           (remove-hook 'ediff-startup-hook startup-hook-fn)
           ;; Re-signal the error
           (signal (car err) (cdr err))))

        ;; Return deferred indicator with session
        `((deferred . t)
          (unique-key . ,tab-name)
          (session . ,session))))))

(defun omp-ide-mcp--handle-ediff-quit (tab-name &optional session)
  "Handle ediff quit for TAB-NAME.
Prompts user to accept/reject changes and sends appropriate MCP response.
SESSION is the MCP session to use - if not provided, uses diff-info stored
session."
  (let* ((temp-session session)  ; Store the passed session
         (active-diffs (omp-ide-mcp--get-active-diffs temp-session))
         (diff-info (gethash tab-name active-diffs)))
    (if (not diff-info)
        ;; Already cleaned up, just exit
        nil
      ;; Get session from diff-info if not provided
      (unless temp-session
        (setq temp-session (alist-get 'session diff-info)))
      ;; Process the diff
      (let* ((buffer-B (alist-get 'buffer-B diff-info))
             (final-session (or temp-session
                                (omp-ide-mcp--get-current-session))))

        (let ((accept-changes (y-or-n-p "Accept the changes? ")))

          ;; Window configuration is now restored by the quit hook closure
          ;; so we don't need to restore it here

          ;; Defer the response to ensure ediff cleanup completes first
          (run-with-idle-timer omp-ide-mcp-handlers-idle-timer-delay nil
                               (lambda ()
                                 ;; The prompt and this idle wait let MCP
                                 ;; messages run.  A `close_tab' or a new
                                 ;; `openDiff' for TAB-NAME replaces or
                                 ;; removes DIFF-INFO; its deferred reply
                                 ;; then belongs to someone else.
                                 (when (eq diff-info (gethash tab-name active-diffs))
                                   (if (and accept-changes (buffer-live-p buffer-B))
                                       ;; User accepted changes
                                       (let ((final-content (with-current-buffer buffer-B
                                                              (buffer-string))))
                                         ;; Don't save the file - let Claude Code handle the actual file modification
                                         ;; Just return the content that should be saved

                                         ;; Send FILE_SAVED response with the new content
                                         (omp-ide-mcp-complete-deferred
                                          final-session
                                          "openDiff"
                                          (list `((type . "text") (text . "FILE_SAVED"))
                                                `((type . "text") (text . ,final-content)))
                                          tab-name))

                                     ;; User rejected changes, or the proposed
                                     ;; buffer is gone - send DIFF_REJECTED
                                     (omp-ide-mcp-complete-deferred
                                      final-session
                                      "openDiff"
                                      (list `((type . "text") (text . "DIFF_REJECTED"))
                                            `((type . "text") (text . ,tab-name)))
                                      tab-name))

                                   ;; Mark that we've responded so close_tab knows ediff should be cleaned up
                                   ;; Don't clean up immediately - let ediff quit process complete first
                                   (when final-session
                                     (let ((session-diffs (omp-ide-mcp--get-active-diffs final-session)))
                                       (puthash tab-name
                                                (cons '(responded . t) diff-info)
                                                session-diffs)))))))))))

(defun omp-ide-mcp--cleanup-diff (tab-name &optional session)
  "Clean up diff session for TAB-NAME.
SESSION is the MCP session to use - if not provided, tries to determine it."
  (let ((active-diffs (omp-ide-mcp--get-active-diffs session)))
    (when-let* ((diff-info (gethash tab-name active-diffs)))
      ;; If session wasn't provided, try to get it from diff-info
      (unless session
        (setq session (alist-get 'session diff-info)))
      (let ((buffer-A (alist-get 'buffer-A diff-info))
            (buffer-B (alist-get 'buffer-B diff-info))
            (control-buf (alist-get 'control-buffer diff-info))
            (file-exists (alist-get 'file-exists diff-info))
            ;; First try to get buffers from diff-info (stored during close_tab)
            (error-buffer (alist-get 'error-buffer diff-info))
            (diff-buffer (alist-get 'diff-buffer diff-info))
            (fine-diff-buffer (alist-get 'fine-diff-buffer diff-info))
            (custom-diff-buffer (alist-get 'custom-diff-buffer diff-info)))
        ;; Get all ediff buffers from control buffer before killing it
        (when (and control-buf (buffer-live-p control-buf))
          (with-current-buffer control-buf
            ;; Capture all ediff-related buffers
            (omp-ide-debug "Capturing ediff buffers from control buffer")
            (when (and (boundp 'ediff-error-buffer) ediff-error-buffer (not error-buffer))
              (setq error-buffer ediff-error-buffer))
            (when (and (boundp 'ediff-diff-buffer) ediff-diff-buffer (not diff-buffer))
              (setq diff-buffer ediff-diff-buffer))
            (when (and (boundp 'ediff-fine-diff-buffer) ediff-fine-diff-buffer (not fine-diff-buffer))
              (setq fine-diff-buffer ediff-fine-diff-buffer))
            (when (and (boundp 'ediff-custom-diff-buffer) ediff-custom-diff-buffer (not custom-diff-buffer))
              (setq custom-diff-buffer ediff-custom-diff-buffer))
            (setq ediff-quit-hook nil))  ; Prevent quit hooks from running
          (kill-buffer control-buf))
        ;; Kill all the auxiliary buffers
        (dolist (buf (list error-buffer diff-buffer fine-diff-buffer custom-diff-buffer))
          (when (and buf (buffer-live-p buf))
            (omp-ide-debug "Killing ediff auxiliary buffer: %s" (buffer-name buf))
            (kill-buffer buf)))
        ;; Kill the temporary buffer (buffer B)
        (when (and buffer-B (buffer-live-p buffer-B))
          (kill-buffer buffer-B))
        ;; Kill buffer A only if it was created for a new file
        (when (and buffer-A (buffer-live-p buffer-A) (not file-exists))
          ;; This is a *New file: buffer that we created
          (kill-buffer buffer-A))
        ;; Remove from active diffs
        (remhash tab-name active-diffs)))))

(defun omp-ide-mcp-handle-close-all-diff-tabs (_arguments)
  "Close all diff tabs/buffers for the current session only."
  (let ((closed-count 0)
        (current-session (omp-ide-mcp--get-current-session)))
    (if current-session
        ;; Only clean up diffs for the current session
        (let ((session-diffs (omp-ide-mcp-session-active-diffs current-session)))
          (maphash (lambda (tab-name _diff-info)
                     (omp-ide-mcp--cleanup-diff tab-name current-session)
                     (setq closed-count (1+ closed-count)))
                   session-diffs))
      ;; Fallback to project directory if no current session
      (when-let* ((project-dir (omp-ide-mcp--get-buffer-project)))
        (when-let* ((session (omp-ide-mcp--get-session-for-project
                              project-dir)))
          (let ((session-diffs (omp-ide-mcp-session-active-diffs session)))
            (maphash (lambda (tab-name _diff-info)
                       (omp-ide-mcp--cleanup-diff tab-name session)
                       (setq closed-count (1+ closed-count)))
                     session-diffs)))))
    ;; Return success in VS Code format
    (list `((type . "text")
            (text . ,(format "CLOSED_%d_DIFF_TABS" closed-count))))))

(defun omp-ide-mcp-handle-check-document-dirty (arguments)
  "Check if document is dirty.
ARGUMENTS should contain `filePath`."
  (let ((path (alist-get 'filePath arguments)))
    (unless path
      (signal 'mcp-error '("Missing required parameter: filePath")))
    (let ((buffer (find-buffer-visiting path)))
      (if buffer
          `((isDirty . ,(if (buffer-modified-p buffer) t :json-false)))
        `((isDirty . :json-false))))))

;;; Tool Registry - Set the values

(defun omp-ide-mcp--build-tool-list ()
  "Build the tool list, conditionally including ediff tools."
  `(("openFile" . omp-ide-mcp-handle-open-file)
    ("getCurrentSelection" . omp-ide-mcp-handle-get-current-selection)
    ("getOpenEditors" . omp-ide-mcp-handle-get-open-editors)
    ("getWorkspaceFolders" . omp-ide-mcp-handle-get-workspace-folders)
    ("getDiagnostics" . omp-ide-mcp-handle-get-diagnostics)
    ("saveDocument" . omp-ide-mcp-handle-save-document)
    ("close_tab" . omp-ide-mcp-handle-close-tab)
    ,@(when (bound-and-true-p omp-ide-use-ide-diff)
        '(("openDiff" . omp-ide-mcp-handle-open-diff)
          ("closeAllDiffTabs" . omp-ide-mcp-handle-close-all-diff-tabs)))
    ("checkDocumentDirty" . omp-ide-mcp-handle-check-document-dirty)))

(setq omp-ide-mcp-tools (omp-ide-mcp--build-tool-list))

(defun omp-ide-mcp--build-tool-schemas ()
  "Build the tool schemas, conditionally including ediff tools."
  `(("openFile" . ((type . "object")
                   (properties . ((path . ((type . "string")
                                           (description . "Path to the file to open")))
                                  (startLine . ((type . "integer")
                                                (description . "Start line for selection")))
                                  (endLine . ((type . "integer")
                                              (description . "End line for selection")))
                                  (startText . ((type . "string")
                                                (description . "Start text pattern for selection (takes precedence over line numbers)")))
                                  (endText . ((type . "string")
                                              (description . "End text pattern for selection")))))
                   (required . ["path"])))
    ("getCurrentSelection" . ((type . "object")
                              (properties . :json-empty)))
    ("getOpenEditors" . ((type . "object")
                         (properties . :json-empty)))
    ("getWorkspaceFolders" . ((type . "object")
                              (properties . :json-empty)))
    ("getDiagnostics" . ((type . "object")
                         (properties . ((uri . ((type . "string")
                                                (description . "Optional file URI to get diagnostics for. If not provided, gets diagnostics for all files.")))))
                         (required . [])))
    ("saveDocument" . ((type . "object")
                       (properties . ((path . ((type . "string")
                                               (description . "Path to the file to save")))))
                       (required . ["path"])))
    ("close_tab" . ((type . "object")
                    (properties . ((path . ((type . "string")
                                            (description . "Path to the file to close")))
                                   (tab_name . ((type . "string")
                                                (description . "Name of the tab to close")))))
                    (required . [])))
    ,@(when (bound-and-true-p omp-ide-use-ide-diff)
        '(("openDiff" . ((type . "object")
                         (properties . ((old_file_path . ((type . "string")
                                                          (description . "Path to the original file")))
                                        (new_file_path . ((type . "string")
                                                          (description . "Path to the new file (usually same as old)")))
                                        (new_file_contents . ((type . "string")
                                                              (description . "New content to diff against")))
                                        (tab_name . ((type . "string")
                                                     (description . "Name for the diff tab")))))
                         (required . ["old_file_path" "new_file_path" "new_file_contents" "tab_name"])))
          ("closeAllDiffTabs" . ((type . "object")
                                 (properties . :json-empty)))))
    ("checkDocumentDirty" . ((type . "object")
                             (properties . ((filePath . ((type . "string")
                                                         (description . "Path to the file to check")))))
                             (required . ["filePath"])))))

(setq omp-ide-mcp-tool-schemas (omp-ide-mcp--build-tool-schemas))

(defun omp-ide-mcp--build-tool-descriptions ()
  "Build the tool descriptions, conditionally including ediff tools."
  `(("openFile" . "Open a file in the editor and optionally select a range of text")
    ("getCurrentSelection" . "Get the currently selected text and its location")
    ("getOpenEditors" . "Get the list of currently open editors/buffers")
    ("getWorkspaceFolders" . "Get the current workspace/project folders")
    ("getDiagnostics" . "Get language diagnostics from Emacs")
    ("saveDocument" . "Save a document to disk")
    ("close_tab" . "Close a tab/buffer")
    ,@(when (bound-and-true-p omp-ide-use-ide-diff)
        '(("openDiff" . "Open a diff view comparing old and new file contents")
          ("closeAllDiffTabs" . "Close all open diff tabs in the current session")))
    ("checkDocumentDirty" . "Check if a document has unsaved changes")))

(setq omp-ide-mcp-tool-descriptions (omp-ide-mcp--build-tool-descriptions))

(provide 'omp-ide-mcp-handlers)

;;; omp-ide-mcp-handlers.el ends here
