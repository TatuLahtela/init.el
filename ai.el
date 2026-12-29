;;; ai.el --- agent-shell permissions and notifications  -*- lexical-binding: t -*-
;;
;; Declarative auto-allow / auto-deny for agent-shell permission requests,
;; plus spoken notifications when a session needs you.
;;
;; Adapted from jcubic's dotfiles (emacs/config/ai.el):
;;   https://github.com/jcubic/dotfiles/blob/master/emacs/config/ai.el
;; Changes from the original:
;;   - own `my-agent-perm-' prefix (no clashes with agent-shell internals)
;;   - matches on the tool call's rawInput (command / file_path / url) when
;;     present, falling back to parsing the title
;;   - strict default policy: read-only commands only, no `execute "*"'
;;   - commands with substitution ($, `...`, <(...)) or write-capable
;;     flags are never auto-allowed ($? $$ $# are fine); output redirects
;;     (> >> 2> &>) are allowed only into write-allowed paths
;;   - any token that looks like a path (contains `/') is checked, and `cd'
;;     inside a compound command moves the directory paths are resolved in
;;   - notifications use `say' on macOS, spd-say / espeak-ng / espeak on Linux
;;
;; Debug: (setq my-agent-perm-debug t) and watch *Messages*.

(require 'seq)
(require 'map)
(require 'subr-x)
(require 'cl-lib)

;;; ------------------------------------------------------------------------
;;; Policy
;;; ------------------------------------------------------------------------
;;
;; Kinds: read (also search), write (also edit), execute, fetch, mcp.
;; Path patterns: "/" = session cwd, "//x" = literal absolute path /x,
;;   "~/x" = home-relative.  Trailing "/" = directory (prefix match).
;; Command / URL patterns: "*" = everything, trailing "*" = prefix,
;;   otherwise exact.
;; Order: deny (auto-reject) -> allow (auto-approve) -> dialog.
;; A command that matches `ask' is only auto-allowed by a specific
;; (non-"*") allow pattern.

(defconst my-agent-perm-policy
  '((allow
     (read . ("/" "~/.emacs.d/" "~/.claude/" "//tmp/"))
     (write . ("/" "//tmp/"))
     (execute . ("mkdir" "pwd" "ls" "ls *" "cat *" "head *" "tail *" "wc *"
                 "grep *" "rg *" "which *" "file *" "stat *" "diff *"
                 "echo *" "tree" "tree *" "sed *"
                 "cp *" "mv *" "rm *" "rmdir *" "touch *" "mkdir *"
                 "git status" "git status *" "git diff" "git diff *" "git add"
                 "git log" "git log *" "git show" "git show *"
                 "git blame *" "git rev-parse *" "git ls-files" "git ls-files *"
                 "git grep *" "git remote -v"
                 "git branch" "git branch -a" "git branch -v" "git branch -vv"
                 "git branch --show-current"))
     (mcp . ("agent-ui"))
     (fetch . ()))
    (deny
     (execute . ()))
    (ask
     (execute . ("sudo *" "ssh *"))
     (mcp . ())))
  "Permission policy for `my-agent-perm-responder'.")

(defconst my-agent-perm-project-policies
  '(("~/git/Helen/odl/"
     (allow (execute . ("make" "make *"
                        ". .venv/bin/activate" "source .venv/bin/activate"
                        ". ../.venv/bin/activate" "source ../.venv/bin/activate"
                        "alembic" "alembic *" "mdformat *" "gh pr *" "uvx *"
                        "docker compose *" "docker ps" "docker ps *" "git grep *"
                        "docker logs *" "docker exec *" "docker inspect *"
                        "pytest" "pytest *" ".venv/bin/pytest" ".venv/bin/pytest *"
                        "python -m pytest" "python -m pytest *"
                        "python3 -m pytest" "python3 -m pytest *"
                        "dotenv run -- pytest *" "dotenv run -- .venv/bin/pytest *"
                        "ruff *" ".venv/bin/ruff *" "sqlfluff *" ".venv/bin/sqlfluff *"
                        "ty *" ".venv/bin/ty *"))))
    ;; ("~/projects/my-node-app/"
    ;;  (allow (execute . ("npm test" "npm run lint" "npx tsc *"))
    ;;         (fetch . ("https://registry.npmjs.org/*"))))
    )
  "Extra rules per project: alist of (DIR . POLICY).
