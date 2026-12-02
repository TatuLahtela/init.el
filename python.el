;;; python.el --- -*- lexical-binding: t; -*-
;;; Python Development

(use-package python
  :ensure nil
;;   :hook (python-mode . lsp-deferred) ;; If using lsp
  :config
  ;; Remove guess indent messages
  (setq python-indent-guess-indent-offset-verbose nil))

;; 1. Virtual Environment Management

;; Updated Python venv hook using project.el
(defun my/python-auto-venv-workon ()
  "Activate .venv using project.el's root discovery."
  (interactive)
  (vc-refresh-state)
  (message "working on %s" (vc-root-dir))
  (when-let* ((proj (vc-root-dir)) ;; Note vc-root-dir might not be always correct, but for me it is
              (venv-path (expand-file-name ".venv" proj)))
    (message "activating? %s" venv-path)
    (when (file-directory-p venv-path)
      (message "Activating %s" venv-path)
      (pyvenv-activate venv-path))))

(defun my/python-venv-then-lsp ()
  "Activate .venv first, then start LSP."
  (my/python-auto-venv-workon)
  (lsp-deferred))

(add-hook 'python-mode-hook #'my/python-venv-then-lsp)


;; 2. Automatic .venv detection

(use-package pyvenv
  :ensure t
  :config
  (setq pyvenv-mode-line-indicator '(pyvenv-virtual-env-name ("[venv:" v " ] ")))
  (pyvenv-mode 1))


;; 3. LSP Support (Pyright & Ruff)

(defun my-python-import-under-cursor ()
  "Import symbol under cursor"
  (interactive)
  (let ((name (thing-at-point 'symbol t)))
  (when name
    (python-add-import name))))

(use-package lsp-mode
  :ensure t
  :custom
  (lsp-completion-provider :none)
  :init
  (setq lsp-keymap-prefix "C-c l")
  :bind
  (:map lsp-command-map
        ("e" . flycheck-next-error)
	("i" . my-python-import-under-cursor)
	)
  :hook
  (lsp-completion-mode . my/lsp-mode-setup-completion)
  :config
  (defun my/lsp-mode-setup-completion ()
    "Set up completion using the correct Cape function."
    (require 'cape)
    (setq-local completion-at-point-functions
                (list (cape-capf-super
                       #'lsp-completion-at-point
                       #'cape-file
                       #'cape-dabbrev)))))

;; 4. Specific Ruff Integration (Formatting/Linting)
;;(use-package lsp-pyright
;;  :ensure t
;;  :after lsp-mode)

(use-package consult-lsp :ensure t :after lsp-mode)


(use-package ruff-format
  :ensure t
  :hook (python-mode . ruff-format-on-save-mode))


(use-package lsp-ui
  :ensure t
  :commands lsp-ui-mode
  :custom
  (lsp-ui-doc-enable nil)          ;; Disable the heavy hover-doc box
  (lsp-ui-peek-enable t)            ;; Keep the "peek" functionality (C-c l G)
  (lsp-ui-sideline-enable nil))    ;; Disable the distracting right-side text


(use-package flycheck
  :ensure t
  :init (global-flycheck-mode)
  :custom
  ;; Don't pop up a buffer when a checker is missing
  (flycheck-display-errors-delay 0.5)
  (flycheck-check-syntax-automatically '(save mode-enabled))
  :config
  ;; Ensure flycheck looks in your venv for ruff/pyright
  (setq-default flycheck-disabled-checkers '(python-pylint python-flake8)))


(setq lsp-disabled-clients '(python-pyls)) ;; Ensure old servers aren't interfering

;;; C-c j map

(define-key my-jump-map (kbd "d") #'lsp-find-definition)
(define-key my-jump-map (kbd "u") #'lsp-find-references)

