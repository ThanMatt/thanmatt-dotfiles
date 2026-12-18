;;; gitlab/reviews.el --- GitLab: AI MR review dashboard -*- lexical-binding: t; -*-

;; :: ============================================================
;; :: AI MR reviews: everything the review bot wrote, in one buffer
;; :: ============================================================
;;
;; :: The MR review bot (scripts/mr-review/) checks each MR out as a worktree
;; :: <WT_ROOT>/<repo>-mr-<iid>/ and has Claude write two files there:
;; :: .mr-review.md (verdict, findings, questions for you) and .mr-review.json
;; :: (the same findings, ready to post). `my/gitlab-mr-reviews' (SPC o g v)
;; :: shows all of them in one buffer, most urgent first:
;; ::
;; ::   one foldable section per MR (NEEDS_HUMAN, CHANGES, no verdict,
;; ::   still reviewing, LGTM), each holding
;; ::     Review           the Markdown, without its header lines
;; ::     Findings         the JSON findings, marked once drafted on GitLab
;; ::     Earlier reviews  older reviews of the same MR (.mr-review.<sha>.md)
;; ::
;; :: P on a finding drafts it on GitLab through mr-review-post.sh (drafts
;; :: stay private until you submit the review). R reviews the MR again from
;; :: scratch in a new session (mr-review-poll.sh --only), also for one stuck on
;; :: REVIEWING because its session died. MRs that mr-review-clean.sh
;; :: has finished keep their files in $STATE_DIR/archive/; `a' shows those.
;; :: WT_ROOT is read from scripts/mr-review/config.local.sh, as the bot reads it.