POLICY has the same shape as `my-agent-perm-policy'.  Every entry
whose DIR contains the session directory has its pattern lists
appended to the base policy (so it can add allows, denies and asks,
not remove base ones).  Kept here, not in the project, so a repo
cannot grant itself permissions.")

(defun my-agent-perm--merge (base extra)
  "Return BASE policy with EXTRA's pattern lists appended."
  (let ((result (copy-tree base)))
    (pcase-dolist (`(,section . ,kinds) extra)
      (let ((sec (or (assq section result)
                     (car (push (list section) result)))))
        (pcase-dolist (`(,kind . ,patterns) kinds)
          (let ((cell (assq kind (cdr sec))))
            (if cell
                (setcdr cell (append (cdr cell) patterns))
              (setcdr sec (cons (cons kind patterns) (cdr sec))))))))
    result))

(defun my-agent-perm-effective-policy (cwd)
  "Base policy merged with every project policy covering CWD."
  (let ((policy my-agent-perm-policy)
        (dir (file-name-as-directory (file-truename cwd))))
    (pcase-dolist (`(,root . ,extra) my-agent-perm-project-policies)
      (when (string-prefix-p (file-name-as-directory (file-truename root)) dir)
        (setq policy (my-agent-perm--merge policy extra))))
    policy))

(defvar my-agent-perm-debug nil
  "When non-nil, log every permission check to *Messages*.")

;;; ------------------------------------------------------------------------
;;; Speech notifications (macOS + Linux)
;;; ------------------------------------------------------------------------

