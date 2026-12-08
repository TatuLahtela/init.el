;;; init.el --- Emacs config  -*- lexical-binding: t; no-byte-compile: t; eval: (outline-minor-mode 1); eval: (outline-hide-sublevels 1); -*-
;;; Commentary:
;;; Built-in package.el + use-package with MELPA.
;;; Requires Emacs 29+ (built-in use-package, package-vc for :vc installs).

(setopt use-short-answers t)

;;; Code:

;;; Package Bootstrap

(require 'package)
(add-to-list 'package-archives '("gnu"    . "https://elpa.gnu.org/packages/") t)
(add-to-list 'package-archives '("melpa"  . "https://melpa.org/packages/") t)
(add-to-list 'package-archives '("nongnu" . "https://elpa.nongnu.org/nongnu/") t)
(package-initialize)

;; Refresh package list on first run if needed
(unless package-archive-contents
  (package-refresh-contents))

;; use-package is built-in from Emacs 29; ensure :ensure works
(require 'use-package)
(setq use-package-always-ensure t)


;;; My global keys

(global-set-key (kbd "C-z") 'undo)
(global-set-key [f8]  'magit-status)
(global-set-key [f12]  'org-capture)

(global-set-key (kbd "C-c b") 'bufler)
(global-set-key (kbd "M-z") 'zap-up-to-char)
(global-set-key (kbd "C-ö") 'avy-goto-char-2)

(defvar my-other-map (make-sparse-keymap)
  "A keymap for my frequent other commands.")
(global-set-key (kbd "C-c o") my-other-map)


;;; Outline mode

(defun my-elisp-tab ()
  "Cycle outline if on a heading, otherwise indent."
  (interactive)
  (if (outline-on-heading-p)
      (outline-cycle)
    (indent-for-tab-command)))

(use-package emacs
  :ensure nil
  :config
  (keymap-set emacs-lisp-mode-map "TAB" #'my-elisp-tab)
  :hook (emacs-lisp-mode . outline-minor-mode)
  :hook (emacs-lisp-mode . (lambda ()
          (setq-local outline-regexp ";;;[^;]"))))


;;; Theme and fonts

(use-package doom-themes
  :custom
  (doom-themes-enable-bold t)
  (doom-themes-enable-italic t)
  :config
  (load-theme 'doom-tokyo-night t)
  ;; Theme default is orange; make numbers blue
  (set-face-foreground 'font-lock-number-face (doom-color 'blue))
  ;; Theme's window border is nearly invisible; make it a bit brighter
  (set-face-foreground 'vertical-border "#414868")
  ;; Mode line lighter than the window background instead of near-black
  (set-face-background 'mode-line-active "#2f334d")
  (set-face-background 'mode-line-inactive "#262838")
  ;; Flash the mode-line instead of beeping
  (doom-themes-visual-bell-config)
  ;; Better org-mode fontification
  (doom-themes-org-config))

;; Selected window slightly brighter than the rest: raise the default
;; background a notch and give non-selected windows the theme's original bg.
(use-package auto-dim-other-buffers
  :after doom-themes
  :config
  (set-face-background 'default "#20212e")          ; theme bg is #1a1b26
  (set-face-background (if (facep 'auto-dim-other-buffers)
                           'auto-dim-other-buffers        ; v2.x face name
                         'auto-dim-other-buffers-face)    ; older versions
                       "#1a1b26")
  (auto-dim-other-buffers-mode 1))

;;(require-theme 'modus-themes)
;;(load-theme 'modus-operandi-tinted)


(use-package nerd-icons)

(use-package nerd-icons-completion
  :after (marginalia nerd-icons)
  :hook (marginalia-mode . nerd-icons-completion-mode))

(use-package nerd-icons-dired
  :hook (dired-mode . nerd-icons-dired-mode))

;; Single source of truth for the font (a separate default-frame-alist font
;; gets overridden by this face spec whenever themes are re-applied).
(set-face-attribute 'default nil
                    :family "IBM Plex Mono"
                    :weight 'regular
                    :height 170)



;;; Line numbers

;; Only in editing buffers; skips comint, terminals, dired, magit, help, etc.
(dolist (hook '(prog-mode-hook    ; programming languages, incl. *-ts-mode
                text-mode-hook    ; org, markdown, plain text, git commits
                conf-mode-hook))  ; .ini, .conf, .properties, dotfiles
  (add-hook hook #'display-line-numbers-mode))

;;; pixel scrolling

(pixel-scroll-precision-mode t)

;;; Rainbow delimiters

(use-package rainbow-delimiters
  :hook
  (emacs-lisp-mode . rainbow-delimiters-mode)
  (python-mode . rainbow-delimiters-mode))


;;; Indentation guides

(use-package indent-bars
  :commands indent-bars-mode
  :hook ((yaml-ts-mode . indent-bars-mode)
         (python-mode . indent-bars-mode)
         (python-ts-mode . indent-bars-mode))
  :custom
  (indent-bars-prefer-character t))


;;; Treemacs

(use-package treemacs :defer t)

;;; (Ma)git

(use-package transient :defer t)

(use-package magit
  :bind ([f8] . magit-status)
  :custom
  (magit-diff-visit-prefer-worktree t))

;; Refresh visible magit-status buffers when the repo changes outside Emacs.
(use-package magit-autorefresh
  :ensure nil
  :vc (:url "https://github.com/TatuLahtela/magit-autorefresh" :rev :newest)
  :after magit
  :config
  (magit-autorefresh-mode 1))


;;; Minibuffer Completion Stack

;; 1. Vertico: Better vertical interface for M-x, etc.
(use-package vertico
  :init
  (vertico-mode)
  (require 'vertico-directory)
  (require 'vertico-multiform)
  (vertico-multiform-mode)
  (keymap-set vertico-map "RET" #'vertico-directory-enter)
  :config
  (setq vertico-multiform-categories
        '((buffer (vertico-sort-function . nil)))))

;; 2. Marginalia: Adds the "Rich Annotations" (docstrings, etc.)
(use-package marginalia
  :init
  (marginalia-mode))

;; 3. Orderless: Better filtering (type "desc buff" to find "describe-buffer")
(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-defaults nil)
  (completion-category-overrides '((file (styles partial-completion)))))

;; 4. Corfu: In-buffer completion (the popup while you type Elisp)
(use-package corfu
  :custom
  (corfu-auto t)
  (corfu-quit-at-boundary 'separator)
  :bind (:map corfu-map
              ("<right>" . corfu-quit)
              ("<left>"  . corfu-quit))
  ;; Elisp only; lisp-interaction-mode (*scratch*) derives from it.
  :hook (emacs-lisp-mode . corfu-mode))

(use-package consult
  :bind ("C-x b" . consult-buffer)
  :config
  (with-eval-after-load 'org
    (dolist (f org-agenda-files)
      (add-to-list 'consult-buffer-filter
                   (concat "\\`" (regexp-quote (file-name-nondirectory f)) "\\'")))))


;;; Random packages

(use-package ace-window :defer t)
(use-package toml-mode :mode "\\.toml\\'")


;;; Org Mode

(use-package org
  :ensure nil  ;; use built-in or already installed
  :config
  (setq org-directory "~/Org/Agenda")
  (setq org-default-notes-file (concat org-directory "/notes.org"))
  (setq org-startup-indented nil)
  (setq org-enforce-todo-dependencies t)
  (setq org-agenda-files
        (directory-files-recursively org-directory "\\`[^.].*\\.org\\'"))  ; skip .#lock files
  (setq org-refile-use-outline-path 'file)
  (setq org-refile-targets '((nil :maxlevel . 9)
                              (org-agenda-files :maxlevel . 9)))
  (setq org-outline-path-complete-in-steps nil))

(use-package org-appear
    :hook (org-mode . org-appear-mode)
  )
;;; org-gtasks (from sourcehut)

(use-package deferred :defer t)
(use-package request :defer t)
(use-package request-deferred :defer t)

(use-package org-gtasks
  :defer t
  :ensure nil
  :vc (:url "https://git.sr.ht/~jmasson/org-gtasks" :rev :newest))


;;; Recent Files (Recentf)

(use-package recentf
  :ensure nil
  :hook (after-init . recentf-mode)
  :custom
  (recentf-max-saved-items 1000)
  (recentf-exclude '(".emacs.d/elpa/" ".emacs.d/recentf")))


;;; Multiple cursors

(use-package multiple-cursors :defer t)


;;; The "Jump" Prefix Map (C-c j)

(defvar my-jump-map (make-sparse-keymap)
  "A keymap for my frequent jump commands.")

(global-set-key (kbd "C-c j") my-jump-map)

(define-key my-jump-map (kbd "r") #'recentf)
(define-key my-jump-map (kbd "f") #'recentf)
(define-key my-jump-map (kbd "j") #'my-avy-goto-line)
(define-key my-jump-map (kbd "c") #'avy-goto-char-timer)
(define-key my-jump-map (kbd "t") #'treemacs-select-window)
(define-key my-jump-map (kbd "w") #'ace-window)
(define-key my-jump-map (kbd "s") #'scratch)
(define-key my-jump-map (kbd "g") #'goto-line)
(define-key my-jump-map (kbd "n") #'flycheck-next-error)
(define-key my-jump-map (kbd "e") #'next-error)
(define-key my-jump-map (kbd "p") #'mc/edit-lines)


;;; Python

(load-file (concat user-emacs-directory "python.el"))


;;; Cape

(use-package cape
  :init
  (add-to-list 'completion-at-point-functions #'cape-file)
  (add-to-list 'completion-at-point-functions #'cape-dabbrev))


;;; Project Management (Project.el + Consult)

(defvar my-project-map (make-sparse-keymap)
  "Keymap for project-related commands.")

(global-set-key (kbd "C-c p") my-project-map)

(define-key my-project-map (kbd "p") #'project-switch-project)
(define-key my-project-map (kbd "f") #'project-find-file)
(define-key my-project-map (kbd "s") #'consult-ripgrep)
(define-key my-project-map (kbd "b") #'project-switch-to-buffer)
(define-key my-project-map (kbd "d") #'project-dired)
(define-key my-project-map (kbd "e") #'project-eshell)
(define-key my-project-map (kbd "k") #'project-kill-buffers)


;;; Terraform

(use-package terraform-mode
  :hook (terraform-mode . lsp))

(with-eval-after-load 'lsp-mode
  (add-to-list 'lsp-language-id-configuration
               '(terraform-mode . "terraform"))
  (lsp-register-client
   (make-lsp-client :new-connection (lsp-stdio-connection '("terraform-ls" "serve"))
                    :major-modes '(terraform-mode)
                    :server-id 'terraform-ls)))


;;; Helpful

(use-package helpful :defer t)
(global-set-key (kbd "C-h f") #'helpful-callable)
(global-set-key (kbd "C-h v") #'helpful-variable)
(global-set-key (kbd "C-h k") #'helpful-key)
(global-set-key (kbd "C-h x") #'helpful-command)


;;; Which-key

(use-package which-key
  :ensure nil  ;; built-in from Emacs 30
  :config
  (which-key-mode)
  (setq which-key-idle-delay 0.5))


;;; yasnippet

(use-package yasnippet :defer t)
(use-package yasnippet-snippets :defer t)



;;; RG and other file finding stuff

(setq xref-search-program 'ripgrep)
(use-package zoxide :defer t)


;;; Window layouts

(winner-mode 1)

(setq switch-to-buffer-obey-display-actions t)

(defun my-toggle-window-dedicated-strong (&optional window)
  "Same as `toggle-window-dedicated' but with strong dedication.
WINDOW defaults to the selected window."
  (interactive)
  (toggle-window-dedicated window t t))

;;; No littering

(use-package no-littering
  :init (setq auto-save-file-name-transforms
              `((".*" ,(no-littering-expand-var-file-name "auto-save/") t)))
  (require 'recentf)
  (add-to-list 'recentf-exclude no-littering-var-directory)
  (add-to-list 'recentf-exclude no-littering-etc-directory)
  (no-littering-theme-backups))


;;; QML

(use-package qml-mode
  :mode "\\.qml\\'"
  :config
  (setq qml-basic-offset 4))


;;; AI

;; (use-package copilot
;;   :ensure nil
;;   :hook (prog-mode . copilot-mode))
;; 
;; (use-package polymode :defer t)
;; 
;; (use-package copilot-chat
;;   :vc (:url "https://github.com/chep/copilot-chat.el" :branch "master")
;;   :config
;;   (setq copilot-chat-default-model "gpt-5.2-codex")
;;   (defvar my-copilot-map (make-sparse-keymap))
;;   (global-set-key (kbd "C-c a") my-copilot-map)
;;   (define-key my-copilot-map (kbd "i") #'copilot-chat-ask-and-insert))


;;; treesit

(use-package treesit-langs
  :vc (:url https://github.com/kiennq/treesit-langs.git :rev :newest)
  :config
  (setq treesit-langs-git-dir nil)
  (setq treesit-langs-grammar-dir (expand-file-name "elpa/treesit-langs" user-emacs-directory))
  (setq treesit-extra-load-path (list treesit-langs-grammar-dir)))

;;; vterm / ghostel

(use-package ghostel
  :defer t
  :config
  ;; macOS /bin/bash 3.2 reads ~/.bash_profile in POSIX mode under ghostel's
  ;; --posix injection (breaks fzf/zoxide); bash 5 honors ENV correctly.
  (when (eq system-type 'darwin)
    (setopt ghostel-shell "/opt/homebrew/bin/bash")))


;;; My capture org template

(use-package capture-org-template
  :ensure nil
  :vc (:url "https://github.com/ration/capture-org-template.el" :rev :newest)
  :after org
  :config
  (setq org-capture-templates
        (capture-org-template "~/Org/capture.org")))


;;; Search in buffer

(keymap-global-set "C-c s" #'consult-line)


;;; Swagger

(use-package swagg :defer t)

;;; Transparency

(progn
  (set-frame-parameter nil 'alpha '(98 . 98))
  (add-to-list 'default-frame-alist '(alpha . (98 . 98))))

;;; Macos specific

(if (eq system-type 'darwin)
    (progn (setq ns-right-option-modifier 'none)))

;; Title-bar double-click (zoom) in the NS port goes full-height first and
;; only maximizes on a second click.  Promote full-height straight to
;; maximized so it toggles maximize/restore like other macOS apps.
(defun my-ns-zoom-to-maximized (frame)
  (when (and (eq (framep frame) 'ns)
             (eq (frame-parameter frame 'fullscreen) 'fullheight))
    (run-at-time 0 nil (lambda ()
                         (when (frame-live-p frame)
                           (set-frame-parameter frame 'fullscreen 'maximized))))))
(add-hook 'window-size-change-functions #'my-ns-zoom-to-maximized)


;;; Casual Suite

(use-package casual-suite
  :bind (:map org-agenda-mode-map
         ("C-o" . casual-agenda-tmenu)
         :map bookmark-bmenu-mode-map
         ("C-o" . casual-bookmarks-tmenu)))


;;; Load all other lisps

(let ((local-el (expand-file-name "local.el" user-emacs-directory)))
  (when (file-exists-p local-el)
    (load-file local-el)))
(load-file (concat user-emacs-directory "functions.el"))
(load-file (concat user-emacs-directory "my-magit.el"))


;;; Agenda

(setq inhibit-startup-screen t)
(add-hook 'after-init-hook (lambda ()
                             (org-agenda nil "a")
                             (delete-other-windows)
                             (switch-to-buffer "*Org Agenda*")) 100)

;;; Agent shell

(use-package agent-shell
  :config
  (defvar my-agent-shell-map (make-sparse-keymap))
  (global-set-key (kbd "C-c a") my-agent-shell-map)
  (define-key my-agent-shell-map (kbd "r") #'agent-shell-restart)
  (define-key my-agent-shell-map (kbd "f") #'agent-shell-insert-file)
  (define-key my-agent-shell-map (kbd "n") #'agent-shell-new-shell)
  (load-file (concat user-emacs-directory "ai.el"))
)

;;; Agent ui

(use-package agent-ui :defer t
  :vc (:url "https://github.com/smyrgeorge/agent-ui" :rev :newest)
  :after agent-shell
  :config
  (agent-ui-mode 1))

;;; Quadrant layout
;;
;;  +----------------------+------------------+
;;  | code / text files    | agent shells     |
;;  |                      |                  |
;;  |                      +------------------+
;;  +----------------------+ shells           |
;;  | help / info / magit  |                  |
;;  +----------------------+------------------+
;;
;; Side windows (treemacs) are ignored.  A missing quadrant is created by
;; splitting whichever window currently spans its area.

(defvar my/layout-left-width 0.52
  "Fraction of the main area width used by the left column.")
(defvar my/layout-left-top-height 0.65
  "Fraction of the left column height used by the top-left window.")
(defvar my/layout-right-top-height 0.5
  "Fraction of the right column height used by the top-right window.")

(defun my/layout--main-windows (frame)
  "Live non-side windows of FRAME."
  (seq-remove (lambda (w) (window-parameter w 'window-side))
              (window-list frame 'no-mini)))

(defun my/layout--split (window side frac)
  "Split WINDOW on SIDE giving the new window FRAC of its size.
Return the new window or nil if it could not be split."
  (let* ((horizontal (memq side '(left right)))
         (total (if horizontal (window-total-width window)
                  (window-total-height window)))
         (size (max 1 (round (* total frac)))))
    (ignore-errors (split-window window (- size) side))))

(defun my/layout--quadrant-window (h v frame)
  "Return (WINDOW . TYPE) for quadrant H (left/right) V (top/bottom) on FRAME.
TYPE is `reuse' or `window' (newly created)."
  (let* ((wins (my/layout--main-windows frame))
         (edges (mapcar #'window-edges wins))
         (al (apply #'min (mapcar #'car edges)))
         (at (apply #'min (mapcar (lambda (e) (nth 1 e)) edges)))
         (ar (apply #'max (mapcar (lambda (e) (nth 2 e)) edges)))
         (ab (apply #'max (mapcar (lambda (e) (nth 3 e)) edges)))
         (mx (/ (+ al ar) 2.0))
         (my (/ (+ at ab) 2.0))
         (hfrac (if (eq h 'left) my/layout-left-width (- 1 my/layout-left-width)))
         (vtop (if (eq h 'left) my/layout-left-top-height my/layout-right-top-height))
         (vfrac (if (eq v 'top) vtop (- 1 vtop)))
         (span-h (lambda (w) (pcase-let ((`(,l ,_ ,r ,_) (window-edges w)))
                               (and (= l al) (= r ar)))))
         (span-v (lambda (w) (pcase-let ((`(,_ ,tp ,_ ,b) (window-edges w)))
                               (and (= tp at) (= b ab)))))
         (in-quadrant
          (lambda (w)
            (pcase-let ((`(,l ,tp ,r ,b) (window-edges w)))
              (and (or (funcall span-h w)
                       (if (eq h 'left) (< (/ (+ l r) 2.0) mx) (> (/ (+ l r) 2.0) mx)))
                   (or (funcall span-v w)
                       (if (eq v 'top) (< (/ (+ tp b) 2.0) my) (> (/ (+ tp b) 2.0) my)))))))
         (cands (sort (seq-filter in-quadrant wins)
                      :key #'window-use-time :reverse t))
         (spanning (seq-find (lambda (w) (or (funcall span-h w) (funcall span-v w)))
                             cands)))
    (cond
     ;; The quadrant does not exist yet: carve it out of the spanning window.
     (spanning
      (let ((new spanning))
        (when (funcall span-h new)
          (setq new (my/layout--split new h hfrac)))
        (when (and new (funcall span-v new))
          (setq new (my/layout--split new (if (eq v 'top) 'above 'below) vfrac)))
        (when new (cons new 'window))))
     ;; Reuse the most recently used non-dedicated window in the quadrant.
     ((seq-find (lambda (w) (not (window-dedicated-p w))) cands)
      (cons (seq-find (lambda (w) (not (window-dedicated-p w))) cands) 'reuse))
     ;; Every window there is dedicated: split the most recent one.
     (cands
      (when-let* ((new (my/layout--split (car cands) 'below 0.5)))
        (cons new 'window))))))

(defun my/display-buffer-in-quadrant (buffer alist)
  "Display BUFFER in the quadrant given by ALIST entry `quadrant'.
The entry is a cons (H . V), e.g. (left . top)."
  (when-let* ((q (alist-get 'quadrant alist))
              (res (my/layout--quadrant-window (car q) (cdr q) (selected-frame))))
    (window--display-buffer buffer (car res) (cdr res) alist)))

(defun my/layout--code-buffer-p (buffer _action)
  "Non-nil if BUFFER visits a file or is a programming buffer."
  (with-current-buffer (get-buffer buffer)
    (or buffer-file-name
        (and (buffer-base-buffer) (buffer-file-name (buffer-base-buffer)))
        (derived-mode-p 'prog-mode))))

(setq display-buffer-alist
      `(;; top right: agents
        ((derived-mode . agent-shell-mode)
         (display-buffer-reuse-window my/display-buffer-in-quadrant)
         (quadrant . (right . top)))
        ;; bottom right: shells
        ((derived-mode ghostel-mode vterm-mode eat-mode eshell-mode
                       shell-mode term-mode)
         (display-buffer-reuse-window my/display-buffer-in-quadrant)
         (quadrant . (right . bottom)))
        ;; bottom left: help, info, magit, compilation, diagnostics
        ((or (derived-mode help-mode helpful-mode Info-mode apropos-mode
                           Man-mode woman-mode shortdoc-mode
                           compilation-mode occur-mode xref--xref-buffer-mode
                           flymake-diagnostics-buffer-mode messages-buffer-mode
                           debugger-mode magit-mode)
             "\\` ?\\*\\(Warnings\\|Backtrace\\|eldoc\\)")
         (display-buffer-reuse-window my/display-buffer-in-quadrant)
         (quadrant . (left . bottom)))
        ;; top left: code and other file buffers (md, yaml, ...)
        (my/layout--code-buffer-p
         (display-buffer-reuse-window my/display-buffer-in-quadrant)
         (quadrant . (left . top)))))

;;; Verb

(use-package verb :defer t)

;;; Try packages

(use-package try :defer t)

;;; Database

(use-package pgmacs :defer t
  :vc (:url "https://github.com/emarsden/pgmacs.git" :rev :newest)
  :config (setq pgmacs-schemaspy-cmdline "docker run -v %D:/output --userns=keep-id --network=host docker.io/schemaspy/schemaspy:latest -t pgsql11 -host %h -port %P -u %u -p %p -db %d -imageformat svg"))
;;; Start as server
(server-start)
;;;

;;; Mail (mu4e + mbsync, Kapsi IMAP; maildir root ~/Mail)

(use-package mu4e
  :ensure nil                           ; ships with the mu system package
  :if (and (eq system-type 'gnu/linux) (executable-find "mu"))
  :commands (mu4e mu4e-compose-new)
  :bind ("C-c u" . mu4e)
  :custom
  ;; Identity
  (user-full-name "Tatu Lahtela")
  (user-mail-address "lahtela@iki.fi")
  (mu4e-compose-reply-ignore-address '("lahtela@iki\\.fi" "talahtel@kapsi\\.fi"))

  ;; Fetching: mbsync channel "kapsi" -> ~/Mail/lahtela
  (mu4e-get-mail-command "mbsync kapsi")
  (mu4e-update-interval (* 5 60))
  (mu4e-change-filenames-when-moving t) ; required with mbsync to avoid UID clashes
  (mu4e-index-update-in-background t)

  ;; Special folders (the server's capitalised ones hold the actual mail)
  (mu4e-sent-folder    "/lahtela/Sent")
  (mu4e-drafts-folder  "/lahtela/Drafts")
  (mu4e-trash-folder   "/lahtela/Trash")
  (mu4e-refile-folder  "/lahtela/Archive")
  ;; SMTP doesn't save a copy server-side, so mu4e writes it to Sent (synced by mbsync)
  (mu4e-sent-messages-behavior 'sent)

  (mu4e-maildir-shortcuts
   '((:maildir "/lahtela/INBOX"      :key ?i :name "Inbox")
     (:maildir "/lahtela/Sent"       :key ?s :name "Sent")
     (:maildir "/lahtela/Drafts"     :key ?d :name "Drafts")
     (:maildir "/lahtela/Archive"    :key ?a :name "Archive")
     (:maildir "/lahtela/newsletter" :key ?n :name "Newsletters")
     (:maildir "/lahtela/Junk"       :key ?j :name "Junk" :hide-unread t)
     (:maildir "/lahtela/Trash"      :key ?t :name "Trash" :hide-unread t)))

  (mu4e-bookmarks
   '((:name "Unread"
      :query "flag:unread AND NOT flag:trashed AND NOT maildir:/lahtela/Junk AND NOT maildir:/lahtela/Trash AND NOT maildir:/lahtela/newsletter"
      :key ?u)
     (:name "Today"     :query "date:today..now AND NOT maildir:/lahtela/Junk AND NOT maildir:/lahtela/Trash" :key ?t)
     (:name "Last week" :query "date:7d..now AND NOT maildir:/lahtela/Junk AND NOT maildir:/lahtela/Trash" :key ?w)
     (:name "Flagged"   :query "flag:flagged" :key ?f)
     (:name "Attachments" :query "flag:attach AND NOT maildir:/lahtela/Junk" :key ?a)))

  ;; UI
  (mu4e-headers-fields '((:human-date . 12) (:flags . 6) (:from-or-to . 25) (:subject)))
  (mu4e-headers-include-related t)
  (mu4e-headers-skip-duplicates t)
  (mu4e-search-results-limit 1000)
  (mu4e-confirm-quit nil)
  (mu4e-context-policy 'pick-first)
  (mu4e-compose-format-flowed t)
  (mu4e-attachment-dir "~/Downloads")
  (message-kill-buffer-on-exit t)

  ;; Sending via Kapsi SMTP. Credentials come from auth-source; store them in
  ;; the Secret Service keyring with e.g.:
  ;;   secret-tool store --label="Kapsi SMTP" host mail.kapsi.fi user talahtel port 587
  (send-mail-function #'smtpmail-send-it)
  (message-send-mail-function #'smtpmail-send-it)
  (smtpmail-smtp-server "mail.kapsi.fi")
  (smtpmail-smtp-service 587)
  (smtpmail-stream-type 'starttls)
  (smtpmail-smtp-user "talahtel")
  :config
  (add-to-list 'auth-sources "secrets:Login" t))
;;; init.el ends here

