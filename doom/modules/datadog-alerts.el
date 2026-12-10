;;; datadog-alerts.el --- Datadog alert investigations, in one buffer -*- lexical-binding: t; -*-

;; :: ============================================================
;; :: Datadog alerts: what the alert bot found, most urgent first
;; :: ============================================================
;;
;; :: The alert bot (scripts/dd-alerts/) has Claude investigate every production
;; :: Datadog monitor that fires, and keeps one folder per alert episode under
;; :: $OUT_ROOT (default ~/.local/state/dd-alerts/alerts/):
;; ::   meta.json   monitor, group, trigger and recovery times (from the poller)
;; ::   alert.md    VERDICT / IMPACT / CONFIDENCE / SUMMARY lines, then the write-up
;; ::   alert.json  the code locations and links the write-up cites
;; :: `my/datadog-alerts' (SPC o D) lists them: firing and real first, then
;; :: still investigating, then recovered. NOISE, NOT_PROD and archived ones are
;; :: hidden until you press `a'. B opens the monitor at the time it fired.
;; ::
;; :: Reads and renders with the helpers of gitlab/reviews.el (the MR review
;; :: dashboard), so config.el loads this after modules/gitlab.

(require 'magit-section)

(defvar my/dd-alerts-scripts-dir
  (expand-file-name "../scripts/dd-alerts/" (file-truename doom-user-dir))
  "Directory of the alert bot's scripts and config.local.sh.")

(defvar my/dd-alerts--config nil
  "(OUT-ROOT . DD-SITE) as the bot sees them; read once per refresh.")

(defun my/dd-alerts--read-config ()
  "Read OUT_ROOT and DD_SITE from the bot's config.local.sh, with its defaults."
  (with-temp-buffer
    (call-process "bash" nil t nil "-c"
                  "[ -f \"$1\" ] && . \"$1\" >/dev/null 2>&1
s=\"${XDG_STATE_HOME:-$HOME/.local/state}/dd-alerts\"
printf '%s\\n%s' \"${OUT_ROOT:-$s/alerts}\" \"${DD_SITE:-datadoghq.com}\""
                  "dd-alerts"
                  (expand-file-name "config.local.sh" my/dd-alerts-scripts-dir))
    (let ((lines (split-string (buffer-string) "\n")))
      (cons (file-name-as-directory (car lines))
            (if (string-empty-p (or (cadr lines) "")) "datadoghq.com" (cadr lines))))))

(defun my/dd-alerts--out-root () (car my/dd-alerts--config))
(defun my/dd-alerts--archive-dir () (expand-file-name ".archive/" (my/dd-alerts--out-root)))

;; :: ------------------------------------------------------------
;; :: Reading investigations
;; :: ------------------------------------------------------------

(defun my/dd-alerts--md-body (text)
  "TEXT without its MONITOR/VERDICT/IMPACT/CONFIDENCE/SUMMARY header lines."
  (string-trim
   (replace-regexp-in-string "^\\(MONITOR\\|VERDICT\\|IMPACT\\|CONFIDENCE\\|SUMMARY\\):.*\n?" "" text)))

(defun my/dd-alerts--load (dir archived)
  "Return a plist for the investigation in DIR, or nil when DIR isn't one."
  (when-let ((meta (my/mr-review--read-json (expand-file-name "meta.json" dir))))
    (let* ((md-file (expand-file-name "alert.md" dir))
           (md (my/mr-review--read-file md-file))
           (json (my/mr-review--read-json (expand-file-name "alert.json" dir)))
           (warn-md (expand-file-name "alert.warn.md" dir)))
      (list :dir dir :archived archived :meta meta
            :id (plist-get meta :monitor_id)
            :title (or (plist-get meta :title) (plist-get meta :monitor_name) "?")
            :group (plist-get meta :group)
            :status (plist-get meta :status)
            :mode (plist-get meta :mode)
            :prod (plist-get meta :prod)
            :triggered (plist-get meta :triggered_at)
            :resolved (plist-get meta :resolved_at)
            :launched (plist-get meta :launched)
            :md-file (and md md-file)
            :verdict (my/mr-review--md-field md "VERDICT")
            :impact (my/mr-review--md-field md "IMPACT")
            :confidence (my/mr-review--md-field md "CONFIDENCE")
            :summary (my/mr-review--md-field md "SUMMARY")
            :body (and md (my/dd-alerts--md-body md))
            :code (plist-get json :code)
            :links (plist-get json :links)
            :warn-md (and (file-exists-p warn-md) warn-md)))))

(defun my/dd-alerts--firing-p (a) (null (plist-get a :resolved)))
(defun my/dd-alerts--urgent-p (a) (member (plist-get a :verdict) '("REAL" "NEEDS_HUMAN")))
(defun my/dd-alerts--quiet-p (a) (member (plist-get a :verdict) '("NOISE" "NOT_PROD")))

(defun my/dd-alerts--rank (a)
  "Sort rank of investigation A: what needs you first."
  (cond ((plist-get a :archived) 9)
        ((my/dd-alerts--quiet-p a) 7)
        ((and (my/dd-alerts--firing-p a) (my/dd-alerts--urgent-p a)) 0)
        ((not (plist-get a :md-file)) (if (my/dd-alerts--firing-p a) 1 4))
        ((not (my/dd-alerts--urgent-p a)) 2)   ; :: a write-up without a verdict
        (t 3)))                                ; :: real, but recovered

(defun my/dd-alerts--before-p (a b)
  (let ((ra (my/dd-alerts--rank a)) (rb (my/dd-alerts--rank b)))
    (if (/= ra rb) (< ra rb)
      (> (or (plist-get a :triggered) 0) (or (plist-get b :triggered) 0)))))

(defvar-local my/dd-alerts--show-all nil
  "Non-nil: also list NOISE, NOT_PROD and archived investigations.")

(defun my/dd-alerts--collect ()
  "Return every investigation (shown and hidden), most urgent first."
  (let (alerts)
    (dolist (spec (list (cons (my/dd-alerts--out-root) nil)
                        (cons (my/dd-alerts--archive-dir) t)))
      (when (file-directory-p (car spec))
        (dolist (d (directory-files (car spec) t "\\`[^.]"))
          (when-let ((a (and (file-directory-p d) (my/dd-alerts--load d (cdr spec)))))
            (push a alerts)))))
    (sort alerts #'my/dd-alerts--before-p)))

(defun my/dd-alerts--hidden-p (a)
  (and (not my/dd-alerts--show-all)
       (or (plist-get a :archived) (my/dd-alerts--quiet-p a))))

;; :: ------------------------------------------------------------
;; :: Rendering (font-lock-face, as in reviews.el)
;; :: ------------------------------------------------------------

(defalias 'my/dd-alerts--fl #'my/mr-reviews--fl)
(defalias 'my/dd-alerts--indent #'my/mr-reviews--indent)

(defun my/dd-alerts--ago (epoch) (my/mr-reviews--ago (seconds-to-time epoch)))

(defun my/dd-alerts--duration (seconds)
  (cond ((< seconds 60) (format "%ds" seconds))
        ((< seconds 3600) (format "%dm" (/ seconds 60)))
        ((< seconds 86400) (format "%dh %dm" (/ seconds 3600) (/ (% seconds 3600) 60)))
        (t (format "%dd %dh" (/ seconds 86400) (/ (% seconds 86400) 3600)))))

(defun my/dd-alerts--badge (a)
  (let ((v (plist-get a :verdict)))
    (cond ((equal v "REAL") (my/dd-alerts--fl "REAL" 'error))
          ((equal v "NEEDS_HUMAN") (my/dd-alerts--fl "NEEDS HUMAN" 'error))
          ((equal v "NOISE") (my/dd-alerts--fl "NOISE" 'shadow))
          ((equal v "NOT_PROD") (my/dd-alerts--fl "NOT PROD" 'shadow))
          ((plist-get a :md-file) (my/dd-alerts--fl (or v "NO VERDICT") 'error))
          ((or (plist-get a :archived) (not (my/dd-alerts--firing-p a)))
           (if (plist-get a :launched)
               (my/dd-alerts--fl "INVESTIGATING" 'font-lock-comment-face)
             (my/dd-alerts--fl "NO WRITE-UP" 'shadow)))
          (t (my/dd-alerts--fl "INVESTIGATING" 'font-lock-comment-face)))))

(defun my/dd-alerts--state (a)
  (cond ((not (my/dd-alerts--firing-p a)) (my/dd-alerts--fl "✓ recovered" 'success))
        ((equal (plist-get a :status) "Alert") (my/dd-alerts--fl "● ALERT" 'error))
        ((equal (plist-get a :status) "Warn") (my/dd-alerts--fl "● WARN" 'warning))
        (t (my/dd-alerts--fl (format "● %s" (plist-get a :status)) 'warning))))

(defun my/dd-alerts--heading (a)
  (let* ((trig (plist-get a :triggered))
         (res (plist-get a :resolved))
         (group (plist-get a :group))
         (details (delq nil
                        (list (and group (not (equal group "*"))
                                   (not (string-search group (plist-get a :title)))
                                   group)
                              (and (plist-get a :impact) (concat "impact " (plist-get a :impact)))
                              (plist-get a :confidence)
                              (and trig (concat "fired " (my/dd-alerts--ago trig)))
                              (and trig res (> res trig)
                                   (concat "lasted " (my/dd-alerts--duration (- res trig))))
                              (and (equal (plist-get a :mode) "missed") "caught up")
                              (and (plist-get a :archived) "archived")))))
    (concat (string-pad (my/dd-alerts--badge a) 14)
            (string-pad (my/dd-alerts--state a) 12)
            (my/dd-alerts--fl (truncate-string-to-width (plist-get a :title) 70 nil nil "…") 'bold)
            "  "
            (my/dd-alerts--fl (string-join details " · ") 'shadow))))

(defun my/dd-alerts--where (ref)
  (let ((path (plist-get ref :path)) (line (plist-get ref :line)))
    (concat (or (plist-get ref :repo) "?") "/" (or path "?")
            (if line (format ":%s" line) ""))))

(defun my/dd-alerts--insert (a)
  (let* ((dir (plist-get a :dir))
         (code (plist-get a :code))
         (links (plist-get a :links))
         (open-body (and (my/dd-alerts--urgent-p a) (my/dd-alerts--firing-p a))))
    (magit-insert-section (dd-alert dir (or (my/dd-alerts--quiet-p a) (plist-get a :archived)))
      (magit-insert-heading (my/dd-alerts--heading a))
      (when (plist-get a :summary)
        (insert (my/dd-alerts--indent (plist-get a :summary) "  ") "\n"))
      (unless (plist-get a :md-file)
        (insert (my/dd-alerts--indent
                 (my/dd-alerts--fl
                  (pcase (plist-get a :launched)
                    ("tab" "No write-up yet: Claude is investigating in a herdr tab (c to open it), or stopped early.")
                    ('nil "No investigation started: see the poll log.")
                    (_ "No write-up yet: Claude is investigating in the background (c opens it when done), or stopped early."))
                  'font-lock-comment-face)
                 "  ")
                "\n"))
      (let ((trig (plist-get a :triggered)) (res (plist-get a :resolved)))
        (insert (my/dd-alerts--indent
                 (my/dd-alerts--fl
                  (string-join
                   (delq nil (list (format "monitor %s" (plist-get a :id))
                                   (and trig (concat "fired " (format-time-string "%a %d %b %H:%M" (seconds-to-time trig))))
                                   (and res (concat "recovered " (format-time-string "%H:%M" (seconds-to-time res))))
                                   (and (plist-get a :prod) (concat "prod: " (plist-get a :prod)))
                                   (abbreviate-file-name dir)))
                   " · ")
                  'shadow)
                 "  ")
                "\n"))
      (when (plist-get a :body)
        (magit-insert-section (dd-alert-md dir (not open-body))
          (magit-insert-heading (my/dd-alerts--fl "  Investigation" 'magit-section-heading))
          (insert (my/dd-alerts--indent (my/mr-reviews--markdown (plist-get a :body)) "    ") "\n\n")))
      (when code
        (magit-insert-section (dd-alert-code-list dir)
          (magit-insert-heading (my/dd-alerts--fl (format "  Code (%d)" (length code)) 'magit-section-heading))
          (dolist (ref code)
            (magit-insert-section (dd-alert-code ref)
              (insert "    " (my/dd-alerts--fl (my/dd-alerts--where ref) 'font-lock-constant-face)
                      (if (plist-get ref :note)
                          (concat "  " (my/dd-alerts--fl (plist-get ref :note) 'shadow))
                        "")
                      "\n")))))
      (when links
        (magit-insert-section (dd-alert-link-list dir)
          (magit-insert-heading (my/dd-alerts--fl (format "  Links (%d)" (length links)) 'magit-section-heading))
          (dolist (l links)
            (magit-insert-section (dd-alert-link (plist-get l :url))
              (insert "    " (my/dd-alerts--fl (or (plist-get l :title) (plist-get l :url)) 'link) "\n")))))
      (when (plist-get a :warn-md)
        (magit-insert-section (dd-alert-file (plist-get a :warn-md))
          (insert "  " (my/dd-alerts--fl "Earlier WARN triage (alert.warn.md)" 'magit-section-heading) "\n")))
      (insert "\n"))))

(defconst my/dd-alerts-help
  "TAB fold  RET open  B monitor at alert time  b monitor now  c ask Claude  y copy  o write-up  J json  x archive  a show all  r refresh  q quit")

(defun my/dd-alerts--insert-header (all shown)
  (let ((firing (seq-filter (lambda (a) (and (my/dd-alerts--firing-p a) (not (plist-get a :archived))
                                             (not (equal (plist-get a :verdict) "NOT_PROD"))))
                            all))
        (hidden (- (length all) (length shown))))
    (insert (my/dd-alerts--fl
             (format "Datadog alerts: %d firing · %d need you · %d investigating\n"
                     (length firing)
                     (seq-count (lambda (a) (and (my/dd-alerts--urgent-p a) (not (plist-get a :archived)))) all)
                     (seq-count (lambda (a) (and (not (plist-get a :md-file)) (my/dd-alerts--firing-p a)
                                                 (not (plist-get a :archived))))
                                all))
             'bold))
    (insert (my/dd-alerts--fl
             (format "%s  (%s)\n%s\n\n"
                     (abbreviate-file-name (my/dd-alerts--out-root))
                     (cond (my/dd-alerts--show-all "showing everything, a to hide noise and archived")
                           ((> hidden 0) (format "%d noise / not prod / archived hidden, a to show" hidden))
                           (t "nothing hidden"))
                     my/dd-alerts-help)
             'font-lock-comment-face))))

;; :: ------------------------------------------------------------
;; :: Buffer and commands
;; :: ------------------------------------------------------------

(defvar-local my/dd-alerts--by-dir nil
  "Hash of investigation plists keyed by directory, for this buffer's sections.")

(defun my/dd-alerts-refresh ()
  "Re-read every investigation and redraw, keeping point and folding."
  (interactive)
  (setq my/dd-alerts--config (my/dd-alerts--read-config))
  (let* ((inhibit-read-only t)
         (ident (when-let ((s (magit-current-section))) (magit-section-ident s)))
         (line (line-number-at-pos))
         (all (my/dd-alerts--collect))
         (shown (seq-remove #'my/dd-alerts--hidden-p all)))
    (clrhash my/dd-alerts--by-dir)
    (dolist (a all) (puthash (plist-get a :dir) a my/dd-alerts--by-dir))
    (erase-buffer)
    (magit-insert-section (dd-alerts-root)
      (my/dd-alerts--insert-header all shown)
      (if shown
          (mapc #'my/dd-alerts--insert shown)
        (insert "Nothing to look at. The bot investigates production monitors as they fire.\n")))
    (if-let ((s (and ident (magit-get-section ident))))
        (goto-char (oref s start))
      (goto-char (point-min))
      (forward-line (1- line)))))

(defun my/dd-alerts--context ()
  "Return (ALERT THING) for point: THING is a (:code REF), (:link URL) or (:file PATH)."
  (let ((s (magit-current-section)) alert thing)
    (while s
      (pcase (oref s type)
        ('dd-alert-code (setq thing (list :code (oref s value))))
        ('dd-alert-link (setq thing (list :link (oref s value))))
        ('dd-alert-file (setq thing (list :file (oref s value))))
        ('dd-alert (setq alert (gethash (oref s value) my/dd-alerts--by-dir))))
      (setq s (oref s parent)))
    (list alert thing)))

(defun my/dd-alerts--alert ()
  (or (car (my/dd-alerts--context)) (user-error "No alert on this line")))

(defun my/dd-alerts--visit-code (a ref)
  "Open REF (repo/path/line from alert.json) in A's prod worktree."
  (let* ((repo (plist-get ref :repo))
         (wt (plist-get (plist-get (plist-get (plist-get a :meta) :prod_worktrees)
                                   (intern (concat ":" (or repo ""))))
                        :path))
         (file (and wt (plist-get ref :path) (expand-file-name (plist-get ref :path) wt))))
    (unless file (user-error "No prod worktree known for repo %s" repo))
    (unless (file-exists-p file) (user-error "%s isn't in the prod worktree (any more)" file))
    (find-file-other-window file)
    (when-let ((line (plist-get ref :line)))
      (goto-char (point-min))
      (forward-line (1- line))
      (recenter))))

(defun my/dd-alerts-visit ()
  "Open what's at point: cited code, a link, the WARN triage, or the write-up."
  (interactive)
  (pcase-let ((`(,a ,thing) (my/dd-alerts--context)))
    (pcase thing
      (`(:code ,ref) (my/dd-alerts--visit-code a ref))
      (`(:link ,url) (browse-url url))
      (`(:file ,path) (find-file-other-window path))
      (_ (if a (my/dd-alerts-open-md) (user-error "Nothing to open here"))))))

(defun my/dd-alerts-open-md ()
  "Open this alert's write-up (alert.md), or its meta.json while there is none."
  (interactive)
  (let ((a (my/dd-alerts--alert)))
    (find-file-other-window (or (plist-get a :md-file)
                                (expand-file-name "meta.json" (plist-get a :dir))))))

(defun my/dd-alerts-open-json ()
  "Open this alert's alert.json."
  (interactive)
  (let ((f (expand-file-name "alert.json" (plist-get (my/dd-alerts--alert) :dir))))
    (unless (file-exists-p f) (user-error "No alert.json yet"))
    (find-file-other-window f)))

(defun my/dd-alerts--monitor-url (a &optional at-alert)
  "URL of A's monitor; AT-ALERT: its status page from an hour before it fired
until 15 minutes after it recovered (or now, while it is firing)."
  (let* ((base (format "https://app.%s/monitors/%s" (cdr my/dd-alerts--config) (plist-get a :id)))
         (trig (plist-get a :triggered))
         (res (plist-get a :resolved)))
    (if (not (and at-alert trig))
        base
      (format "%s?from_ts=%d000&to_ts=%d000&live=false"
              base (- trig 3600) (if res (+ res 900) (floor (float-time)))))))

(defun my/dd-alerts-browse-at-alert ()
  "Open the monitor in Datadog at the time this alert fired."
  (interactive)
  (browse-url (my/dd-alerts--monitor-url (my/dd-alerts--alert) t)))

(defun my/dd-alerts-browse ()
  "Open the monitor in Datadog, live."
  (interactive)
  (browse-url (my/dd-alerts--monitor-url (my/dd-alerts--alert))))

(defun my/dd-alerts-copy ()
  "Copy the link or code location at point, else the summary and monitor link."
  (interactive)
  (pcase-let ((`(,a ,thing) (my/dd-alerts--context)))
    (unless a (user-error "No alert on this line"))
    (let ((text (pcase thing
                  (`(:code ,ref) (my/dd-alerts--where ref))
                  (`(:link ,url) url)
                  (_ (string-join (delq nil (list (plist-get a :title) (plist-get a :summary)
                                                  (my/dd-alerts--monitor-url a t)))
                                  "\n")))))
      (kill-new text)
      (message "Copied: %s" (truncate-string-to-width (car (split-string text "\n")) 80 nil nil "…")))))

(defun my/dd-alerts-continue ()
  "Talk to the Claude session behind this alert, in herdr.
Focuses its tab if it's open, else resumes the session in a new tab."
  (interactive)
  (let* ((a (my/dd-alerts--alert))
         (out (generate-new-buffer " *dd-alerts-open*")))
    (message "Opening the investigation in herdr...")
    (make-process
     :name "dd-alerts-open" :buffer out :noquery t
     :command (list (expand-file-name "dd-alerts-open.sh" my/dd-alerts-scripts-dir) (plist-get a :dir))
     :sentinel
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (let ((text (string-trim (with-current-buffer out (buffer-string)))))
           (kill-buffer out)
           (message "%s" (if (string-empty-p text) "dd-alerts-open.sh finished" text))))))))

(defun my/dd-alerts-archive ()
  "Move this alert's folder to the archive (hidden until `a')."
  (interactive)
  (let* ((a (my/dd-alerts--alert))
         (dir (directory-file-name (plist-get a :dir))))
    (when (plist-get a :archived) (user-error "Already archived"))
    (when (y-or-n-p (format "%sArchive %s? "
                            (if (my/dd-alerts--firing-p a) "It is still firing. " "")
                            (plist-get a :title)))
      (make-directory (my/dd-alerts--archive-dir) t)
      (rename-file dir (expand-file-name (file-name-nondirectory dir) (my/dd-alerts--archive-dir)))
      (my/dd-alerts-refresh))))

(defun my/dd-alerts-toggle-all ()
  "Show or hide NOISE, NOT_PROD and archived alerts."
  (interactive)
  (setq my/dd-alerts--show-all (not my/dd-alerts--show-all))
  (my/dd-alerts-refresh))

(defvar my/dd-alerts-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'my/dd-alerts-visit)
    (define-key map (kbd "B") #'my/dd-alerts-browse-at-alert)
    (define-key map (kbd "b") #'my/dd-alerts-browse)
    (define-key map (kbd "c") #'my/dd-alerts-continue)
    (define-key map (kbd "y") #'my/dd-alerts-copy)
    (define-key map (kbd "o") #'my/dd-alerts-open-md)
    (define-key map (kbd "J") #'my/dd-alerts-open-json)
    (define-key map (kbd "x") #'my/dd-alerts-archive)
    (define-key map (kbd "a") #'my/dd-alerts-toggle-all)
    (define-key map (kbd "r") #'my/dd-alerts-refresh)
    map)
  "Keymap for `my/dd-alerts-mode'.  Its parent is `magit-section-mode-map'.")

(define-derived-mode my/dd-alerts-mode magit-section-mode "DD-Alerts"
  "Every Datadog alert investigation the alert bot wrote, one section per alert."
  (setq my/dd-alerts--by-dir (make-hash-table :test #'equal))
  (setq-local revert-buffer-function (lambda (&rest _) (my/dd-alerts-refresh)))
  (visual-line-mode 1))

;; :: Evil normal state, as in reviews.el: `evil-define-key*' so these beat evil's own keys.
(after! evil
  (evil-define-key* 'normal my/dd-alerts-mode-map
    (kbd "<tab>") #'magit-section-toggle
    (kbd "TAB") #'magit-section-toggle
    (kbd "<backtab>") #'magit-section-cycle-global
    (kbd "RET") #'my/dd-alerts-visit
    "1" #'magit-section-show-level-1-all
    "2" #'magit-section-show-level-2-all
    "3" #'magit-section-show-level-3-all
    "4" #'magit-section-show-level-4-all
    (kbd "C-j") #'magit-section-forward
    (kbd "C-k") #'magit-section-backward
    "gj" #'magit-section-forward-sibling
    "gk" #'magit-section-backward-sibling
    "^" #'magit-section-up
    "B" #'my/dd-alerts-browse-at-alert
    "b" #'my/dd-alerts-browse
    "c" #'my/dd-alerts-continue
    "y" #'my/dd-alerts-copy
    "o" #'my/dd-alerts-open-md
    "J" #'my/dd-alerts-open-json
    "x" #'my/dd-alerts-archive
    "a" #'my/dd-alerts-toggle-all
    "r" #'my/dd-alerts-refresh
    "gr" #'my/dd-alerts-refresh
    "q" #'quit-window))

(defun my/datadog-alerts ()
  "Show every Datadog alert investigation in one buffer (see the top of datadog-alerts.el)."
  (interactive)
  (let ((buf (get-buffer-create "*Datadog alerts*")))
    (with-current-buffer buf
      ;; :: Enter the mode only once: re-entering it would drop the folding state.
      (unless (derived-mode-p 'my/dd-alerts-mode) (my/dd-alerts-mode))
      ;; :: Doom hides *-named, file-less buffers from SPC b b; this one is real.
      (setq-local doom-real-buffer-p t)
      (my/dd-alerts-refresh))
    (switch-to-buffer buf)))

(map! :leader
      :prefix "o"
      :desc "Datadog alerts" "D" #'my/datadog-alerts)

(provide 'datadog-alerts)
;;; datadog-alerts.el ends here