(require 'magit-section)

(defvar my/mr-review-scripts-dir
  (expand-file-name "../scripts/mr-review/" (file-truename doom-user-dir))
  "Directory of the MR review bot's scripts and config.local.sh.")

(defvar my/mr-review-worktrees-dir nil
  "Where the bot puts MR worktrees.  nil: read WT_ROOT from config.local.sh.")

(defun my/mr-review--worktrees-dir ()
  "Return the bot's worktree root, with the defaults the bot uses."
  (or my/mr-review-worktrees-dir
      (with-temp-buffer
        (call-process "bash" nil t nil "-c"
                      "[ -f \"$1\" ] && . \"$1\" >/dev/null 2>&1
printf %s \"${WT_ROOT:-${REPOS_ROOT:-$HOME/dev}/worktrees}\""
                      "mr-review"
                      (expand-file-name "config.local.sh" my/mr-review-scripts-dir))
        (file-name-as-directory (string-trim (buffer-string))))))

(defun my/mr-review--state-dir ()
  "Return the bot's state directory ($XDG_STATE_HOME/mr-review)."
  (expand-file-name "mr-review/" (or (getenv "XDG_STATE_HOME") "~/.local/state")))

;; :: ------------------------------------------------------------
;; :: Reading review files
;; :: ------------------------------------------------------------

(defun my/mr-review--read-file (file)
  "Return the contents of FILE, or nil if it can't be read."
  (when (file-readable-p file)
    (with-temp-buffer
      (insert-file-contents file)
      (buffer-string))))

(defun my/mr-review--read-json (file)
  "Parse FILE as JSON into plists, or return nil."
  (when (file-readable-p file)
    (condition-case nil
        (with-temp-buffer
          (insert-file-contents file)
          (json-parse-buffer :object-type 'plist :array-type 'list
                             :null-object nil :false-object nil))
      (error nil))))

(defun my/mr-review--md-field (text field)
  "Return the value of the `FIELD:' header line in TEXT."
  (when (and text (string-match (format "^%s:[ \t]*\\(.*\\)$" field) text))
    (string-trim (match-string 1 text))))

(defun my/mr-review--md-body (text)
  "TEXT without the MR/VERDICT/CONFIDENCE/SUMMARY header lines."
  (string-trim
   (replace-regexp-in-string "^\\(MR\\|VERDICT\\|CONFIDENCE\\|SUMMARY\\):.*\n?" "" text)))

(defun my/mr-review--url-key (url)
  "Return group/project!iid for an MR URL."
  (when (and url (string-match "\\`https?://[^/]+/\\(.+\\)/-/merge_requests/\\([0-9]+\\)" url))
    (format "%s!%s" (match-string 1 url) (match-string 2 url))))

(defun my/mr-review--mtime (file)
  (file-attribute-modification-time (file-attributes file)))

(defun my/mr-review--posted (dir head)
  "Ids of findings drafted from the review of HEAD in DIR."
  (let ((text (my/mr-review--read-file (expand-file-name ".mr-review.posted" dir)))
        ids)
    (when (and text head)
      (dolist (line (split-string text "\n" t))
        (let ((parts (split-string line)))
          (when (equal (car parts) head)
            (push (string-to-number (or (nth 1 parts) "")) ids)))))
    ids))

(defun my/mr-review--pending-p (key)
  "Non-nil when the bot is waiting to re-review KEY (new commits pushed)."
  (when key
    (let* ((name (replace-regexp-in-string "[/!]" "_" key))
           (text (my/mr-review--read-file
                  (expand-file-name (concat "mrs/" name) (my/mr-review--state-dir)))))
      (and text (string-match "^PENDING_SHA=\\(.+\\)$" text)))))

(defun my/mr-review--load (dir archived)
  "Return a plist for the review in DIR, or nil when there is none.
ARCHIVED means DIR is under the archive (the MR is finished)."
  (let ((name (file-name-nondirectory (directory-file-name dir))))
    (when (string-match "\\`\\(.+\\)-mr-\\([0-9]+\\)\\'" name)
      (let* ((repo (match-string 1 name))
             (iid (match-string 2 name))
             (md-file (expand-file-name ".mr-review.md" dir))
             (json-file (expand-file-name ".mr-review.json" dir))
             (md (my/mr-review--read-file md-file))
             (json (my/mr-review--read-json json-file))
             (meta (my/mr-review--read-json (expand-file-name ".mr-meta.json" dir)))
             (url (or (plist-get meta :web_url) (my/mr-review--md-field md "MR")
                      (plist-get json :mr)))
             (key (or (plist-get meta :key) (my/mr-review--url-key url)))
             (head (plist-get json :head_sha)))
        (unless (and archived (not md) (not json))
          (list :dir dir :repo repo :iid iid :archived archived
                :short (format "%s!%s" repo iid) :key key :url url
                :title (plist-get meta :title) :author (plist-get meta :author)
                :source (plist-get meta :source_branch) :target (plist-get meta :target_branch)
                :md-file (and md md-file) :json-file (and json json-file)
                :verdict (my/mr-review--md-field md "VERDICT")
                :confidence (my/mr-review--md-field md "CONFIDENCE")
                :summary (my/mr-review--md-field md "SUMMARY")
                :body (and md (my/mr-review--md-body md))
                :findings (plist-get json :findings)
                :posted (my/mr-review--posted dir head)
                :pending (and (not archived) (my/mr-review--pending-p key))
                :earlier (sort (directory-files dir t "\\`\\.mr-review\\..+\\.md\\'")
                               (lambda (a b) (time-less-p (my/mr-review--mtime b)
                                                          (my/mr-review--mtime a))))
                :mtime (my/mr-review--mtime (if md md-file dir))))))))

(defun my/mr-review--rank (r)
  "Sort rank of review R: what needs you first."
  (cond ((plist-get r :archived) 9)
        (t (pcase (plist-get r :verdict)
             ("NEEDS_HUMAN" 0) ("CHANGES" 1) ("LGTM" 4)
             (_ (if (plist-get r :md-file) 2 3))))))

(defun my/mr-review--before-p (a b)
  (let ((ra (my/mr-review--rank a)) (rb (my/mr-review--rank b)))
    (if (/= ra rb) (< ra rb)
      (time-less-p (plist-get b :mtime) (plist-get a :mtime)))))

(defvar-local my/mr-reviews--show-archived nil
  "Non-nil: also list MRs that mr-review-clean.sh has finished.")

(defun my/mr-reviews--collect ()
  "Return every review, most urgent first."
  (let (reviews)
    (dolist (spec (list (cons (my/mr-review--worktrees-dir) nil)
                        (and my/mr-reviews--show-archived
                             (cons (expand-file-name "archive/" (my/mr-review--state-dir)) t))))
      (when (and spec (file-directory-p (car spec)))
        (dolist (d (directory-files (car spec) t "-mr-[0-9]+\\'"))
          (when-let ((r (and (file-directory-p d) (my/mr-review--load d (cdr spec)))))
            (push r reviews)))))
    (sort reviews #'my/mr-review--before-p)))

;; :: ------------------------------------------------------------
;; :: Rendering
;; :: ------------------------------------------------------------
;; :: Everything uses `font-lock-face', not `face': font-lock owns `face' in
;; :: this buffer and would strip it (the same reason magit does this).

(defun my/mr-reviews--fl (string face)
  (propertize string 'font-lock-face face))

(defun my/mr-reviews--indent (string prefix)
  "STRING shown indented by PREFIX, also on wrapped lines."
  (propertize string 'line-prefix prefix 'wrap-prefix prefix))

(defun my/mr-reviews--markdown (text)
  "TEXT fontified as GitHub Markdown, with faces moved to `font-lock-face'."
  (if (not (fboundp 'gfm-mode))
      text
    (with-temp-buffer
      (insert text)
      (delay-mode-hooks (gfm-mode))
      (font-lock-ensure)
      (let ((out (buffer-substring-no-properties (point-min) (point-max)))
            (pos (point-min)))
        (while (< pos (point-max))
          (let ((next (next-single-property-change pos 'face nil (point-max)))
                (face (get-text-property pos 'face)))
            (when face
              (put-text-property (1- pos) (1- next) 'font-lock-face face out))
            (setq pos next)))
        out))))

(defun my/mr-reviews--ago (time)
  (let ((s (floor (float-time (time-subtract nil time)))))
    (cond ((< s 60) "just now")
          ((< s 3600) (format "%dm ago" (/ s 60)))
          ((< s 86400) (format "%dh ago" (/ s 3600)))
          (t (format "%dd ago" (/ s 86400))))))

(defun my/mr-reviews--badge (r)
  (let ((v (plist-get r :verdict)))
    (cond ((equal v "NEEDS_HUMAN") (my/mr-reviews--fl "NEEDS HUMAN" 'error))
          ((equal v "CHANGES") (my/mr-reviews--fl "CHANGES" 'warning))
          ((equal v "LGTM") (my/mr-reviews--fl "LGTM" 'success))
          ((plist-get r :md-file) (my/mr-reviews--fl (or v "NO VERDICT") 'error))
          ((plist-get r :archived) (my/mr-reviews--fl "NO REVIEW" 'shadow))
          (t (my/mr-reviews--fl "REVIEWING" 'font-lock-comment-face)))))

(defun my/mr-reviews--severity-face (sev)
  (pcase sev ("blocking" 'error) ("should" 'warning) (_ 'shadow)))

(defun my/mr-reviews--heading (r)
  (let* ((findings (plist-get r :findings))
         (drafted (length (plist-get r :posted)))
         (blocking (seq-count (lambda (f) (equal (plist-get f :severity) "blocking")) findings))
         (details (delq nil
                        (list (and findings (format "%d finding%s" (length findings)
                                                    (if (= (length findings) 1) "" "s")))
                              (and (> blocking 0) (format "%d blocking" blocking))
                              (and (> drafted 0) (format "%d drafted" drafted))
                              (plist-get r :confidence)
                              (my/mr-reviews--ago (plist-get r :mtime))
                              (and (plist-get r :archived) "finished")))))
    (concat (string-pad (my/mr-reviews--badge r) 12)
            (my/mr-reviews--fl (string-pad (plist-get r :short) 18) 'bold)
            (if (plist-get r :title)
                (concat (truncate-string-to-width (plist-get r :title) 70 nil nil "…") "  ")
              "")
            (my/mr-reviews--fl (string-join details " · ") 'shadow))))

(defun my/mr-reviews--insert-finding (r f)
  (let* ((id (plist-get f :id))
         (sev (or (plist-get f :severity) "?"))
         (path (plist-get f :path))
         (line (plist-get f :line))
         (where (cond ((and path line) (format "%s:%s" path line))
                      (path path)
                      (t "(whole MR)"))))
    (magit-insert-section (mr-review-finding (cons (plist-get r :dir) id) t)
      (magit-insert-heading
        (concat "    "
                (my/mr-reviews--fl (format "#%-3s" id) 'bold)
                (my/mr-reviews--fl (string-pad sev 9) (my/mr-reviews--severity-face sev))
                (my/mr-reviews--fl where 'font-lock-constant-face)
                (when (equal (plist-get f :side) "old") (my/mr-reviews--fl "  (old side)" 'shadow))
                (when (member id (plist-get r :posted)) (my/mr-reviews--fl "  ✓ drafted" 'success))))
      (insert (my/mr-reviews--indent
               (my/mr-reviews--markdown (string-trim (or (plist-get f :body) "")))
               "        ")
              "\n\n"))))

(defun my/mr-reviews--insert-review (r)
  (let* ((dir (plist-get r :dir))
         (findings (plist-get r :findings))
         (earlier (plist-get r :earlier))
         (hide (or (plist-get r :archived) (not (plist-get r :md-file))
                   (equal (plist-get r :verdict) "LGTM"))))
    (magit-insert-section (mr-review dir hide)
      (magit-insert-heading (my/mr-reviews--heading r))
      (let ((info (delq nil (list (and (plist-get r :author) (concat "by " (plist-get r :author)))
                                  (and (plist-get r :source)
                                       (format "%s → %s" (plist-get r :source) (plist-get r :target)))
                                  (abbreviate-file-name dir)))))
        (when (plist-get r :summary)
          (insert (my/mr-reviews--indent (plist-get r :summary) "  ") "\n"))
        (unless (plist-get r :md-file)
          (insert (my/mr-reviews--indent
                   (my/mr-reviews--fl "No .mr-review.md yet: Claude is still reviewing, or stopped early (R restarts it)."
                                      'font-lock-comment-face)
                   "  ")
                  "\n"))
        (when (plist-get r :pending)
          (insert (my/mr-reviews--indent
                   (my/mr-reviews--fl "↻ New commits pushed; a re-review is queued." 'warning) "  ")
                  "\n"))
        (insert (my/mr-reviews--indent (my/mr-reviews--fl (string-join info " · ") 'shadow) "  ")
                "\n"))
      (when (plist-get r :body)
        (magit-insert-section (mr-review-md dir t)
          (magit-insert-heading (my/mr-reviews--fl "  Review" 'magit-section-heading))
          (insert (my/mr-reviews--indent (my/mr-reviews--markdown (plist-get r :body)) "    ")
                  "\n\n")))
      (when findings
        (magit-insert-section (mr-review-findings dir t)
          (magit-insert-heading
            (my/mr-reviews--fl (format "  Findings (%d)" (length findings)) 'magit-section-heading))
          (dolist (f findings) (my/mr-reviews--insert-finding r f))))
      (when earlier
        (magit-insert-section (mr-review-earlier dir t)
          (magit-insert-heading
            (my/mr-reviews--fl (format "  Earlier reviews (%d)" (length earlier)) 'magit-section-heading))
          (dolist (file earlier)
            (magit-insert-section (mr-review-earlier-file file)
              (insert "    "
                      (string-pad (replace-regexp-in-string
                                   "\\`\\.mr-review\\.\\(.+\\)\\.md\\'" "\\1"
                                   (file-name-nondirectory file))
                                  12)
                      (my/mr-reviews--fl (my/mr-reviews--ago (my/mr-review--mtime file)) 'shadow)
                      "\n")))))
      (insert "\n"))))

(defconst my/mr-reviews-help
  "TAB fold  1-4 depth  RET open  P draft on GitLab  R re-review  y copy  b browser  m magit  J json  a finished  r refresh  q quit")

(defun my/mr-reviews--insert-header (reviews)
  (let ((open (seq-remove (lambda (r) (plist-get r :archived)) reviews))
        (count (lambda (v l) (seq-count (lambda (r) (equal (plist-get r :verdict) v)) l))))
    (insert (my/mr-reviews--fl
             (format "AI MR reviews: %d open · %d need you · %d with changes\n"
                     (length open) (funcall count "NEEDS_HUMAN" open) (funcall count "CHANGES" open))
             'bold))
    (insert (my/mr-reviews--fl
             (format "%s  (finished MRs %s)\n%s\n\n"
                     (abbreviate-file-name (my/mr-review--worktrees-dir))
                     (if my/mr-reviews--show-archived "shown" "hidden, a to show")
                     my/mr-reviews-help)
             'font-lock-comment-face))))

;; :: ------------------------------------------------------------
;; :: Buffer and commands
;; :: ------------------------------------------------------------

(defvar-local my/mr-reviews--by-dir nil
  "Hash of review plists keyed by directory, for the sections in this buffer.")

(defun my/mr-reviews-refresh ()
  "Re-read every review and redraw, keeping point and folding."
  (interactive)
  (let ((inhibit-read-only t)
        (ident (when-let ((s (magit-current-section))) (magit-section-ident s)))
        (line (line-number-at-pos))
        (reviews (my/mr-reviews--collect)))
    (clrhash my/mr-reviews--by-dir)
    (dolist (r reviews) (puthash (plist-get r :dir) r my/mr-reviews--by-dir))
    (erase-buffer)
    (magit-insert-section (mr-reviews-root)
      (my/mr-reviews--insert-header reviews)
      (if reviews
          (mapc #'my/mr-reviews--insert-review reviews)
        (insert "No reviews yet.\n")))
    (if-let ((s (and ident (magit-get-section ident))))
        (goto-char (oref s start))
      (goto-char (point-min))
      (forward-line (1- line)))))

(defun my/mr-reviews--context ()
  "Return (REVIEW FINDING FILE) for the section at point; any may be nil."
  (let ((s (magit-current-section)) review finding file)
    (while s
      (pcase (oref s type)
        ('mr-review-finding (setq finding (oref s value)))
        ('mr-review-earlier-file (setq file (oref s value)))
        ('mr-review (setq review (gethash (oref s value) my/mr-reviews--by-dir))))
      (setq s (oref s parent)))
    (list review
          (and review finding
               (seq-find (lambda (f) (equal (plist-get f :id) (cdr finding)))
                         (plist-get review :findings)))
          file)))

(defun my/mr-reviews--review ()
  (or (car (my/mr-reviews--context)) (user-error "No MR on this line")))

(defun my/mr-reviews--visit-finding (r f)
  "Open the code finding F of review R points at."
  (let ((default-directory (file-name-as-directory (plist-get r :dir)))
        (path (plist-get f :path))
        (line (plist-get f :line)))
    (cond
     ((plist-get r :archived) (user-error "The worktree is gone (MR finished)"))
     ((null path) (user-error "This finding is about the whole MR"))
     ((and (equal (plist-get f :side) "old") (plist-get r :target))
      (magit-find-file-other-window (concat "origin/" (plist-get r :target))
                                    (or (plist-get f :old_path) path)))
     (t (find-file-other-window (expand-file-name path))))
    (when line
      (goto-char (point-min))
      (forward-line (1- line))
      (recenter))))

(defun my/mr-reviews-visit ()
  "Open what's at point: a finding's code, an earlier review, or the review."
  (interactive)
  (pcase-let ((`(,r ,f ,file) (my/mr-reviews--context)))
    (cond (file (find-file-other-window file))
          (f (my/mr-reviews--visit-finding r f))
          (r (my/mr-reviews-open-md))
          (t (user-error "Nothing to open here")))))

(defun my/mr-reviews-open-md ()
  "Open this MR's .mr-review.md."
  (interactive)
  (find-file-other-window
   (or (plist-get (my/mr-reviews--review) :md-file) (user-error "No review written yet"))))

(defun my/mr-reviews-open-json ()
  "Open this MR's .mr-review.json."
  (interactive)
  (find-file-other-window
   (or (plist-get (my/mr-reviews--review) :json-file) (user-error "No findings JSON for this review"))))

(defun my/mr-reviews-browse ()
  "Open this MR in the browser."
  (interactive)
  (browse-url (or (plist-get (my/mr-reviews--review) :url) (user-error "No MR URL known"))))

(defun my/mr-reviews-copy ()
  "Copy the finding's comment text, or the MR URL."
  (interactive)
  (pcase-let ((`(,r ,f ,_) (my/mr-reviews--context)))
    (unless r (user-error "No MR on this line"))
    (let ((text (if f (plist-get f :body) (plist-get r :url))))
      (kill-new text)
      (message (if f "Copied finding #%s" "Copied %s") (if f (plist-get f :id) text)))))

(defun my/mr-reviews-magit ()
  "Open magit in this MR's worktree."
  (interactive)
  (let ((r (my/mr-reviews--review)))
    (when (plist-get r :archived) (user-error "The worktree is gone (MR finished)"))
    (magit-status-setup-buffer (plist-get r :dir))))

(defun my/mr-reviews-toggle-archived ()
  "Show or hide MRs that mr-review-clean.sh has finished."
  (interactive)
  (setq my/mr-reviews--show-archived (not my/mr-reviews--show-archived))
  (my/mr-reviews-refresh))

(defun my/mr-reviews--run-post (dash r selection force)
  "Run mr-review-post.sh for SELECTION of review R; redraw DASH when done."
  (let* ((out (get-buffer-create "*mr-review-post*"))
         (cmd (append (list (expand-file-name "mr-review-post.sh" my/mr-review-scripts-dir)
                            (plist-get r :dir) selection)
                      (and force '("--force")))))
    (with-current-buffer out
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "$ " (mapconcat #'shell-quote-argument cmd " ") "\n\n")))
    (message "Drafting %s on %s..." selection (plist-get r :short))
    (make-process
     :name "mr-review-post" :buffer out :command cmd :noquery t
     :sentinel
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (let ((code (process-exit-status proc)))
           (if (and (= code 3) (not force)
                    (y-or-n-p (format "%s has new commits since this review, so lines may be off. Draft anyway? "
                                      (plist-get r :short))))
               (my/mr-reviews--run-post dash r selection t)
             (display-buffer out)
             (message (if (= code 0)
                          "Drafted. Only you see them until you submit the review on GitLab."
                        "mr-review-post.sh failed (exit %d); see *mr-review-post*")
                      code)
             (when (buffer-live-p dash)
               (with-current-buffer dash (my/mr-reviews-refresh))))))))))

(defun my/mr-reviews-post ()
  "Draft the finding at point on GitLab, or choose findings of the MR at point.
Drafts are visible only to you until you submit the review in GitLab."
  (interactive)
  (pcase-let ((`(,r ,f ,_) (my/mr-reviews--context)))
    (unless r (user-error "No MR on this line"))
    (when (plist-get r :archived) (user-error "This MR is finished"))
    (unless (plist-get r :json-file) (user-error "This review has no findings JSON"))
    (let ((selection (if f
                         (number-to-string (plist-get f :id))
                       (completing-read "Draft which findings (all, blocking, should, nit or ids like 1,3): "
                                        '("blocking" "should" "nit" "all")))))
      (when (string-empty-p selection) (user-error "Nothing chosen"))
      (when (y-or-n-p (format "Create GitLab draft comment(s) for %s on %s? "
                              (if f (concat "#" selection) selection) (plist-get r :short)))
        (my/mr-reviews--run-post (current-buffer) r selection nil)))))

(defun my/mr-reviews--run-rereview (dash r force)
  "Have the bot review R again in a new session; redraw DASH when it started.
FORCE starts it even though the MR's current session is still busy."
  (let* ((out (get-buffer-create "*mr-review-rereview*"))
         (short (plist-get r :short))
         (cmd (append (list (expand-file-name "mr-review-poll.sh" my/mr-review-scripts-dir)
                            "--only" (plist-get r :key))
                      (and force '("--force")))))
    (with-current-buffer out
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "$ " (mapconcat #'shell-quote-argument cmd " ") "\n\n")))
    (message "Starting a new review of %s..." short)
    (make-process
     :name "mr-review-rereview" :buffer out :command cmd :noquery t
     :sentinel
     (lambda (proc _event)
       (when (memq (process-status proc) '(exit signal))
         (let ((code (process-exit-status proc)))
           (cond
            ((and (= code 4) (not force))
             (if (y-or-n-p (format "%s still has a busy review session. Start a second one anyway? " short))
                 (my/mr-reviews--run-rereview dash r t)
               (message "Left the running review of %s alone" short)))
            ((= code 0) (message "%s is being reviewed again" short))
            (t (display-buffer out)
               (message "Review of %s didn't start (exit %d); see *mr-review-rereview*" short code)))
           (when (buffer-live-p dash)
             (with-current-buffer dash (my/mr-reviews-refresh)))))))))

(defun my/mr-reviews-rereview ()
  "Review the MR at point again from scratch, in a new Claude session.
Use it when a review never finished, or to get a second one.  A review that is
already there is kept under Earlier reviews."
  (interactive)
  (let ((r (my/mr-reviews--review)))
    (when (plist-get r :archived) (user-error "This MR is finished"))
    (unless (plist-get r :key) (user-error "Don't know which GitLab project this MR is in"))
    (when (y-or-n-p (format (if (plist-get r :md-file)
                                "Review %s again? The current review moves to Earlier reviews. "
                              "Restart the review of %s? ")
                            (plist-get r :short)))
      (my/mr-reviews--run-rereview (current-buffer) r nil))))

(defvar my/mr-reviews-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") #'my/mr-reviews-visit)
    (define-key map (kbd "o") #'my/mr-reviews-open-md)
    (define-key map (kbd "J") #'my/mr-reviews-open-json)
    (define-key map (kbd "P") #'my/mr-reviews-post)
    (define-key map (kbd "R") #'my/mr-reviews-rereview)
    (define-key map (kbd "y") #'my/mr-reviews-copy)
    (define-key map (kbd "b") #'my/mr-reviews-browse)
    (define-key map (kbd "m") #'my/mr-reviews-magit)
    (define-key map (kbd "a") #'my/mr-reviews-toggle-archived)
    (define-key map (kbd "r") #'my/mr-reviews-refresh)
    map)
  "Keymap for `my/mr-reviews-mode'.  Its parent is `magit-section-mode-map'.")

(define-derived-mode my/mr-reviews-mode magit-section-mode "MR-Reviews"
  "Every AI MR review the review bot wrote, one foldable section per MR."
  (setq my/mr-reviews--by-dir (make-hash-table :test #'equal))
  (setq-local revert-buffer-function (lambda (&rest _) (my/mr-reviews-refresh)))
  (visual-line-mode 1))

;; :: Evil normal state, as in dash.el: `evil-define-key*' (the function form)
;; :: so the bindings land in this mode's map and beat evil's own keys.
(after! evil
  (evil-define-key* 'normal my/mr-reviews-mode-map
    (kbd "<tab>") #'magit-section-toggle
    (kbd "TAB") #'magit-section-toggle
    (kbd "<backtab>") #'magit-section-cycle-global
    (kbd "RET") #'my/mr-reviews-visit
    "1" #'magit-section-show-level-1-all
    "2" #'magit-section-show-level-2-all
    "3" #'magit-section-show-level-3-all
    "4" #'magit-section-show-level-4-all
    (kbd "C-j") #'magit-section-forward
    (kbd "C-k") #'magit-section-backward
    "gj" #'magit-section-forward-sibling
    "gk" #'magit-section-backward-sibling
    "^" #'magit-section-up
    "o" #'my/mr-reviews-open-md
    "J" #'my/mr-reviews-open-json
    "P" #'my/mr-reviews-post
    "R" #'my/mr-reviews-rereview
    "y" #'my/mr-reviews-copy
    "b" #'my/mr-reviews-browse
    "m" #'my/mr-reviews-magit
    "a" #'my/mr-reviews-toggle-archived
    "r" #'my/mr-reviews-refresh
    "gr" #'my/mr-reviews-refresh
    "q" #'quit-window))

(defun my/gitlab-mr-reviews ()
  "Show every AI MR review in one buffer (see the top of gitlab/reviews.el).
Opens in the current window as a normal buffer, not a split or popup."
  (interactive)
  (let ((buf (get-buffer-create "*MR reviews*")))
    (with-current-buffer buf
      ;; :: Enter the mode only once: re-entering it would drop the folding state.
      (unless (derived-mode-p 'my/mr-reviews-mode) (my/mr-reviews-mode))
      ;; :: Doom calls *-named, file-less buffers "unreal" and hides them from
      ;; :: SPC b b and the workspace; this makes it a buffer like any other.
      (setq-local doom-real-buffer-p t)
      (my/mr-reviews-refresh))
    (switch-to-buffer buf)))

;;; reviews.el ends here