(defvar my-agent-speak-command
  (cond ((and (eq system-type 'darwin) (executable-find "say")) '("say"))
        ((file-executable-p (expand-file-name "~/.local/bin/say"))
         (list (expand-file-name "~/.local/bin/say"))) ; piper-tts wrapper
        ((executable-find "spd-say") '("spd-say"))
        ((executable-find "espeak-ng") '("espeak-ng"))
        ((executable-find "espeak") '("espeak")))
  "Command (list of program and args) the message is appended to, or nil.")

(defun my-agent-speak (msg)
  "Speak MSG, or fall back to `message' when no speech command exists."
  (if my-agent-speak-command
      (apply #'start-process "agent-shell-speak" nil
             (append my-agent-speak-command (list msg)))
    (message "%s" msg)))

(defun my-agent--buffer-focused-p (buffer)
  "Non-nil if BUFFER is shown in a frame that has input focus."
  (seq-some (lambda (frame)
              (and (frame-focus-state frame)
                   (get-buffer-window buffer frame)))
            (frame-list)))

(defun my-agent--session-name ()
  (file-name-nondirectory (directory-file-name (agent-shell-cwd))))

(defun my-agent-announce (fmt)
  "Speak FMT (with %s = session dir) unless the current shell is in view."
  (unless (my-agent--buffer-focused-p (current-buffer))
    (my-agent-speak (format fmt (my-agent--session-name)))))

(defun my-agent-subscribe-turn-complete ()
  "Announce when this shell's turn completes."
  (agent-shell-subscribe-to
   :shell-buffer (current-buffer)
   :event 'turn-complete
   :on-event (lambda (_event) (my-agent-announce "Agent %s is done"))))

(add-hook 'agent-shell-mode-hook #'my-agent-subscribe-turn-complete)

;;; ------------------------------------------------------------------------
;;; Shell parsing (quote- and heredoc-aware)
;;; ------------------------------------------------------------------------

(defconst my-agent-perm--token-re
  "\\(?:\"[^\"\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^\"\\\\]*\\)*\"\\|'[^'\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^'\\\\]*\\)*'\\|`[^`\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^`\\\\]*\\)*`\\|\\(?:\\\\[[:space:]]\\|[^[:space:]]\\)\\)+"
  "A shell token: a quoted string or a run of non-space characters.")

(defconst my-agent-perm--quoted-re
  "\\(?:\"[^\"\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^\"\\\\]*\\)*\"\\|'[^'\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^'\\\\]*\\)*'\\|`[^`\\\\]*\\(?:\\\\\\(?:.\\|\n\\)[^`\\\\]*\\)*`\\)"
  "A double-, single- or back-quoted string.")

(defconst my-agent-perm--heredoc-re
  (concat "<<-?[ \t]*['\"]?"
          "\\([A-Za-z_][A-Za-z0-9_]*\\)"
          "['\"]?[^\n]*"
          "\n\\(?:.\\|\n\\)*?"
          "\n[ \t]*\\1[ \t]*$")
  "A heredoc from its `<<' operator through the terminator line.")

(defun my-agent-perm--strip-heredocs (command)
  "Drop heredoc bodies from COMMAND, keeping the `<<DELIM' line."
  (replace-regexp-in-string
   my-agent-perm--heredoc-re
   (lambda (m) (save-match-data (substring m 0 (string-match "\n" m))))
   command t t))

(defun my-agent-perm--mask (command re)
  "Replace matches of RE in COMMAND with equal-length filler."
  (replace-regexp-in-string
   re (lambda (m) (save-match-data (make-string (length m) ?x)))
   command t t))

(defun my-agent-perm--tokenize (command)
  "Split COMMAND into shell tokens, keeping quoted strings intact."
  (let ((str (my-agent-perm--strip-heredocs command))
        (re (concat "[[:space:]]*\\(" my-agent-perm--token-re "\\)"))
        (start 0) tokens)
    (while (and (< start (length str)) (string-match re str start))
      (push (match-string 1 str) tokens)
      (setq start (match-end 0)))
    (nreverse tokens)))

(defun my-agent-perm--split (command)
  "Split COMMAND on ; && || | & and newlines outside quotes and heredocs."
  (let* ((stripped (my-agent-perm--strip-heredocs command))
         (masked (my-agent-perm--mask stripped my-agent-perm--quoted-re))
         (start 0) (pos 0) subs)
    (while (string-match "[;|&\n]+" masked pos)
      (let ((mb (match-beginning 0)) (me (match-end 0)))
        (let ((sub (string-trim (substring stripped start mb))))
          (unless (string-empty-p sub) (push sub subs)))
        (setq start me pos me)))
    (let ((sub (string-trim (substring stripped start))))
      (unless (string-empty-p sub) (push sub subs)))
    (nreverse subs)))

(defconst my-agent-perm--safe-redir-re
  "[ \t]*[0-9]*>>?[ \t]*/dev/null\\|[ \t]*[0-9]*>&[0-9]"
  "Redirections that cannot write files: to /dev/null or between fds.")

(defconst my-agent-perm--file-redir-re
  "\\(?:&\\|[0-9]*\\)>>?|?[ \t]*\\([^][ \t\n;&|<>(){}*?$`]+\\)"
  "An output redirection to a file; group 1 is the target.
Match it against a command whose quoted strings are masked, so quoted
targets count as one word.  Targets with globs, braces or `$' don't match
and stay unsafe.")

(defun my-agent-perm--normalize-redirs (command)
  "Turn unquoted `&>' in COMMAND into ` >' so splitting on `&' keeps it."
  (let ((masked (my-agent-perm--mask command my-agent-perm--quoted-re))
        (out (copy-sequence command))
        (pos 0))
    (while (string-match "&>" masked pos)
      (aset out (match-beginning 0) ?\s)
      (setq pos (match-end 0)))
    out))

(defun my-agent-perm--extract-redirects (cmd)
  "Split CMD into (COMMAND-WITHOUT-FILE-REDIRECTS . TARGET-TOKENS)."
  (let ((masked (my-agent-perm--mask cmd my-agent-perm--quoted-re))
        (pos 0) (last 0) pieces targets)
    (while (string-match my-agent-perm--file-redir-re masked pos)
      (push (substring cmd last (match-beginning 0)) pieces)
      (push (substring cmd (match-beginning 1) (match-end 1)) targets)
      (setq last (match-end 0) pos (match-end 0)))
    (push (substring cmd last) pieces)
    (cons (string-trim (apply #'concat (nreverse pieces)))
          (nreverse targets))))

(defun my-agent-perm--unsafe-p (command)
  "Non-nil if COMMAND has constructs the pattern matcher cannot vet.
That is: expansion/substitution ($, backticks, <(...), >(...)) outside
single quotes, except the numeric specials $? $$ $#; input redirections;
output redirections to anything but a plain file name (those targets are
checked against `write' patterns by `my-agent-perm--execute-allowed-p');
and flags that make read-only tools write or run programs."
  (let* ((stripped (my-agent-perm--strip-heredocs command))
         (no-single (replace-regexp-in-string
                     "\\$[?$#]\\([^(]\\|\\'\\)" "\\1" (my-agent-perm--mask stripped "'[^']*'")))
         (no-quotes (my-agent-perm--mask stripped my-agent-perm--quoted-re))
         (no-safe-redirs
          (replace-regexp-in-string
           "<<-?[ \t]*['\"]?[A-Za-z_][A-Za-z0-9_]*['\"]?" ""
           (replace-regexp-in-string
            my-agent-perm--file-redir-re ""
            (replace-regexp-in-string my-agent-perm--safe-redir-re "" no-quotes)))))
    (or (string-match-p "[$`]\\|[<>](" no-single)
        (string-match-p "[<>]" no-safe-redirs)
        (string-match-p "\\(?:^\\|[[:space:]]\\)--\\(?:output\\|pre\\|ext-diff\\)\\b" no-quotes))))

;;; ------------------------------------------------------------------------
;;; Matching
;;; ------------------------------------------------------------------------

(defun my-agent-perm--patterns (permissions section kind)
  (cdr (assq kind (cdr (assq section permissions)))))

(defun my-agent-perm--path-match-p (path patterns cwd)
  "Non-nil if PATH (absolute) is covered by one of PATTERNS.
Symlinks are resolved on both sides."
  (let ((true-path (file-truename path)))
    (seq-some
     (lambda (pattern)
       (let* ((expanded (cond ((string= pattern "/") (file-name-as-directory cwd))
                              ((string-prefix-p "//" pattern) (substring pattern 1))
                              (t (expand-file-name pattern))))
              (dir-p (string-suffix-p "/" expanded))
              (true-pat (file-truename expanded)))
         (if dir-p
             (let ((dir (file-name-as-directory true-pat)))
               (or (string-prefix-p dir (file-name-as-directory true-path))))
           (string= (directory-file-name true-pat) true-path))))
     patterns)))

(defun my-agent-perm--normalize-git (command)
  "Return COMMAND with a leading `git -C <path>' turned into `git'."
  (if (string-match "\\`git[ \t]+-C[ \t]+\\S-+[ \t]+\\(.*\\)\\'" command)
      (concat "git " (match-string 1 command))
    command))

(defun my-agent-perm--command-match-p (command patterns)
  "Non-nil if single COMMAND (or URL) matches one of PATTERNS."
  (let ((cmd (my-agent-perm--normalize-git (string-trim command))))
    (seq-some
     (lambda (pattern)
       (cond ((string= pattern "*") t)
             ((string-suffix-p "*" pattern)
              (let ((prefix (substring pattern 0 -1)))
                (or (string-prefix-p prefix cmd)
                    (string= (string-trim-right prefix) cmd))))
             (t (string= pattern cmd))))
     patterns)))

(defun my-agent-perm--command-paths (command dir)
  "Paths referenced by COMMAND, expanded relative to DIR.
A token counts as a path if it starts with ~, contains /, or is `..'.
For `--opt=value' tokens, VALUE is checked.  Quoted tokens are skipped."
  (let (paths)
    (dolist (token (cdr (my-agent-perm--tokenize command)))
      (let ((tok (if (string-match "\\`--?[A-Za-z][-A-Za-z0-9]*=\\(.+\\)" token)
                     (match-string 1 token)
                   token)))
        (unless (or (memq (aref tok 0) '(?\" ?\' ?\`))
                    (and (eq (aref tok 0) ?-) (eq tok token)))
          (when (or (string-prefix-p "~" tok)
                    (string-match-p "/" tok)
                    (member tok '(".." ".")))
            (push (expand-file-name tok dir) paths)))))
    (nreverse paths)))

(defun my-agent-perm--sub-command-allowed-p (cmd permissions)
  "Non-nil if single CMD passes the allow/ask command patterns."
  (let ((allow (my-agent-perm--patterns permissions 'allow 'execute))
        (ask (my-agent-perm--patterns permissions 'ask 'execute)))
    (if (my-agent-perm--command-match-p cmd ask)
        (seq-some (lambda (p) (and (not (string= p "*"))
                                   (my-agent-perm--command-match-p cmd (list p))))
                  allow)
      (my-agent-perm--command-match-p cmd allow))))

;;; Simple variables: `P="docker ... -c"; $P "select 1"' is rewritten to
;;; `docker ... -c "select 1"' before checking.  Only leading assignments
;;; of plain literals qualify (no quotes, $, \, backticks, globs or shell
;;; operators in the value), so textual substitution is exactly what the
;;; shell would do.  Anything else is left as is (and `$' then blocks it).

(defconst my-agent-perm--assign-re
  (concat "\\`\\([A-Za-z_][A-Za-z0-9_]*\\)="
          "\\(?:\"\\([^\"$`\\\\*?[;&|<>()'\n]*\\)\""
          "\\|'\\([^'$`\\\\*?[;&|<>()\"\n]*\\)'"
          "\\|\\([^[:space:]\"$`\\\\*?[;&|<>()']*\\)\\)\\'")
  "A sub-command that only assigns a plain literal to a variable.")

(defun my-agent-perm--expand-vars (command)
  "Inline leading literal variable assignments of COMMAND into its uses.
Return COMMAND unchanged if it has no such assignments."
  (let ((subs (my-agent-perm--split command))
        vars)
    (while (and subs (string-match my-agent-perm--assign-re (car subs)))
      (push (cons (match-string 1 (car subs))
                  (or (match-string 2 (car subs)) (match-string 3 (car subs))
                      (match-string 4 (car subs))))
            vars)
      (pop subs))
    (if (or (null vars) (null subs)
            (string-match-p "<<" command))
        command
      (let ((rest (mapconcat #'identity subs " ; ")))
        (dolist (v vars)
          (setq rest (replace-regexp-in-string
                      (concat "\\$\\(?:" (car v) "\\_>\\|{" (car v) "}\\)")
                      (cdr v) rest t t)))
        rest))))

;;; sed: the script is vetted by GNU sed itself in --sandbox mode (which
;;; rejects e/r/w commands and s///e, s///w flags), and -i targets must
;;; be write-allowed paths.

(defun my-agent-perm--shell-unquote (token)
  "Return TOKEN with shell quoting removed."
  (let ((i 0) (n (length token)) (out nil))
    (while (< i n)
      (let ((c (aref token i)))
        (cond ((eq c ?')
               (let ((end (or (string-search "'" token (1+ i)) n)))
                 (push (substring token (1+ i) end) out)
                 (setq i (1+ end))))
              ((eq c ?\")
               (setq i (1+ i))
               (while (and (< i n) (not (eq (aref token i) ?\")))
                 (if (and (eq (aref token i) ?\\) (< (1+ i) n)
                          (memq (aref token (1+ i)) '(?\\ ?\" ?$ ?` ?\n)))
                     (progn (unless (eq (aref token (1+ i)) ?\n)
                              (push (string (aref token (1+ i))) out))
                            (setq i (+ i 2)))
                   (push (string (aref token i)) out)
                   (setq i (1+ i))))
               (setq i (1+ i)))
              ((and (eq c ?\\) (< (1+ i) n))
               (push (string (aref token (1+ i))) out)
               (setq i (+ i 2)))
              (t (push (string c) out) (setq i (1+ i))))))
    (apply #'concat (nreverse out))))

(defun my-agent-perm--unquoted-glob-p (token)
  "Non-nil if TOKEN has glob or brace characters outside quotes."
  (string-match-p "[][*?{}]" (my-agent-perm--mask token my-agent-perm--quoted-re)))

(defun my-agent-perm--sed-parse (cmd)
  "Parse sed CMD into (SCRIPTS FILES IN-PLACE FLAGS), or nil if unsupported."
  (catch 'unsupported
    (let ((tokens (cdr (my-agent-perm--tokenize cmd)))
          scripts operands in-place flags options-done)
      (cl-flet ((next-value ()
                  (let ((tok (or (pop tokens) (throw 'unsupported nil))))
                    (when (my-agent-perm--unquoted-glob-p tok) (throw 'unsupported nil))
                    (my-agent-perm--shell-unquote tok))))
        (while tokens
          (let* ((tok (pop tokens))
                 (arg (my-agent-perm--shell-unquote tok)))
            (cond
             ((or options-done (not (string-prefix-p "-" arg)) (string= arg "-"))
              (push (cons tok arg) operands))
             ((string= arg "--") (setq options-done t))
             ((string-prefix-p "--" arg)
              (let* ((eq-pos (string-search "=" arg))
                     (name (substring arg 2 eq-pos))
                     (value (and eq-pos (substring arg (1+ eq-pos)))))
                (pcase name
                  ("expression" (push (or value (next-value)) scripts))
                  ("in-place" (setq in-place t))
                  ("regexp-extended" (push "-E" flags))
                  ("posix" (push "--posix" flags))
                  ("line-length" (unless value (next-value)))
                  ((or "quiet" "silent" "separate" "unbuffered" "null-data"
                       "zero-terminated" "debug" "sandbox" "follow-symlinks"))
                  (_ (throw 'unsupported nil)))))
             (t
              (let ((j 1) (done nil))
                (while (and (not done) (< j (length arg)))
                  (let ((c (aref arg j))
                        (rest (substring arg (1+ j))))
                    (pcase c
                      ((or ?n ?s ?u ?z))
                      ((or ?E ?r) (push "-E" flags))
                      (?i (setq in-place t done t))
                      (?e (push (if (string-empty-p rest) (next-value) rest) scripts)
                          (setq done t))
                      (?l (when (string-empty-p rest) (next-value)) (setq done t))
                      (_ (throw 'unsupported nil))))
                  (setq j (1+ j))))))))
        (setq operands (nreverse operands))
        (unless scripts
          (let ((first (or (pop operands) (throw 'unsupported nil))))
            (when (my-agent-perm--unquoted-glob-p (car first))
              (throw 'unsupported nil))
            (push (cdr first) scripts)))
        (list (nreverse scripts) operands in-place flags)))))

(defun my-agent-perm--sed-scripts-safe-p (scripts flags)
  "Non-nil if GNU sed accepts SCRIPTS in --sandbox mode."
  (let ((default-directory temporary-file-directory))
    (and (executable-find "sed")
         (eq 0 (apply #'call-process "sed" nil nil nil "--sandbox" "-n"
                      (append flags (mapcan (lambda (s) (list "-e" s)) scripts)))))))

(defun my-agent-perm--write-targets-ok-p (files dir permissions cwd)
  "Non-nil if every one of FILES (relative to DIR) is write-allowed.
FILES are raw shell tokens."
  (let ((write (my-agent-perm--patterns permissions 'allow 'write)))
    (seq-every-p
     (lambda (tok)
       (let ((f (my-agent-perm--shell-unquote tok)))
         (and (not (string-empty-p f))
              (not (string-match-p "[{}]" f))
              (my-agent-perm--path-match-p (expand-file-name f dir) write cwd))))
     files)))

(defconst my-agent-perm--write-commands
  '(("cp" . last) ("mv" . all) ("rm" . all) ("rmdir" . all)
    ("touch" . all) ("mkdir" . all) ("mdformat" . all))
  "Commands that modify files: `all' operands or only the `last' one.
Their targets must match `write' patterns, not just `read' ones.")

(defun my-agent-perm--write-command-ok-p (tokens dir permissions cwd)
  "Check a file-writing command split into TOKENS.  Nil if unsupported."
  (let* ((prog (car tokens))
         (which (cdr (assoc prog my-agent-perm--write-commands)))
         (args (cdr tokens))
         operands target options-done)
    (catch 'unsafe
      (while args
        (let* ((tok (pop args))
               (arg (my-agent-perm--shell-unquote tok)))
          (cond
           ((or options-done (not (string-prefix-p "-" arg)) (string= arg "-"))
            (push tok operands))
           ((string= arg "--") (setq options-done t))
           ;; rm -r / --recursive: too much blast radius to auto-approve.
           ((and (member prog '("rm" "rmdir"))
                 (or (string-match-p "\\`-[^-]*[rR]" arg)
                     (member arg '("--recursive" "--parents"))))
            (throw 'unsafe nil))
           ((and (member prog '("cp" "mv"))
                 (string-match "\\`\\(?:-t\\|--target-directory=?\\)\\(.*\\)" arg))
            (setq target (if (string-empty-p (match-string 1 arg))
                             (or (pop args) (throw 'unsafe nil))
                           (match-string 1 arg))))
           ((and (member prog '("cp" "mv")) (member arg '("-S" "--suffix")))
            (pop args)))))
      (setq operands (nreverse operands))
      (my-agent-perm--write-targets-ok-p
       (cond (target (if (eq which 'all) (cons target operands) (list target)))
             ((eq which 'last) (last operands))
             (t operands))
       dir permissions cwd))))

(defun my-agent-perm--writes-ok-p (cmd dir permissions cwd)
  "Non-nil unless CMD could run commands or modify files outside
write-allowed paths.  Covers sed and `my-agent-perm--write-commands'.
DIR is where relative files resolve."
  (let ((tokens (my-agent-perm--tokenize cmd)))
    (cond
     ((equal (car tokens) "sed")
      (pcase (my-agent-perm--sed-parse cmd)
        (`(,scripts ,files ,in-place ,flags)
         (and (my-agent-perm--sed-scripts-safe-p scripts flags)
              (or (not in-place)
                  (my-agent-perm--write-targets-ok-p
                   (mapcar #'car files) dir permissions cwd))))))
     ((assoc (car tokens) my-agent-perm--write-commands)
      (my-agent-perm--write-command-ok-p tokens dir permissions cwd))
     (t t))))

(defun my-agent-perm--execute-allowed-p (command permissions cwd)
  "Non-nil if every part of COMMAND is allowed and touches allowed paths.
`cd DIR' changes the directory later relative paths are resolved in."
  (let ((path-patterns (append (my-agent-perm--patterns permissions 'allow 'read)
                               (my-agent-perm--patterns permissions 'allow 'write)))
        (dir cwd))
    (and (not (my-agent-perm--unsafe-p command))
         (seq-every-p
          (lambda (sub)
            (pcase-let ((`(,cmd . ,redir-targets) (my-agent-perm--extract-redirects sub)))
              (and
               (my-agent-perm--write-targets-ok-p redir-targets dir permissions cwd)
               (if (string-match "\\`cd\\(?:[ \t]+\\(\\S-+\\)\\)?[ \t]*\\'" cmd)
                   (let ((target (expand-file-name (or (match-string 1 cmd) "~") dir)))
                     (when (my-agent-perm--path-match-p target path-patterns cwd)
                       (setq dir target)))
                 (and (my-agent-perm--sub-command-allowed-p cmd permissions)
                      (my-agent-perm--writes-ok-p cmd dir permissions cwd)
                      (seq-every-p (lambda (p) (my-agent-perm--path-match-p p path-patterns cwd))
                                   (my-agent-perm--command-paths cmd dir)))))))
          (my-agent-perm--split
           (my-agent-perm--normalize-redirs
            (replace-regexp-in-string my-agent-perm--safe-redir-re "" command)))))))

(defun my-agent-perm--deny-p (kind subject permissions cwd)
  "Non-nil if a KIND request on SUBJECT matches a deny pattern."
  (let ((deny (my-agent-perm--patterns permissions 'deny kind)))
    (when deny
      (pcase kind
        ((or 'read 'write) (my-agent-perm--path-match-p subject deny cwd))
        ('execute (seq-some (lambda (c) (my-agent-perm--command-match-p c deny))
                            (my-agent-perm--split subject)))
        ('fetch (my-agent-perm--command-match-p subject deny))
        ('mcp (member subject deny))))))

(defun my-agent-perm--allow-p (kind subject permissions cwd)
  "Non-nil if a KIND request on SUBJECT should be auto-approved."
  (let ((allow (my-agent-perm--patterns permissions 'allow kind))
        (ask (my-agent-perm--patterns permissions 'ask kind)))
    (pcase kind
      ((or 'read 'write) (my-agent-perm--path-match-p subject allow cwd))
      ('execute (my-agent-perm--execute-allowed-p subject permissions cwd))
      ('mcp (and (not (member subject ask))
                 (or (member "*" allow) (member subject allow))))
      ('fetch (if (my-agent-perm--command-match-p subject ask)
                  (seq-some (lambda (p) (and (not (string= p "*"))
                                             (my-agent-perm--command-match-p subject (list p))))
                            allow)
                (my-agent-perm--command-match-p subject allow))))))

;;; ------------------------------------------------------------------------
;;; Request classification
;;; ------------------------------------------------------------------------

(defun my-agent-perm--strip-title (title)
  "Remove surrounding backticks some agents put around command titles."
  (if (string-match "\\``\\(.*\\)`\\'" title) (match-string 1 title) title))

(defun my-agent-perm--classify (tool-call cwd)
  "Return (KIND . SUBJECT) for TOOL-CALL, or nil if not handled.
SUBJECT is an absolute path, a command, a URL or an MCP server name."
  (let* ((kind (map-elt tool-call :kind))
         (title (my-agent-perm--strip-title (or (map-elt tool-call :title) "")))
         (raw (map-elt tool-call :raw-input))
         (raw-get (lambda (&rest keys)
                    (seq-some (lambda (k) (let ((v (map-elt raw k)))
                                            (and (stringp v) (not (string-empty-p v)) v)))
                              keys)))
         (title-path (lambda ()
                       (let ((p (if (string-match "\\`\\S-+ \\(.+\\)\\'" title)
                                    (match-string 1 title)
                                  title)))
                         (expand-file-name p cwd)))))
    (cond
     ((string-match "\\`mcp__\\(.+?\\)__" title)
      (cons 'mcp (match-string 1 title)))
     ((member kind '("read" "search"))
      (cons 'read (let ((p (funcall raw-get 'file_path 'path 'notebook_path)))
                    (if p (expand-file-name p cwd)
                      (if (equal kind "search") cwd (funcall title-path))))))
     ((member kind '("edit" "write" "delete" "move"))
      (cons 'write (let ((p (funcall raw-get 'file_path 'path 'notebook_path)))
                     (if p (expand-file-name p cwd) (funcall title-path)))))
     ((equal kind "execute")
      (cons 'execute (or (funcall raw-get 'command) title)))
     ((equal kind "fetch")
      (cons 'fetch (or (funcall raw-get 'url)
                       (if (string-match "\\`Fetch \\(.*\\)\\'" title)
                           (match-string 1 title)
                         title)))))))

;;; ------------------------------------------------------------------------
;;; Responder
;;; ------------------------------------------------------------------------

(defun my-agent-perm-make-responder (permissions)
  "Return a responder for `agent-shell-permission-responder-function'."
  (lambda (permission)
    (let* ((tool-call (map-elt permission :tool-call))
           (cwd (agent-shell-cwd))
           (request (ignore-errors
                      (let ((r (my-agent-perm--classify tool-call cwd)))
                        (if (eq (car r) 'execute)
                            (cons 'execute (my-agent-perm--expand-vars (cdr r)))
                          r))))
           (kind (car request))
           (subject (cdr request))
           (find-option (lambda (k)
                          (seq-find (lambda (o) (equal (map-elt o :kind) k))
                                    (map-elt permission :options))))
           (decision (condition-case err
                         (cond ((null request) nil)
                               ((my-agent-perm--deny-p kind subject permissions cwd) 'deny)
                               ((my-agent-perm--allow-p kind subject permissions cwd) 'allow))
                       (error (message "agent permission check failed: %S" err) nil)))
           (option (pcase decision
                     ('deny (funcall find-option "reject_once"))
                     ('allow (funcall find-option "allow_once")))))
      (when my-agent-perm-debug
        (message "agent permission: kind=%s title=%S -> %s %S => %s"
                 (map-elt tool-call :kind) (map-elt tool-call :title)
                 kind subject (or decision 'ask)))
      (if option
          (progn (funcall (map-elt permission :respond) (map-elt option :option-id))
                 t)
        (my-agent-announce "Agent %s needs permission")
        nil))))

(defun my-agent-perm-responder (permission)
  "Responder using `my-agent-perm-policy' plus matching project policies."
  (funcall (my-agent-perm-make-responder
            (my-agent-perm-effective-policy (agent-shell-cwd)))
           permission))

(setq agent-shell-permission-responder-function #'my-agent-perm-responder)


;;; Agent ui dashboard

;;; service.el --- Agent UI dashboard: the service  -*- lexical-binding: t; -*-


;;; ai.el ends here


