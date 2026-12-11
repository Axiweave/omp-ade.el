;;; omp-ide-debug.el --- Debug logging for OMP IDE  -*- lexical-binding: t; -*-

;; Copyright (C) 2025 Yoav Orot

;; Author: Yoav Orot
;; Maintainer: Yu-Fu Fu <yufu@yfu.tw>
;; Keywords: ai, claude, mcp, debug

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

;; This file provides debug logging functionality for OMP IDE.
;; It supports structured logging of WebSocket messages, JSON-RPC
;; communication, and general debug information with session context.

;;; Code:

(require 'json)
(require 'project)

;;; Customization

(defcustom omp-ide-debug nil
  "When non-nil, enable debug logging for OMP IDE."
  :type 'boolean
  :group 'omp-ide)

(defcustom omp-ide-log-with-context t
  "When non-nil, include session context in log messages."
  :type 'boolean
  :group 'omp-ide)

(defcustom omp-ide-debug-buffer "*omp-ide-debug*"
  "Buffer name for debug output."
  :type 'string
  :group 'omp-ide)

;;; Debug Functions

(defun omp-ide--get-session-context ()
  "Get current session context for logging."
  (if omp-ide-log-with-context
      (format "[%s]" (or (ignore-errors
                           (file-name-nondirectory
                            (directory-file-name
                             (project-root (project-current)))))
                         "no-project"))
    ""))

(defmacro omp-ide-debug (format-string &rest args)
  "Log debug message with FORMAT-STRING and ARGS if debug is enabled.
This is a macro to avoid evaluating ARGS when debugging is disabled."
  `(when omp-ide-debug
     (let ((message (format ,format-string ,@args))
           (timestamp (format-time-string "%Y-%m-%d %H:%M:%S"))
           (context (omp-ide--get-session-context)))
       (with-current-buffer (get-buffer-create omp-ide-debug-buffer)
         (goto-char (point-max))
         (insert (format "%s %s%s\n" timestamp context message))))))

(defun omp-ide-log (format-string &rest args)
  "Log message with FORMAT-STRING and ARGS."
  (let ((message (apply #'format format-string args)))
    (message "%s %s" (omp-ide--get-session-context) message)))

;;;###autoload
(defun omp-ide-show-debug ()
  "Show the debug buffer."
  (interactive)
  (display-buffer (get-buffer-create omp-ide-debug-buffer)))

;;;###autoload
(defun omp-ide-clear-debug ()
  "Clear the debug buffer."
  (interactive)
  (with-current-buffer (get-buffer-create omp-ide-debug-buffer)
    (erase-buffer)
    (message "Debug buffer cleared")))

(provide 'omp-ide-debug)

;;; omp-ide-debug.el ends here
