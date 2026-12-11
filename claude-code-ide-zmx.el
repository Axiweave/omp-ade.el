;;; claude-code-ide-zmx.el --- zmx-backed persistent sessions -*- lexical-binding: t; -*-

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

;; Thin adapter around the external `zmx' terminal-session backend.
;; When `claude-code-ide-use-zmx' is non-nil, agent CLIs run inside a
;; zmx session (`zmx attach NAME CMD...'), so the agent process
;; survives buffer kills and Emacs restarts and any terminal can
;; reattach.  Emacs is one attach client among several; zmx owns the
;; process (see docs/adr/0001-zmx-backed-agent-sessions.md).
;;
;; zmx is an optional external binary: this file never requires it at
;; load time and signals a `user-error' at the point of use when it is
;; missing.  All subprocess traffic funnels through
;; `claude-code-ide-zmx--call' so tests can mock one function.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'url-util)

(defvar claude-code-ide-agent-definitions)
(defvar claude-code-ide-cli-path)
(declare-function claude-code-ide--cli-type-for-command "claude-code-ide" (command))

(defcustom claude-code-ide-use-zmx nil
  "When non-nil, run agent CLIs inside zmx sessions.
The agent process then survives buffer kills and Emacs exits.
Killing a session buffer only detaches; use `claude-code-ide-stop'
to kill the underlying zmx session.

Note: environment variables (for example MCP/SSE ports) are frozen
when the zmx session is created.  Reattaching from another Emacs
instance or a terminal keeps the original environment, so port-based
integrations break after such a switch."
  :type 'boolean
  :group 'claude-code-ide)

(defcustom claude-code-ide-zmx-program "zmx"
  "Name or path of the zmx executable."
  :type 'string
  :group 'claude-code-ide)

(defcustom claude-code-ide-zmx-session-prefix "cci-"
  "Leading component of generated zmx session names."
  :type 'string
  :group 'claude-code-ide)

(defcustom claude-code-ide-remote-hosts nil
  "SSH destinations available for explicit remote Agent attachment.
SSH configuration supplies authentication, ports, and jump hosts.
The package never discovers destinations.

After an explicit remote attachment, the manager may start one
optional Git metadata request.  An independently enabled Project view
may also connect on first managed display or explicit layout reset.
Startup, ordinary refresh, rendering, and other navigation never
connect."
  :type '(repeat string)
  :group 'claude-code-ide)

(defcustom claude-code-ide-remote-launch-config nil
  "Remote Agent launch settings keyed by exact configured host.
Each value is a property list with optional `:executable', `:args',
and `:environment'.  Environment entries use Emacs's NAME=VALUE
format.  The optional `:shell' and `:shell-args' pair initializes
fresh Agents.  The default executable is the globally selected
Agent's standard command.  Remote arguments and environment entries
default to empty lists, without local CLI or MCP settings."
  :type '(alist :key-type string :value-type plist)
  :group 'claude-code-ide)

(defcustom claude-code-ide-mosh-hosts nil
  "Configured remote hosts whose Agent terminals try mosh before SSH.
The value is nil, t for every host in `claude-code-ide-remote-hosts',
or a list of hosts.  The terminal uses SSH when this machine has no
`mosh' program, and falls back to SSH when mosh exits with an error,
for example when the host has no mosh-server.  A blocked UDP port
does not end mosh, so it does not fall back.  Control requests always
use SSH.

mosh sends screen state, not output bytes.  It drops OSC 7, OSC 51,
and APC sequences, terminal images, and scrollback.  On a mosh host,
directory follow, Oh My Pi editor requests, and spawn announcements
do not reach Emacs.  SSH agent forwarding ends with the setup SSH
connection, so `SSH_AUTH_SOCK' names a dead socket.  zmx tracks that
variable, so the attach also gives the dead socket to the Agent."
  :type '(choice (const :tag "No host" nil)
                 (const :tag "Every configured host" t)
                 (repeat string))
  :group 'claude-code-ide)

(defconst claude-code-ide-zmx--ssh-options
  '("-o" "BatchMode=yes" "-o" "StrictHostKeyChecking=yes"
    "-o" "ConnectTimeout=10" "-o" "ConnectionAttempts=1"
    "-o" "RemoteCommand=none")
  "SSH options shared by control requests and terminal attachment.")

(defun claude-code-ide-zmx--valid-host-p (host)
  "Return non-nil if HOST is a safe SSH destination string."
  (and (stringp host) (not (string-empty-p host))
       (not (string-prefix-p "-" host))
       (not (string-match-p "[[:space:][:cntrl:]]" host))))

(defun claude-code-ide-zmx--validate-host (host)
  "Reject unsafe or unconfigured HOST before dispatch."
  (unless (claude-code-ide-zmx--valid-host-p host)
    (user-error "Invalid SSH destination: %S" host))
  (unless (member host claude-code-ide-remote-hosts)
    (user-error "Host %s is not configured in `claude-code-ide-remote-hosts'" host))
  host)

(defun claude-code-ide-zmx--valid-name-p (name)
  "Return non-nil if NAME identifies one exact zmx target."
  (and (stringp name) (not (string-empty-p name))
       (not (string-prefix-p "-" name)) (not (equal name "."))
       (not (string-suffix-p "*" name))
       (not (string-match-p "[/[:cntrl:]]" name))))

(defun claude-code-ide-zmx--package-name-p (name)
  "Return non-nil if NAME is a valid zmx name this package generated.
Such a name starts with `claude-code-ide-zmx-session-prefix'."
  (and (claude-code-ide-zmx--valid-name-p name)
       (string-prefix-p claude-code-ide-zmx-session-prefix name)))

(defun claude-code-ide-zmx--validate-name (name)
  "Reject NAME if zmx could interpret it as anything but one target."
  (unless (claude-code-ide-zmx--valid-name-p name)
    (user-error "Unsupported zmx session name: %S" name))
  name)

(defun claude-code-ide-zmx--valid-directory-p (directory)
  "Return non-nil if DIRECTORY is absolute remote path metadata."
  (and (stringp directory) (string-prefix-p "/" directory)
       (not (string-match-p "[[:cntrl:]\u007f-\u009f]" directory))))

(defun claude-code-ide-zmx--quote (argument)
  "Quote ARGUMENT for a POSIX shell without expansion."
  (concat "'" (replace-regexp-in-string "'" "'\\''" argument t t) "'"))

(defun claude-code-ide-zmx--remote-command (args)
  "Return a POSIX command for remote zmx ARGS."
  (concat "exec "
          (mapconcat #'claude-code-ide-zmx--quote
                     (append '("env" "-u" "ZMX_SESSION"
                               "-u" "ZMX_SESSION_PREFIX" "zmx") args)
                     " ")))

(defun claude-code-ide-zmx--run-remote-command
    (host operation command callback &optional name coding output-limit)
  "Run remote COMMAND on HOST under OPERATION and return the owned process.
Call CALLBACK once with :host, :operation, :process, :status, :stdout,
:stderr, :cancelled, :timeout, and :overflow.  NAME optionally
identifies this request.  The total deadline is thirty seconds.  No
request retries.  Reject HOST before any process starts.

CODING, when non-nil, is passed verbatim as the process's `:coding'
so stdout arrives undecoded instead of through automatic detection;
the stdout buffer is also made unibyte so bytes round-trip exactly.
OUTPUT-LIMIT, when non-nil, truncates retained stdout to that many
bytes and ends the process as soon as it is exceeded, reporting
:overflow instead of waiting out the full deadline."
  (claude-code-ide-zmx--validate-host host)
  (let ((stdout (generate-new-buffer " *cci-remote-output*"))
        (stderr (generate-new-buffer " *cci-remote-error*"))
        (default-directory temporary-file-directory)
        process stderr-process timer completed overflow)
    (when coding (with-current-buffer stdout (set-buffer-multibyte nil)))
    (cl-labels
        ((finish
           (proc)
           (unless completed
             (setq completed t)
             (when timer (cancel-timer timer))
             (let* ((timeout (process-get proc 'cci-timeout))
                    (outcome
                     (list :host host :operation operation :process proc
                           :status (process-exit-status proc)
                           :stdout (with-current-buffer stdout (buffer-string))
                           :stderr (with-current-buffer stderr (buffer-string))
                           :cancelled (and (eq (process-status proc) 'signal)
                                           (not timeout))
                           :timeout timeout
                           :overflow overflow)))
               (delete-process proc)
               (when (process-live-p stderr-process) (delete-process stderr-process))
               (kill-buffer stdout)
               (kill-buffer stderr)
               (condition-case err
                   (funcall callback outcome)
                 (error (message "Remote request for %s failed: %s"
                                 host (error-message-string err))))))))
      (condition-case err
          (progn
            (setq stderr-process
                  (apply #'make-pipe-process
                         :name "cci-remote-stderr" :buffer stderr
                         :noquery t :sentinel #'ignore
                         (when coding (list :coding coding))))
            (setq process
                  (apply #'make-process
                         :name (or name "claude-code-ide-remote")
                         :buffer stdout :stderr stderr-process :noquery t
                         :connection-type 'pipe
                         :command (append '("ssh" "-T" "-n")
                                          claude-code-ide-zmx--ssh-options
                                          (list host command))
                         :sentinel
                         (lambda (proc _event)
                           (when (memq (process-status proc) '(exit signal failed))
                             (finish proc)))
                         (append
                          (when coding (list :coding coding))
                          (when output-limit
                            (list :filter
                                  (lambda (proc string)
                                    (unless overflow
                                      (with-current-buffer (process-buffer proc)
                                        (insert string)
                                        (when (> (buffer-size) output-limit)
                                          (setq overflow t)
                                          (delete-region (1+ output-limit) (point-max))
                                          (delete-process proc))))))))))
            (setq timer
                  (run-at-time
                   30 nil
                   (lambda ()
                     (unless completed
                       (process-put process 'cci-timeout t)
                       (delete-process process)
                       (finish process)))))
            process)
        (error
         (when timer (cancel-timer timer))
         (when (process-live-p process) (delete-process process))
         (when (process-live-p stderr-process) (delete-process stderr-process))
         (when (buffer-live-p stdout) (kill-buffer stdout))
         (when (buffer-live-p stderr) (kill-buffer stderr))
         (user-error "Cannot start SSH for %s: %s" host (error-message-string err)))))))

(defun claude-code-ide-zmx--call-remote (host args callback &optional name)
  "Run remote zmx ARGS on HOST and return the owned SSH process.
Call CALLBACK once with :host, :operation, :process, :status,
:stdout, :stderr, :cancelled, :timeout, and :overflow.  NAME
optionally identifies this request.  The total deadline is thirty
seconds.  No request retries."
  (when (member (car args) '("attach" "kill"))
    (claude-code-ide-zmx--validate-name (car (last args))))
  (claude-code-ide-zmx--run-remote-command
   host (car args) (claude-code-ide-zmx--remote-command args) callback name))

;;; Remote command execution

(defun claude-code-ide-zmx--valid-argument-p (value)
  "Return non-nil if VALUE is safe to quote as one literal remote token.
Only a control character makes an otherwise arbitrary string unsafe
for `claude-code-ide-zmx--quote' to carry across the wire."
  (and (stringp value) (not (string-match-p "[[:cntrl:]\u007f-\u009f]" value))))

(defun claude-code-ide-zmx--copy-environment (environment)
  "Validate and copy literal NAME=VALUE entries from ENVIRONMENT."
  (unless (proper-list-p environment)
    (user-error "The remote launch environment must be a list"))
  (let (names result)
    (dolist (entry environment)
      (unless (and (claude-code-ide-zmx--valid-argument-p entry)
                   (string-match "\\`\\([A-Za-z_][A-Za-z0-9_]*\\)=" entry)
                   (not (member (match-string 1 entry)
                                '("ZMX_SESSION" "ZMX_SESSION_PREFIX")))
                   (not (member (match-string 1 entry) names)))
        (user-error "The remote launch environment contains an invalid or duplicate entry"))
      (push (match-string 1 entry) names)
      (push (copy-sequence entry) result))
    (nreverse result)))

(defun claude-code-ide-zmx--remote-launch-spec (host)
  "Return validated, copied remote Agent settings for HOST."
  (claude-code-ide-zmx--validate-host host)
  (require 'claude-code-ide)
  (let* ((config
          (cdr (assoc host (default-value 'claude-code-ide-remote-launch-config))))
         (cli-type
          (claude-code-ide--cli-type-for-command
           (default-value 'claude-code-ide-cli-path)))
         (executable (or (plist-get config :executable) (symbol-name cli-type)))
         (args (plist-get config :args))
         (shell (plist-get config :shell))
         (shell-args (plist-get config :shell-args))
         (environment
          (claude-code-ide-zmx--copy-environment
           (plist-get config :environment)))
         (fields config)
         seen)
    (unless (and (proper-list-p config) (zerop (% (length config) 2)))
      (user-error "The remote Agent override must be a property list"))
    (while fields
      (let ((key (pop fields)))
        (pop fields)
        (unless (and (memq key '(:executable :args :environment
                                             :shell :shell-args))
                     (not (memq key seen)))
          (user-error "The remote Agent override contains an unknown or duplicate key"))
        (push key seen)))
    (unless (and (claude-code-ide-zmx--valid-argument-p executable)
                 (not (string-empty-p executable))
                 (not (string-prefix-p "-" executable))
                 (proper-list-p args)
                 (cl-every #'claude-code-ide-zmx--valid-argument-p args))
      (user-error "The remote Agent executable or argument list is invalid"))
    (let ((has-shell (not (null (memq :shell seen))))
          (has-shell-args (not (null (memq :shell-args seen)))))
      (unless (eq has-shell has-shell-args)
        (user-error "The remote shell and argument list must be configured together"))
      (when (and (memq :environment seen) (not has-shell))
        (user-error "The remote launch environment requires a configured shell"))
      (when has-shell
        (unless (and (claude-code-ide-zmx--valid-directory-p shell)
                     (consp shell-args)
                     (proper-list-p shell-args)
                     (cl-every #'claude-code-ide-zmx--valid-argument-p shell-args))
          (user-error "The remote shell executable or argument list is invalid")))
      (append
       (list :cli-type cli-type
             :executable (copy-sequence executable)
             :args (mapcar #'copy-sequence args))
       (and (memq :environment seen)
            (list :environment environment))
       (and has-shell
            (list :shell (copy-sequence shell)
                  :shell-args (mapcar #'copy-sequence shell-args)))))))

(defun claude-code-ide-zmx--exec-command (program argv &optional directory)
  "Return a POSIX command running PROGRAM with literal ARGV.
`cd' into DIRECTORY first when non-nil, aborting before PROGRAM runs
if that `cd' fails.  Quote every token with `claude-code-ide-zmx--quote'
so ARGV reaches PROGRAM exactly as given and never resumes as shell
syntax."
  (concat
   (if directory (concat "cd " (claude-code-ide-zmx--quote directory) " && ") "")
   "exec "
   (mapconcat #'claude-code-ide-zmx--quote (cons program argv) " ")))

(defun claude-code-ide-zmx--login-command
    (command shell shell-args &optional environment)
  "Wrap COMMAND with SHELL, SHELL-ARGS, and ENVIRONMENT when configured."
  (if shell
      (concat
       "exec "
       (mapconcat #'claude-code-ide-zmx--quote
                  (append (and environment (cons "env" environment))
                          (list shell) shell-args (list command))
                  " "))
    command))

(defun claude-code-ide-zmx-remote-exec
    (host operation program argv callback &optional directory name output-limit)
  "Run literal PROGRAM with ARGV on HOST and return the owned process.
Reject HOST before any process starts when it is unsafe or
unconfigured.  PROGRAM and every element of ARGV must be a string
free of control characters; neither is resolved or checked for
existence on this machine, since both describe remote-side content,
never a local executable.  DIRECTORY, when non-nil, must be an
absolute remote path; the command then changes into it before
PROGRAM runs.  Omitting DIRECTORY never falls back to this Emacs's
local `default-directory'.  Every rejection above signals before
any process is created.

Call CALLBACK once with :host, :operation, :process, :status,
:stdout, :stderr, :cancelled, :timeout, and :overflow, exactly as
`claude-code-ide-zmx--run-remote-command' produces them.  NAME
optionally identifies this request.  OUTPUT-LIMIT bounds retained
stdout.  The total deadline is thirty seconds and cancellation is
`delete-process' on the returned process, both unchanged from that
transport."
  (claude-code-ide-zmx--validate-host host)
  (unless (and (claude-code-ide-zmx--valid-argument-p program)
               (not (string-empty-p program))
               (not (string-prefix-p "-" program)))
    (user-error "Host %s remote-exec has an invalid program: %S" host program))
  (unless (and (proper-list-p argv)
               (seq-every-p #'claude-code-ide-zmx--valid-argument-p argv))
    (user-error "Host %s remote-exec has invalid arguments: %S" host argv))
  (when (and directory (not (claude-code-ide-zmx--valid-directory-p directory)))
    (user-error "Host %s remote-exec has an invalid directory: %S" host directory))
  (claude-code-ide-zmx--run-remote-command
   host operation (claude-code-ide-zmx--exec-command program argv directory)
   callback name nil output-limit))

;;; Remote Git metadata

(defconst claude-code-ide-zmx--metadata-version "cci-git-metadata-v1"
  "Wire-format version tag for the remote Git metadata probe.")

(defconst claude-code-ide-zmx--metadata-max-directories 32
  "Maximum directories accepted in one remote metadata batch.")

(defconst claude-code-ide-zmx--metadata-max-command-bytes 16384
  "Maximum byte size of one remote metadata command.")

(defconst claude-code-ide-zmx--metadata-max-stdout-bytes 1048576
  "Maximum stdout bytes retained from one remote metadata batch.")

(defun claude-code-ide-zmx--metadata-script (directories)
  "Return the POSIX shell source probing DIRECTORIES for Git metadata.
Only ever runs `cd', `git rev-parse', and `git symbolic-ref' inside a
subshell per directory: no writes, no remote temporary files, no
other filesystem mutation.  Output is the NUL-delimited wire format
validated by `claude-code-ide-zmx--parse-metadata'."
  (concat
   "unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR CDPATH
LC_ALL=C
export LC_ALL

sanitize() { printf '%s' \"$1\" | tr '[:cntrl:]' ' '; }
emit() { printf '%s\\000%s\\000%s\\000%s\\000%s\\000%s\\000%s\\000' \"$i\" \"$1\" \"$2\" \"$3\" \"$4\" \"$5\" \"$6\"; }
emit_error() {
  msg=$(sanitize \"$1\")
  [ -n \"$msg\" ] || msg=\"unspecified failure\"
  emit \"error\" \"\" \"\" \"\" \"\" \"$msg\"
}
emit_nongit() { emit \"non-git\" \"\" \"$dir\" \"\" \"\" \"\"; }
emit_git() { emit \"git\" \"$common_abs\" \"$project\" \"$worktree\" \"$branch\" \"\"; }

"
   "printf '%s\\000%s\\000' "
   (claude-code-ide-zmx--quote claude-code-ide-zmx--metadata-version) " "
   (claude-code-ide-zmx--quote (number-to-string (length directories))) "\n"
   "i=0\n"
   "for dir in " (mapconcat #'claude-code-ide-zmx--quote directories " ") "; do\n"
   "  (
    if ! cd \"$dir\" 2>/dev/null; then
      emit_error \"cannot enter the requested directory\"
      exit 0
    fi
    common=$(git rev-parse --git-common-dir 2>&1)
    common_status=$?
    if [ \"$common_status\" -ne 0 ]; then
      diag=$common
      if [ \"$common_status\" -eq 128 ]; then
        case \"$diag\" in
          \"fatal: not a git repository (or any of the parent directories): .git\")
            emit_nongit; exit 0 ;;
          \"fatal: not a git repository (or any parent up to mount point \"*\")
Stopping at filesystem boundary (GIT_DISCOVERY_ACROSS_FILESYSTEM not set).\")
            emit_nongit; exit 0 ;;
        esac
      fi
      emit_error \"$diag\"
      exit 0
    fi
    common_abs=$(cd \"$common\" 2>/dev/null && pwd -P)
    if [ -z \"$common_abs\" ]; then
      emit_error \"cannot resolve common directory\"
      exit 0
    fi
    case \"$common_abs\" in
      */.git) project=${common_abs%/.git}; [ -n \"$project\" ] || project=/ ;;
      *) project=$common_abs ;;
    esac
    toplevel=$(git rev-parse --show-toplevel 2>/dev/null)
    toplevel_status=$?
    worktree=\"\"
    if [ \"$toplevel_status\" -eq 0 ]; then
      worktree=$(cd \"$toplevel\" 2>/dev/null && pwd -P)
      if [ -z \"$worktree\" ]; then
        emit_error \"cannot resolve worktree root\"
        exit 0
      fi
    else
      if ! bare=$(git rev-parse --is-bare-repository 2>/dev/null) || [ \"$bare\" != \"true\" ]; then
        emit_error \"cannot read the worktree root\"
        exit 0
      fi
    fi
    branch=\"\"
    branch_out=$(git symbolic-ref --quiet --short HEAD 2>/dev/null)
    branch_status=$?
    if [ \"$branch_status\" -eq 0 ]; then
      branch=$branch_out
    elif [ \"$branch_status\" -ne 1 ]; then
      emit_error \"cannot read the current branch\"
      exit 0
    fi
    emit_git
  )
"
   "  i=$((i + 1))\n"
   "done\n"))

(defun claude-code-ide-zmx--metadata-command (directories)
  "Return the remote command probing DIRECTORIES under an explicit `sh -c'.
Explicit `sh -c' keeps the probe POSIX regardless of the remote
user's login shell; a login shell that cannot even parse this single
quoted argument fails closed instead of weakening quoting."
  (concat "sh -c " (claude-code-ide-zmx--quote
                    (claude-code-ide-zmx--metadata-script directories))))

(defun claude-code-ide-zmx--metadata-command-size (directories)
  "Return the byte size of the remote command probing DIRECTORIES."
  (string-bytes (claude-code-ide-zmx--metadata-command directories)))

(defun claude-code-ide-zmx--metadata-utf8 (bytes)
  "Decode BYTES as strict UTF-8, or return nil for invalid scalar values.
Emacs can decode values above Unicode's maximum code point."
  (let ((decoded (decode-coding-string bytes 'utf-8 t)))
    (unless (seq-some (lambda (char)
                        (or (> char #x10ffff) (<= #xd800 char #xdfff)))
                      decoded)
      decoded)))

(defun claude-code-ide-zmx--metadata-clean-p (text)
  "Return non-nil if TEXT has no control character."
  (not (string-match-p "[[:cntrl:]\u007f-\u009f]" text)))

(defun claude-code-ide-zmx--metadata-fields (host stdout)
  "Return HOST's STDOUT split into validated, UTF-8-decoded NUL fields.
Signal a `user-error' when STDOUT is empty, missing its final NUL
delimiter, or contains a field that is not valid UTF-8."
  (unless (and (> (length stdout) 0) (eq (aref stdout (1- (length stdout))) 0))
    (user-error "Host %s metadata response is empty or missing its final delimiter" host))
  (mapcar (lambda (field)
            (or (claude-code-ide-zmx--metadata-utf8 field)
                (user-error "Host %s metadata response contains invalid UTF-8" host)))
          (split-string (substring stdout 0 -1) (string 0))))

(defun claude-code-ide-zmx--metadata-canonical-path-p (path)
  "Return non-nil if PATH has canonical absolute syntax, without filesystem access."
  (and (claude-code-ide-zmx--valid-directory-p path)
       (or (equal path "/")
           (not (string-match-p
                 "\\(?:/\\.\\.?\\(?:/\\|\\'\\)\\|//\\|/\\'\\)" path)))))

(defun claude-code-ide-zmx--metadata-validate-record
    (host directory kind common project worktree branch diagnostic)
  "Validate one record's fields for DIRECTORY on HOST and return its plist.
KIND, COMMON, PROJECT, WORKTREE, BRANCH, and DIAGNOSTIC are the raw
decoded wire fields.  Signal a `user-error' for any forbidden,
missing, or malformed field for KIND."
  (pcase kind
    ("git"
     (unless (claude-code-ide-zmx--metadata-canonical-path-p common)
       (user-error "Host %s Git record for %s has an invalid common directory"
                   host directory))
     (unless (claude-code-ide-zmx--metadata-canonical-path-p project)
       (user-error "Host %s Git record for %s has an invalid project path"
                   host directory))
     (unless (or (string-empty-p worktree)
                 (claude-code-ide-zmx--metadata-canonical-path-p worktree))
       (user-error "Host %s Git record for %s has an invalid worktree path"
                   host directory))
     (unless (claude-code-ide-zmx--metadata-clean-p branch)
       (user-error "Host %s Git record for %s has an invalid branch name"
                   host directory))
     (unless (string-empty-p diagnostic)
       (user-error "Host %s Git record for %s carries a forbidden diagnostic"
                   host directory))
     (list :kind 'git :host host :directory directory :common-dir common
           :project-path project
           :worktree-path (unless (string-empty-p worktree) worktree)
           :branch (unless (string-empty-p branch) branch)))
    ("non-git"
     (unless (and (string-empty-p common) (string-empty-p worktree)
                  (string-empty-p branch) (string-empty-p diagnostic))
       (user-error "Host %s non-Git record for %s carries a forbidden field"
                   host directory))
     (unless (equal project directory)
       (user-error "Host %s non-Git record for %s has a mismatched project path"
                   host directory))
     (list :kind 'non-git :host host :directory directory :project-path project))
    ("error"
     (unless (and (string-empty-p common) (string-empty-p project)
                  (string-empty-p worktree) (string-empty-p branch))
       (user-error "Host %s error record for %s carries a forbidden field"
                   host directory))
     (unless (and (not (string-empty-p diagnostic))
                  (claude-code-ide-zmx--metadata-clean-p diagnostic))
       (user-error "Host %s error record for %s has an invalid diagnostic"
                   host directory))
     (list :kind 'error :host host :directory directory :diagnostic diagnostic))
    (_ (user-error "Host %s metadata record for %s has an unknown kind: %s"
                   host directory kind))))

(defun claude-code-ide-zmx--parse-metadata (host directories stdout)
  "Validate and parse STDOUT as HOST's Git metadata for DIRECTORIES.
Return one plist per directory in DIRECTORIES' order.  Signal a
`user-error' for any framing, encoding, count, index, kind, or field
violation.  Never return a partial result."
  (let* ((count (length directories))
         (fields (claude-code-ide-zmx--metadata-fields host stdout)))
    (unless (equal (nth 0 fields) claude-code-ide-zmx--metadata-version)
      (user-error "Host %s metadata response has an unrecognized version" host))
    (unless (equal (nth 1 fields) (number-to-string count))
      (user-error "Host %s metadata response count does not match the request" host))
    (unless (= (length fields) (+ 2 (* count 7)))
      (user-error "Host %s metadata response has the wrong field count" host))
    (let ((rest (nthcdr 2 fields)) (position 0) records)
      (dolist (directory directories (nreverse records))
        (let ((index (pop rest)) (kind (pop rest)) (common (pop rest))
              (project (pop rest)) (worktree (pop rest)) (branch (pop rest))
              (diagnostic (pop rest)))
          (unless (equal index (number-to-string position))
            (user-error "Host %s metadata record %d has index %s, expected %d"
                        host position index position))
          (push (claude-code-ide-zmx--metadata-validate-record
                 host directory kind common project worktree branch diagnostic)
                records)
          (setq position (1+ position)))))))

(defun claude-code-ide-zmx--metadata-failure (host outcome)
  "Return a corrective error string for HOST's metadata OUTCOME."
  (cond
   ((plist-get outcome :overflow)
    (format "Host %s metadata response exceeded %d bytes"
            host claude-code-ide-zmx--metadata-max-stdout-bytes))
   ((plist-get outcome :timeout) (format "Host %s timed out running the metadata probe" host))
   ((plist-get outcome :cancelled) (format "Host %s cancelled the metadata probe" host))
   (t (let ((detail (string-trim (or (plist-get outcome :stderr) ""))))
        (format "Host %s metadata probe failed (status %s)%s" host (plist-get outcome :status)
                (if (string-empty-p detail) "" (format ": %s" detail)))))))

(defun claude-code-ide-zmx--query-remote-metadata (host directories callback &optional name)
  "Query HOST for Git metadata of DIRECTORIES and return the owned process.
Reject the request before dispatch, as a `user-error', when HOST is
unsafe or unconfigured, DIRECTORIES has more than
`claude-code-ide-zmx--metadata-max-directories' entries, any entry is
not an absolute path without control characters, or the resulting
command exceeds `claude-code-ide-zmx--metadata-max-command-bytes'.
This adapter never filters or reindexes DIRECTORIES: a passing batch
dispatches every entry together, and only the remote probe may
report an individual directory as an `error' wire record.

Call CALLBACK once with :host, :operation \"git-metadata\", :process,
:status, :stdout, :stderr, :cancelled, :timeout, and either :records
\(a list of plists from `claude-code-ide-zmx--parse-metadata', ordered
like DIRECTORIES\) on success, or :error \(a string\) on failure.
NAME optionally identifies this request."
  (claude-code-ide-zmx--validate-host host)
  (unless (<= (length directories) claude-code-ide-zmx--metadata-max-directories)
    (user-error "Host %s metadata request has too many directories: %d"
                host (length directories)))
  (dolist (directory directories)
    (unless (claude-code-ide-zmx--valid-directory-p directory)
      (user-error "Host %s metadata request has an invalid directory: %S"
                  host directory)))
  (let ((command (claude-code-ide-zmx--metadata-command directories)))
    (unless (<= (string-bytes command) claude-code-ide-zmx--metadata-max-command-bytes)
      (user-error "Host %s metadata request command is too large: %d bytes"
                  host (string-bytes command)))
    (claude-code-ide-zmx--run-remote-command
     host "git-metadata" command
     (lambda (outcome)
       (funcall
        callback
        (if (and (not (plist-get outcome :overflow))
                 (claude-code-ide-zmx--remote-request-ok-p outcome))
            (condition-case err
                (append outcome
                        (list :records (claude-code-ide-zmx--parse-metadata
                                        host directories (plist-get outcome :stdout))))
              (user-error (append outcome (list :error (error-message-string err)))))
          (append outcome (list :error (claude-code-ide-zmx--metadata-failure host outcome))))))
     name 'no-conversion claude-code-ide-zmx--metadata-max-stdout-bytes)))

(defvar claude-code-ide-zmx--pending-name nil
  "zmx session name for the terminal being created, or nil.
Let-bound around terminal creation by the session layer.")

(defvar claude-code-ide-zmx--pending-attach-only nil
  "Non-nil when the pending zmx launch reattaches without a command.
Let-bound together with `claude-code-ide-zmx--pending-name'.")

;;; Subprocess plumbing

(defun claude-code-ide-zmx--ensure ()
  "Signal a `user-error' unless the zmx executable is available."
  (unless (executable-find claude-code-ide-zmx-program)
    (user-error "Cannot find `%s'; install zmx or customize `claude-code-ide-zmx-program'"
                claude-code-ide-zmx-program)))

(defun claude-code-ide-zmx--call (&rest args)
  "Run zmx with ARGS and return trimmed stdout.
Signal an error when zmx exits nonzero."
  (let ((default-directory (if (file-directory-p default-directory)
                               default-directory
                             temporary-file-directory)))
    (with-temp-buffer
      (let ((status (apply #'call-process claude-code-ide-zmx-program
                           nil t nil args)))
        (unless (eq status 0)
          (error "zmx %s failed (%s): %s"
                 (string-join args " ") status
                 (string-trim (buffer-string))))
        (string-trim (buffer-string))))))

;;; Listing

(defun claude-code-ide-zmx--parse-list-line (line)
  "Parse a tab-separated key=value LINE from `zmx list' into a plist.
A leading `→ ' marks the caller's own session and is dropped.
Return nil for lines without a name field."
  (let (plist)
    (dolist (field (split-string (string-trim (string-remove-prefix "→ " (string-trim line)))
                                 "\t" t))
      (when (string-match "\\`\\([^=]+\\)=\\(.*\\)\\'" field)
        (setq plist (plist-put plist
                               (intern (concat ":" (match-string 1 field)))
                               (match-string 2 field)))))
    ;; zmx 0.8 replaced start_dir with cwd=file://HOST/PATH.
    (when-let* ((cwd (and (not (plist-get plist :start_dir)) (plist-get plist :cwd)))
                (path (and (string-match "\\`file://[^/]*\\(/.*\\)\\'" cwd)
                           (match-string 1 cwd)))
                ((string-match-p "\\`\\(?:[^%]\\|%[[:xdigit:]][[:xdigit:]]\\)*\\'" path))
                (decoded (claude-code-ide-zmx--metadata-utf8
                          (url-unhex-string (encode-coding-string path 'utf-8) t)))
                ((claude-code-ide-zmx--valid-directory-p decoded)))
      (setq plist (plist-put plist :start_dir decoded)))
    (and (plist-get plist :name) plist)))

(defun claude-code-ide-zmx-list-sessions ()
  "Return active zmx sessions as plists with at least :name.
Detailed rows also carry :start_dir, :cmd, :pid, and friends.
Older zmx builds that print bare names yield name-only plists."
  (delq nil
        (mapcar (lambda (line)
                  (or (claude-code-ide-zmx--parse-list-line line)
                      (let ((name (string-trim line)))
                        (and (not (string-empty-p name))
                             (not (string-prefix-p "no sessions found" name))
                             (list :name name)))))
                (split-string (claude-code-ide-zmx--call "list") "\n" t))))

(defun claude-code-ide-zmx-session-names ()
  "Return the names of active local zmx sessions.
Signal an error when zmx is missing or its list fails."
  (mapcar (lambda (entry) (plist-get entry :name))
          (claude-code-ide-zmx-list-sessions)))

(defun claude-code-ide-zmx-session-pid (name)
  "Return the agent pid of zmx session NAME as an integer, or nil.
The pid is the direct child of the zmx server, which is the agent
command itself when the session was created without a shell wrapper."
  (when-let* ((entry (seq-find (lambda (entry)
                                 (equal (plist-get entry :name) name))
                               (claude-code-ide-zmx-list-sessions)))
              (pid (plist-get entry :pid)))
    (string-to-number pid)))

;;; Naming

(defun claude-code-ide-zmx--sanitize (name)
  "Return NAME lowercased with non-alphanumeric runs collapsed to `-'."
  (string-trim (replace-regexp-in-string "[^a-z0-9]+" "-" (downcase name)) "-" "-"))

(defun claude-code-ide-zmx--offer-prefix (cli-type directory)
  "Return the zmx name prefix for CLI-TYPE sessions in DIRECTORY."
  (format "%s%s-%s-"
          claude-code-ide-zmx-session-prefix
          cli-type
          (claude-code-ide-zmx--sanitize
           (file-name-nondirectory (directory-file-name directory)))))

(defun claude-code-ide-zmx-session-name (cli-type directory session-id)
  "Return the zmx session name for CLI-TYPE, DIRECTORY, and SESSION-ID.
The unique suffix reuses the random tail of SESSION-ID."
  (concat (claude-code-ide-zmx--offer-prefix cli-type directory)
          (car (last (split-string session-id "-")))))

(defun claude-code-ide-zmx--eligible-sessions (cli-type directory live-names &optional orphans-only)
  "Return names of zmx sessions for CLI-TYPE in DIRECTORY, excluding LIVE-NAMES.
A session is eligible when its name carries the generated offer
prefix, or when its start_dir is DIRECTORY and its command runs the
same agent CLI (sessions started outside Emacs).  LIVE-NAMES are zmx
names already attached in this Emacs instance.  With ORPHANS-ONLY,
keep only sessions zmx reports as having zero attached clients; rows
without a clients field (older zmx builds that print bare names) are
dropped."
  (let ((prefix (claude-code-ide-zmx--offer-prefix cli-type directory))
        (dir (file-name-as-directory (expand-file-name directory))))
    (mapcar (lambda (session) (plist-get session :name))
            (seq-filter
             (lambda (session)
               (let ((name (plist-get session :name))
                     (start-dir (plist-get session :start_dir)))
                 (and (not (member name live-names))
                      (or (not orphans-only)
                          (equal (plist-get session :clients) "0"))
                      (or (string-prefix-p prefix name)
                          (and start-dir
                               (equal (file-name-as-directory
                                       (expand-file-name start-dir))
                                      dir)
                               (let ((cli (claude-code-ide-zmx-infer-cli-command
                                           (plist-get session :cmd))))
                                 (and cli
                                      (eq (claude-code-ide--cli-type-for-command cli)
                                          cli-type))))))))
             (claude-code-ide-zmx-list-sessions)))))

;;; Command wrapping

(defconst claude-code-ide-zmx--attach-guard "false"
  "Command given to stock `zmx attach' when adopting an existing session.
Stock zmx ignores the command when the session exists and only uses
it when creating one.  If the target vanished between discovery and
attach, zmx creates a session running `false', which exits at once,
so no shell or Agent is left behind and the client exits nonzero.")

(defun claude-code-ide-zmx--attach-args (name)
  "Return stock zmx arguments adopting existing session NAME without creation."
  (list "attach" name claude-code-ide-zmx--attach-guard))

(defconst claude-code-ide-zmx--client-environment-name "CLAUDE_CODE_IDE_CLIENT"
  "Tracked zmx environment entry identifying one terminal attachment.")

(defun claude-code-ide-zmx--client-command (args marker &optional directory)
  "Build a remote zmx client with ARGS, attachment MARKER, and DIRECTORY.
Extend the effective tracking list after login-shell initialization.
An unset list uses the stock zmx 0.8.1 defaults."
  (unless (and (claude-code-ide-zmx--valid-argument-p marker)
               (not (string-empty-p marker)))
    (user-error "The remote attachment marker is invalid"))
  (concat
   "ZMX_TRACK_ENV=${ZMX_TRACK_ENV-DISPLAY,SSH_AUTH_SOCK,SSH_AGENT_PID,SSH_CONNECTION,WINDOWID,XAUTHORITY,KITTY_LISTEN_ON,KITTY_PID,KITTY_WINDOW_ID}\n"
   "export ZMX_TRACK_ENV=\"${ZMX_TRACK_ENV:+${ZMX_TRACK_ENV},}"
   claude-code-ide-zmx--client-environment-name "\"\n"
   (claude-code-ide-zmx--exec-command
    "env"
    (append '("-u" "ZMX_SESSION" "-u" "ZMX_SESSION_PREFIX")
            (list (concat claude-code-ide-zmx--client-environment-name "=" marker)
                  "zmx")
            args)
    directory)))

(defun claude-code-ide-zmx--terminal-command (host command)
  "Return a local shell command running remote COMMAND on HOST in a terminal.
Try mosh first when `claude-code-ide-mosh-hosts' selects HOST and this
machine has mosh.  A mosh error then runs the SSH command, which is
safe because `zmx attach' adopts a session that mosh already made."
  (let ((ssh (mapconcat #'claude-code-ide-zmx--quote
                        (append '("ssh" "-t") claude-code-ide-zmx--ssh-options
                                (list host command))
                        " "))
        (mosh (and (or (eq claude-code-ide-mosh-hosts t)
                       (member host claude-code-ide-mosh-hosts))
                   (executable-find "mosh"))))
    (if (not mosh)
        ssh
      (concat
       "MOSH_TITLE_NOPREFIX=1 "
       (mapconcat #'claude-code-ide-zmx--quote
                  (list mosh
                        (concat "--ssh="
                                (mapconcat #'claude-code-ide-zmx--quote
                                           (cons "ssh" claude-code-ide-zmx--ssh-options)
                                           " "))
                        host "--" "sh" "-c" command)
                  " ")
       " || " ssh))))

(defun claude-code-ide-zmx--remote-attach-command (host name marker)
  "Build an interactive terminal command adopting existing session NAME on HOST."
  (claude-code-ide-zmx--validate-host host)
  (claude-code-ide-zmx--validate-name name)
  (claude-code-ide-zmx--terminal-command
   host (claude-code-ide-zmx--client-command
         (claude-code-ide-zmx--attach-args name) marker)))

(defun claude-code-ide-zmx--remote-create-command
    (host directory name executable args marker
          &optional shell shell-args environment)
  "Build an interactive terminal command creating and attaching NAME on HOST."
  (claude-code-ide-zmx--validate-host host)
  (unless (claude-code-ide-zmx--valid-directory-p directory)
    (user-error "Remote project directory must be absolute path text"))
  (claude-code-ide-zmx--validate-name name)
  (unless (and (claude-code-ide-zmx--valid-argument-p executable)
               (not (string-empty-p executable))
               (not (string-prefix-p "-" executable))
               (proper-list-p args)
               (cl-every #'claude-code-ide-zmx--valid-argument-p args))
    (user-error "The remote Agent executable or argument list is invalid"))
  (unless
      (or (and (null shell) (null shell-args))
          (and (claude-code-ide-zmx--valid-directory-p shell)
               (consp shell-args)
               (proper-list-p shell-args)
               (cl-every #'claude-code-ide-zmx--valid-argument-p shell-args)))
    (user-error "The remote shell executable or argument list is invalid"))
  (setq environment
        (claude-code-ide-zmx--copy-environment environment))
  (let ((command
         (claude-code-ide-zmx--client-command
          (append (list "attach" name executable) args) marker directory)))
    (claude-code-ide-zmx--terminal-command
     host (claude-code-ide-zmx--login-command
           command shell shell-args environment))))

(defun claude-code-ide-zmx-wrap-command (name &optional cmd)
  "Return a shell command attaching to zmx session NAME.
With CMD, preserve ordinary local creation.  Without CMD, adopt the
existing session only; see `claude-code-ide-zmx--attach-guard'."
  (if cmd
      (combine-and-quote-strings
       (append (list "env" "-u" "ZMX_SESSION" claude-code-ide-zmx-program "attach" name)
               (split-string-and-unquote cmd)))
    (claude-code-ide-zmx--validate-name name)
    (claude-code-ide-zmx--ensure)
    (mapconcat #'claude-code-ide-zmx--quote
               (append (list "env" "-u" "ZMX_SESSION" "-u" "ZMX_SESSION_PREFIX"
                             claude-code-ide-zmx-program)
                       (claude-code-ide-zmx--attach-args name))
               " ")))

;;; Remote discovery

(defconst claude-code-ide-zmx--no-sessions-diagnostic "no sessions found"
  "Prefix zmx prints on `list' when the destination has no sessions.")

(defun claude-code-ide-zmx--no-sessions-line-p (text)
  "Return non-nil if TEXT is the known empty-list diagnostic."
  (string-match-p "\\`no sessions found\\(?: in [^\n\r]+\\)?\\'"
                  (string-trim (or text ""))))

(defun claude-code-ide-zmx--parse-remote-list (host stdout stderr)
  "Parse HOST's detailed `zmx list' STDOUT into named candidate plists.
Reuse `claude-code-ide-zmx--parse-list-line' for each line and add
:host to every
candidate.  STDERR supplies the known empty-list diagnostic when
STDOUT itself carries no rows.  Signal a `user-error' when STDOUT is
empty without that diagnostic, or when a line does not fit the shared
parser.  An unsupported candidate name becomes that row's own :error
instead of invalidating the rest of the response."
  (let ((lines (split-string (or stdout "") "\n" t)))
    (cond
     ((and (= (length lines) 1) (claude-code-ide-zmx--no-sessions-line-p (car lines)))
      nil)
     ((and (null lines) (claude-code-ide-zmx--no-sessions-line-p stderr))
      nil)
     ((null lines)
      (user-error "Host %s `zmx list' returned no output" host))
     (t
      (mapcar
       (lambda (line)
         (let* ((fields (split-string (string-remove-prefix "→ " (string-trim line)) "\t"))
                (name-fields (seq-filter (lambda (field) (string-prefix-p "name=" field))
                                         fields))
                (entry (and (= (length name-fields) 1)
                            (seq-every-p
                             (lambda (field) (string-match-p "\\`[^=\t]+=[^\t]*\\'" field))
                             fields)
                            (claude-code-ide-zmx--parse-list-line line))))
           (unless entry
             (user-error "Host %s `zmx list' returned an unsupported response: %s"
                         host (string-trim line)))
           (setq entry (plist-put entry :name (substring (car name-fields) 5)))
           (setq entry (plist-put entry :host host))
           (if (or (plist-get entry :error)
                   (claude-code-ide-zmx--valid-name-p (plist-get entry :name)))
               entry
             (plist-put entry :error "unsupported session name"))))
       lines)))))

(defun claude-code-ide-zmx--remote-request-ok-p (outcome)
  "Return non-nil when OUTCOME is a clean, uncancelled zero exit."
  (and (eql (plist-get outcome :status) 0)
       (not (plist-get outcome :cancelled))
       (not (plist-get outcome :timeout))))

(defun claude-code-ide-zmx--remote-request-failure (host what outcome)
  "Return a corrective error string for HOST's WHAT request from OUTCOME."
  (cond
   ((plist-get outcome :timeout) (format "Host %s timed out running zmx %s" host what))
   ((plist-get outcome :cancelled) (format "Host %s cancelled zmx %s" host what))
   (t (let ((detail (string-trim (or (plist-get outcome :stderr) ""))))
        (format "Host %s zmx %s failed (status %s)%s" host what (plist-get outcome :status)
                (if (string-empty-p detail) "" (format ": %s" detail)))))))

(defun claude-code-ide-zmx--discovery-outcome (outcome &rest extra)
  "Return a discovery-facing plist copying host/status/stdout/stderr from OUTCOME.
Append EXTRA properties, such as :sessions or :error."
  (append (list :host (plist-get outcome :host) :status (plist-get outcome :status)
                :stdout (plist-get outcome :stdout) :stderr (plist-get outcome :stderr))
          extra))

(defun claude-code-ide-zmx--discovery-list-result (host list-outcome)
  "Resolve HOST's LIST-OUTCOME into a discovery result plist."
  (if (not (claude-code-ide-zmx--remote-request-ok-p list-outcome))
      (claude-code-ide-zmx--discovery-outcome
       list-outcome
       :error (claude-code-ide-zmx--remote-request-failure host "list" list-outcome))
    (condition-case err
        (claude-code-ide-zmx--discovery-outcome
         list-outcome
         :sessions (claude-code-ide-zmx--parse-remote-list
                    host (plist-get list-outcome :stdout)
                    (plist-get list-outcome :stderr)))
      (user-error
       (claude-code-ide-zmx--discovery-outcome
        list-outcome :error (error-message-string err))))))

(defun claude-code-ide-zmx-discover-remote (host callback)
  "Discover HOST's existing zmx sessions and call CALLBACK once.
Run a detailed `zmx list' with control semantics and return the
control process.  CALLBACK receives a plist with :host, :status,
:stdout, :stderr, and either :sessions or :error."
  (claude-code-ide-zmx--call-remote
   host '("list")
   (lambda (list-outcome)
     (funcall callback (claude-code-ide-zmx--discovery-list-result host list-outcome)))
   (format "claude-code-ide-remote-list-%s" host)))

;;; Adoption support

(defun claude-code-ide-zmx-infer-cli-command (cmd)
  "Return the agent CLI command matching zmx CMD string, or nil.
Skips shell wrapper words (command, exec, env, nohup) and VAR=value
assignments, then matches the base name of the first real word against
`claude-code-ide-agent-definitions' and `claude-code-ide-cli-path'."
  (when (and cmd (not (string-empty-p (string-trim cmd))))
    (let* ((words (seq-drop-while
                   (lambda (word)
                     (or (member word '("command" "exec" "env" "nohup"))
                         (string-match-p "\\`[A-Za-z_][A-Za-z0-9_]*=" word)))
                   (split-string-and-unquote cmd)))
           (head (and words (file-name-nondirectory (car words)))))
      (when head
        (or (car (member head (mapcar #'cdr claude-code-ide-agent-definitions)))
            (and (equal head (file-name-nondirectory claude-code-ide-cli-path))
                 claude-code-ide-cli-path))))))

;;; Control

(defun claude-code-ide-zmx-kill (name)
  "Kill zmx session NAME."
  (claude-code-ide-zmx--ensure)
  (claude-code-ide-zmx--call "kill" name))

(defun claude-code-ide-zmx--strip-one-trailing-newline (text)
  "Return TEXT with at most one trailing newline removed, verbatim otherwise."
  (if (string-suffix-p "\n" text) (substring text 0 -1) text))

(defun claude-code-ide-zmx--stop-kill-ack-p (name outcome)
  "Return non-nil when OUTCOME is the exact `killed session NAME' reply."
  (and (claude-code-ide-zmx--remote-request-ok-p outcome)
       (equal (claude-code-ide-zmx--strip-one-trailing-newline
               (or (plist-get outcome :stdout) ""))
              (format "killed session %s" name))))

(defun claude-code-ide-zmx--short-list-names (stdout stderr)
  "Return session names from a `zmx list --short' STDOUT.
Preserve exact leading and trailing whitespace in each name.  Stock
zmx prints nothing for an empty list, so blank STDOUT is an empty
result unless STDERR carries text other than the known empty-list
diagnostic (see `claude-code-ide-zmx--no-sessions-line-p')."
  (or (split-string (or stdout "") "\n" t)
      (if (or (string-empty-p (string-trim (or stderr "")))
              (claude-code-ide-zmx--no-sessions-line-p stderr))
          nil
        (user-error "zmx list --short failed: %s" (string-trim stderr)))))

(defun claude-code-ide-zmx-require-remote-session (host name &optional request-name)
  "Require existing session NAME on HOST before starting an attach client.
REQUEST-NAME identifies the pending request.  Use the control transport's
thirty-second deadline, and cancel its process if the user quits."
  (claude-code-ide-zmx--validate-name name)
  (let (outcome process)
    (unwind-protect
        (progn
          (setq process
                (claude-code-ide-zmx--call-remote
                 host '("list" "--short")
                 (lambda (result) (setq outcome result)) request-name))
          (while (not outcome)
            (accept-process-output nil 0.1))
          (unless (claude-code-ide-zmx--remote-request-ok-p outcome)
            (user-error "%s" (claude-code-ide-zmx--remote-request-failure
                              host "list --short" outcome)))
          (unless (member name (claude-code-ide-zmx--short-list-names
                                (plist-get outcome :stdout)
                                (plist-get outcome :stderr)))
            (user-error "Cannot attach %s on %s. The remote session no longer exists"
                        name host)))
      (when (process-live-p process)
        (delete-process process)))))

(defun claude-code-ide-zmx--require-input-leader (host name marker)
  "Require this attachment's MARKER to own input for NAME on HOST.
Use a read-only control request.  Quit cancels only that request."
  (unless (and (stringp marker) (not (string-empty-p marker)))
    (user-error "This attachment has no input marker. Reattach this Session before another image paste"))
  (claude-code-ide-zmx--validate-name name)
  (let (outcome process)
    (unwind-protect
        (progn
          (setq process
                (claude-code-ide-zmx--call-remote
                 host (list "print-env" name claude-code-ide-zmx--client-environment-name)
                 (lambda (result) (setq outcome result))))
          (while (not outcome)
            (accept-process-output nil 0.1))
          (unless (claude-code-ide-zmx--remote-request-ok-p outcome)
            (user-error "Cannot verify input ownership. Check the connection and stock zmx support before another paste: %s"
                        (claude-code-ide-zmx--remote-request-failure host "print-env" outcome)))
          (unless (equal marker (string-trim (plist-get outcome :stdout)))
            (user-error "Another client owns input, or its owner is unavailable. Type in this Session first, then paste again")))
      (when (process-live-p process)
        (delete-process process)))))

(defun claude-code-ide-zmx--list-absence-check (host name outcome)
  "Return t when NAME is confirmed absent from HOST's short-list OUTCOME.
Return a failure string describing what went wrong otherwise.
An empty list counts as absent, so a host with no sessions verifies
an exit as well as one that no longer lists NAME."
  (if (not (claude-code-ide-zmx--remote-request-ok-p outcome))
      (claude-code-ide-zmx--remote-request-failure host "list --short" outcome)
    (condition-case err
        (if (member name (claude-code-ide-zmx--short-list-names
                          (plist-get outcome :stdout) (plist-get outcome :stderr)))
            (format "%s is still listed on host %s" name host)
          t)
      (user-error (error-message-string err)))))

(defun claude-code-ide-zmx-stop-remote (host name callback &optional request-name)
  "Kill zmx session NAME on HOST and verify it is gone before confirming.
Validate HOST and NAME, then send one `kill NAME' without `--force'.
Require the exact `killed session NAME' acknowledgment, preserving
every character of NAME, before issuing one `list --short'
verification; never retry the kill.  Return the initial kill process.

Call CALLBACK exactly once, even if a stale reply repeats or a
callback in the chain throws, with :host, :name, :request (the
initial kill process), and either :verified t or :error a string
explaining why Stop is unconfirmed and what to do about it.

REQUEST-NAME names both requests; it defaults to a host-scoped name.
The kill process releases that name on exit, so the later
verification process can reuse it exactly, letting a caller find
whichever phase is currently pending under one stable process name.
Both processes carry a `cci-operation' property of `stop' and a
`cci-request' property naming the initial kill process, so a caller
can recover that ownership token from either phase alone."
  (claude-code-ide-zmx--validate-host host)
  (claude-code-ide-zmx--validate-name name)
  (let ((req-name (or request-name (format "claude-code-ide-remote-stop-%s" host)))
        (done nil)
        kill-process)
    (cl-labels
        ((finish
           (result)
           (unless done
             (setq done t)
             (condition-case err
                 (funcall callback result)
               (error (message "Remote Stop callback for %s on %s failed: %s"
                               name host (error-message-string err))))))
         (unconfirmed
           (reason)
           (finish (list :host host :name name :request kill-process
                         :error (format (concat "Stop for %s on host %s is unconfirmed (%s). "
                                                "Check `zmx list' on %s. Retry Stop only if the target remains.")
                                        name host reason host))))
         (phase2-callback
           (list-outcome)
           (condition-case err
               (let ((check (claude-code-ide-zmx--list-absence-check host name list-outcome)))
                 (if (eq check t)
                     (finish (list :host host :name name :request kill-process :verified t))
                   (unconfirmed check)))
             (error (unconfirmed (error-message-string err)))))
         (phase1-callback
           (outcome)
           (condition-case err
               (if (not (claude-code-ide-zmx--stop-kill-ack-p name outcome))
                   (unconfirmed
                    (if (claude-code-ide-zmx--remote-request-ok-p outcome)
                        "zmx did not confirm killing the exact target"
                      (claude-code-ide-zmx--remote-request-failure host "kill" outcome)))
                 (let ((list-process
                        (claude-code-ide-zmx--call-remote
                         host '("list" "--short") #'phase2-callback req-name)))
                   (process-put list-process 'cci-operation 'stop)
                   (process-put list-process 'cci-request kill-process)))
             (error (unconfirmed (error-message-string err))))))
      (condition-case err
          (setq kill-process
                (claude-code-ide-zmx--call-remote
                 host (list "kill" name) #'phase1-callback req-name))
        (error (unconfirmed (format "cannot start kill: %s" (error-message-string err)))))
      (when kill-process
        (process-put kill-process 'cci-operation 'stop)
        (process-put kill-process 'cci-request kill-process))
      kill-process)))

(defun claude-code-ide-zmx--title-value (title)
  "Return TITLE encoded as a zmx-safe label value, or nil."
  (when title
    (let ((value (string-trim
                  (replace-regexp-in-string
                   "[^a-zA-Z0-9._-]+" "_" title)
                  "_+" "_+")))
      (unless (string-empty-p value)
        value))))

(defun claude-code-ide-zmx-set-title (name title)
  "Set the `title' label of zmx session NAME to TITLE, asynchronously.
zmx label values only accept [a-zA-Z0-9-_.], so every other character
run is encoded as one `_'.  Fire-and-forget: errors are ignored."
  (when-let* ((name)
              (value (claude-code-ide-zmx--title-value title)))
    (ignore-errors
      (start-process "claude-code-ide-zmx-set-title" nil
                     claude-code-ide-zmx-program "set" name
                     (concat "title=" value)))))

(provide 'claude-code-ide-zmx)
;;; claude-code-ide-zmx.el ends here
