;;; my-ide.el --- Quadrant window layout -*- lexical-binding: t; -*-

;;; Commentary:
;; Enable with M-x my-ide-mode.

;;; Code:

(require 'seq)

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

(defvar my-ide-display-buffer-alist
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
     (quadrant . (left . top)))
    ;; anything else shown in "another window": always the same window
    (my-ide--other-window-request-p
     (display-buffer-reuse-window my-ide--display-buffer-in-other-window)))
  "`display-buffer-alist' used while `my-ide-mode' is on.")

;;; "Other window" fallback

(defun my-ide--window-quadrant (window)
  "Return (H . V) of the quadrant WINDOW lies in."
  (let* ((edges (mapcar #'window-edges (my/layout--main-windows (window-frame window))))
         (mx (/ (+ (apply #'min (mapcar #'car edges))
                   (apply #'max (mapcar (lambda (e) (nth 2 e)) edges)))
                2.0))
         (my (/ (+ (apply #'min (mapcar (lambda (e) (nth 1 e)) edges))
                   (apply #'max (mapcar (lambda (e) (nth 3 e)) edges)))
                2.0)))
    (pcase-let ((`(,l ,tp ,r ,b) (window-edges window)))
      (cons (if (<= (/ (+ l r) 2.0) mx) 'left 'right)
            (if (<= (/ (+ tp b) 2.0) my) 'top 'bottom)))))

(defun my-ide--other-window-request-p (_buffer action)
  "Non-nil if ACTION asks for a window other than the selected one.
Same-window requests (`switch-to-buffer', `pop-to-buffer-same-window')
are left alone."
  (let ((fns (ensure-list (car action))))
    (not (or (memq 'display-buffer-same-window fns)
             (memq 'display-buffer-full-frame fns)
             (memq 'display-buffer-in-side-window fns)
             (memq 'display-buffer-pop-up-frame fns)))))

(defun my-ide--display-buffer-in-other-window (buffer alist)
  "Show BUFFER in the fixed \"other\" window.
From the code window (top left) that is the bottom left window; from
anywhere else it is the code window.  Never creates further splits."
  (let* ((q (if (equal (my-ide--window-quadrant (selected-window)) '(left . top))
                '(left . bottom)
              '(left . top)))
         (res (my/layout--quadrant-window (car q) (cdr q) (selected-frame))))
    (when (and res (not (eq (car res) (selected-window))))
      (window--display-buffer buffer (car res) (cdr res) alist))))

;;; Mode

(defvar my-ide--saved-display-buffer-alist nil
  "`display-buffer-alist' from before `my-ide-mode' was enabled.")

;;;###autoload
(define-minor-mode my-ide-mode
  "Quadrant IDE layout.
Enabling installs `my-ide-display-buffer-alist' and opens ghostel,
magit and a new agent shell in their quadrants."
  :global t
  (if my-ide-mode
      (progn
        (setq my-ide--saved-display-buffer-alist display-buffer-alist
              display-buffer-alist my-ide-display-buffer-alist)
        (let ((main (selected-window)))
          (ghostel)
          (select-window main)
          (magit-status)
          (select-window main)
          (agent-shell-new-shell)))
    (setq display-buffer-alist my-ide--saved-display-buffer-alist)))

(provide 'my-ide)
;;; my-ide.el ends here
