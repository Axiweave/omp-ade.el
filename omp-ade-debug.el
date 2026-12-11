;;; omp-ade-debug.el --- Debug logging for OMP ADE  -*- lexical-binding: t; -*-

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

;; This file provides debug logging functionality for OMP ADE.
;; It supports structured logging of WebSocket messages, JSON-RPC
;; communication, and general debug information with session context.

;;; Code:

(require 'json)
(require 'project)

;;; Customization

(defcustom omp-ade-debug nil
  "When non-nil, enable debug logging for OMP ADE."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-log-with-context t
  "When non-nil, include session context in log messages."
  :type 'boolean
  :group 'omp-ade)

(defcustom omp-ade-debug-buffer "*omp-ade-debug*"
  "Buffer name for debug output."
  :type 'string
  :group 'omp-ade)

;;; Debug Functions

(defun omp-ade--get-session-context ()
  "Get current session context for logging."
  (if omp-ade-log-with-context
      (format "[%s]" (or (ignore-errors
                           (file-name-nondirectory
                            (directory-file-name
                             (project-root (project-current)))))
                         "no-project"))
    ""))

(defmacro omp-ade-debug (format-string &rest args)
  "Log debug message with FORMAT-STRING and ARGS if debug is enabled.
This is a macro to avoid evaluating ARGS when debugging is disabled."
  `(when omp-ade-debug
     (let ((message (format ,format-string ,@args))
           (timestamp (format-time-string "%Y-%m-%d %H:%M:%S"))
           (context (omp-ade--get-session-context)))
       (with-current-buffer (get-buffer-create omp-ade-debug-buffer)
         (goto-char (point-max))
         (insert (format "%s %s%s\n" timestamp context message))))))

(defun omp-ade-log (format-string &rest args)
  "Log message with FORMAT-STRING and ARGS."
  (let ((message (apply #'format format-string args)))
    (message "%s %s" (omp-ade--get-session-context) message)))

;;;###autoload
(defun omp-ade-show-debug ()
  "Show the debug buffer."
  (interactive)
  (display-buffer (get-buffer-create omp-ade-debug-buffer)))

;;;###autoload
(defun omp-ade-clear-debug ()
  "Clear the debug buffer."
  (interactive)
  (with-current-buffer (get-buffer-create omp-ade-debug-buffer)
    (erase-buffer)
    (message "Debug buffer cleared")))

(provide 'omp-ade-debug)

;;; omp-ade-debug.el ends here
