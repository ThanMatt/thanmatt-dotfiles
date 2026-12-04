;;; modules/bq-browser.el -*- lexical-binding: t; -*-
;; :: Read-only BigQuery browser over the `bq' CLI. Same shape as the Postgres
;; :: browser (db-browser.el): pick a dataset -> fuzzy-pick a table -> view rows
;; :: in an evil-navigable grid -> filter / sort / pick columns in place.
;; ::
;; :: Auth: no secrets here. `bq' uses your `gcloud auth login' account, so every
;; :: query is traceable to you. When that login expires, the module offers to
;; :: run the re-login for you (`SPC d B L').
;; ::
;; :: Cost: BigQuery bills the bytes a query READS, not the rows it returns --
;; :: `SELECT * ... LIMIT 10' still reads every column of the whole table. So:
;; ::   - a plain table browse uses `bq head' (the tabledata.list API): FREE.
;; ::   - a filter / server sort / view / scratch query runs a real query. Each
;; ::     one is dry-run first (free): non-SELECT statements are refused, big
;; ::     scans ask first, and `--maximum_bytes_billed' is a hard cap.
;; ::
;; :: Reuses the grid + helpers from db-browser.el (my/sql--insert-grid,
;; :: my/sql--sort-rows, my/sql--null-sentinel) and the statement-at-point
;; :: helper from db.el -- load this after both.

(require 'cl-lib)
(require 'json)
(require 'sql)

;; ──────────────────────────────────────────────────────
;; :: Settings
;; ──────────────────────────────────────────────────────
;; :: Project ids are set in `+local.el' (gitignored), not here: this repo is
;; :: public. See `+local.el.example'.
(defvar my/bq-billing-project nil
  ":: project that runs + pays for query jobs (needs BigQuery Job User there)")

(defvar my/bq-projects nil
  ":: projects whose datasets the browser lists")

(defvar my/bq-location "US"
  ":: BigQuery location of the datasets")

(defvar my/bq-default-limit 100
  ":: rows fetched when a table buffer opens")

(defvar my/bq-max-rows 10000
  ":: most rows any one fetch returns (scratch / saved queries included)")

(defvar my/bq-confirm-bytes (* 100 1024 1024)
  ":: ask before running a query whose dry run says it reads more than this")

(defvar my/bq-max-bytes-billed (* 1024 1024 1024)
  ":: hard cap -- BigQuery itself fails a query that would bill more than this.
   BigQuery bills at least 10 MB per query, so the cap is never set below that.")

(defvar my/bq-timeout 120
  ":: seconds to wait for `bq' before giving up. C-g also cancels. Either way the
   query job may still finish on the BigQuery side (the byte cap still applies).")

(defconst my/bq--min-billed (* 10 1024 1024)
  ":: BigQuery's minimum billed bytes per query")

;; ──────────────────────────────────────────────────────
;; :: Running `bq' -- async process + wait loop, so C-g and the timeout can
;; :: stop it (a synchronous `call-process' would freeze Emacs until it returns).
;; ──────────────────────────────────────────────────────
(define-error 'my/bq-auth-expired
  "gcloud login expired -- finish the sign-in, then re-run (SPC d B L logs in again)"
  'user-error)

(defconst my/bq--auth-regexp
  (concat "gcloud auth login\\|[Rr]eauthenticat\\|refreshing your current auth tokens"
          "\\|invalid_grant\\|invalid_rapt\\|do not currently have an active account")
  ":: text in `bq' output that means the gcloud login is missing or expired")

(defun my/bq--run (args)
  ":: run `bq' with global flags + ARGS; return stdout. Signals `my/bq-auth-expired'
   when the login has expired (after offering to log in), else `user-error' on failure."
  (unless my/bq-billing-project
    (user-error "Set `my/bq-billing-project' in +local.el (see +local.el.example)"))
  (let* ((default-directory (expand-file-name "~/"))   ;; :: never a TRAMP dir
         (process-environment (append '("PYTHONWARNINGS=ignore"        ;; :: urllib3 noise
                                        "CLOUDSDK_CORE_DISABLE_PROMPTS=1")
                                      process-environment))
         (out  (generate-new-buffer " *bq-out*"))
         (err  (generate-new-buffer " *bq-err*"))
         (proc nil))
    (unwind-protect
        (progn
          (setq proc (make-process
                      :name "bq" :buffer out :stderr err :noquery t
                      :connection-type 'pipe :sentinel #'ignore
                      :command (append (list "bq" "--quiet" "--headless"
                                             (concat "--project_id=" my/bq-billing-project)
                                             (concat "--location=" my/bq-location))
                                       args)))
          ;; :: the stderr pipe's default sentinel would append "Process ... finished"
          ;; :: to the error text, and its query flag would make kill-buffer prompt
          (let ((errproc (get-buffer-process err)))
            (when errproc
              (set-process-sentinel errproc #'ignore)
              (set-process-query-on-exit-flag errproc nil)))
          (let ((deadline (+ (float-time) my/bq-timeout)))
            (while (process-live-p proc)
              (when (> (float-time) deadline)
                (user-error "bq timed out after %ds (my/bq-timeout)" my/bq-timeout))
              (accept-process-output proc 0.1)))
          ;; :: drain whatever is still buffered on the stderr pipe
          (let ((errproc (get-buffer-process err)))
            (when errproc (while (accept-process-output errproc 0.05))))
          (let ((code   (process-exit-status proc))
                (stdout (with-current-buffer out (buffer-string)))
                (stderr (with-current-buffer err (buffer-string))))
            (when (string-match-p my/bq--auth-regexp (concat stdout "\n" stderr))
              (when (y-or-n-p "gcloud login has expired. Log in now? ")
                (my/bq-login))
              (signal 'my/bq-auth-expired nil))
            (unless (zerop code)
              (user-error "bq: %s"
                          (string-trim
                           (replace-regexp-in-string
                            "\n" " " (if (string-empty-p (string-trim stdout)) stderr stdout)))))
            stdout))
      (when (and proc (process-live-p proc)) (delete-process proc))  ;; :: C-g / timeout
      (let ((errproc (get-buffer-process err)))
        (when errproc (delete-process errproc)))
      (kill-buffer out)
      (kill-buffer err))))

(defun my/bq--json (args)
  ":: run `bq --format=json ARGS' and parse the result. Objects become alists with
   symbol keys, arrays become vectors, JSON null is `:null'."
  (let ((text (string-trim (my/bq--run (cons "--format=json" args)))))
    (unless (string-match-p "\\`[[{]" text)
      ;; :: some bq errors exit 0 and print plain text instead of JSON
      (user-error "bq: %s" (replace-regexp-in-string "\n" " " text)))
    (json-parse-string text :object-type 'alist :array-type 'array
                       :null-object :null :false-object :false)))

(defun my/bq--num (v)
  ":: bq returns 64-bit numbers as JSON strings -- read V as a number either way"
  (cond ((numberp v) v)
        ((stringp v) (string-to-number v))
        (t 0)))

(defun my/bq--bytes (n)
  ":: human-readable byte count"
  (file-size-human-readable n 'iec " "))

;; ──────────────────────────────────────────────────────
;; :: Catalog -- datasets, tables, table metadata. All free (no query job).
;; :: Cached; `C-u SPC d B b' or `SPC d B r' clears the caches.
;; ──────────────────────────────────────────────────────
(defvar my/bq--dataset-cache (make-hash-table :test 'equal)
  ":: project -> list of dataset ids")
(defvar my/bq--table-cache (make-hash-table :test 'equal)
  ":: \"project:dataset\" -> alist of (table-id . type)")
(defvar my/bq--meta-cache (make-hash-table :test 'equal)
  ":: \"project:dataset.table\" -> `bq show' metadata alist")

(defun my/bq-refresh-caches ()
  ":: forget cached datasets, tables and schemas"
  (interactive)
  (clrhash my/bq--dataset-cache)
  (clrhash my/bq--table-cache)
  (clrhash my/bq--meta-cache)
  (message "BigQuery catalog cache cleared"))

(defun my/bq--datasets (project)
  ":: dataset ids in PROJECT (cached)"
  (or (gethash project my/bq--dataset-cache)
      (puthash project
               (mapcar (lambda (d) (alist-get 'datasetId (alist-get 'datasetReference d)))
                       (my/bq--json (list "ls" "--max_results=10000" (concat project ":"))))
               my/bq--dataset-cache)))

(defun my/bq--all-datasets ()
  ":: \"project:dataset\" for every project in `my/bq-projects'. A project you
   can't list is skipped with a message; an expired login still stops here."
  (unless my/bq-projects
    (user-error "Set `my/bq-projects' in +local.el (see +local.el.example)"))
  (cl-loop for p in my/bq-projects
           append (condition-case e
                      (mapcar (lambda (d) (concat p ":" d)) (my/bq--datasets p))
                    (my/bq-auth-expired (signal (car e) (cdr e)))
                    (user-error (message "Skipping %s: %s" p (error-message-string e))
                                nil))))

(defun my/bq--tables (ds)
  ":: alist (table-id . type) for DS, a \"project:dataset\" string (cached)"
  (or (gethash ds my/bq--table-cache)
      (puthash ds
               (mapcar (lambda (tb)
                         (cons (alist-get 'tableId (alist-get 'tableReference tb))
                               (alist-get 'type tb)))
                       (my/bq--json (list "ls" "--max_results=10000" ds)))
               my/bq--table-cache)))

(defun my/bq--meta (ref)
  ":: `bq show' metadata for REF \"project:dataset.table\" (cached): type, schema,
   row count, size, partitioning, view SQL, ..."
  (or (gethash ref my/bq--meta-cache)
      (puthash ref (my/bq--json (list "show" ref)) my/bq--meta-cache)))

(defun my/bq--schema-cols (ref)
  ":: top-level column names of REF, in table order"
  (mapcar (lambda (f) (alist-get 'name f))
          (alist-get 'fields (alist-get 'schema (my/bq--meta ref)))))

;; ──────────────────────────────────────────────────────
;; :: Queries -- dry run first (free), then the real job with a hard byte cap
;; ──────────────────────────────────────────────────────
(defun my/bq--dry-run (sql)
  ":: plist (:type :bytes :cols) from a free dry run of SQL"
  (let* ((job   (my/bq--json (list "query" "--nouse_legacy_sql" "--dry_run" sql)))
         (stats (alist-get 'statistics job))
         (q     (alist-get 'query stats)))
    (list :type  (alist-get 'statementType q)
          :bytes (my/bq--num (alist-get 'totalBytesProcessed stats))
          :cols  (mapcar (lambda (f) (alist-get 'name f))
                         (alist-get 'fields (alist-get 'schema q))))))

(defun my/bq--guard (sql)
  ":: dry-run SQL and enforce the read-only + cost rules. Returns the dry-run plist."
  (let* ((dry   (my/bq--dry-run sql))
         (type  (plist-get dry :type))
         (bytes (plist-get dry :bytes))
         (cap   (max my/bq-max-bytes-billed my/bq--min-billed)))
    (unless (equal type "SELECT")
      (user-error "Read-only: refused a %s statement (only a single SELECT runs here)"
                  (or type "non-SELECT")))
    (when (> bytes cap)
      (user-error "Query would read %s, over the %s cap (my/bq-max-bytes-billed). Pick fewer columns or filter on the partition column"
                  (my/bq--bytes bytes) (my/bq--bytes cap)))
    (when (and (> bytes my/bq-confirm-bytes)
               (not (y-or-n-p (format "Query reads %s. Run it? " (my/bq--bytes bytes)))))
      (user-error "Cancelled"))
    dry))

(defun my/bq--query (sql max-rows)
  ":: run SQL (after `my/bq--guard') -> plist (:cols :rows :bytes)"
  (let* ((dry  (my/bq--guard sql))
         (rows (my/bq--json
                (list "query" "--nouse_legacy_sql"
                      (format "--max_rows=%d" max-rows)
                      (format "--maximum_bytes_billed=%d"
                              (max my/bq-max-bytes-billed my/bq--min-billed))
                      sql))))
    (list :cols (plist-get dry :cols) :rows rows :bytes (plist-get dry :bytes))))

(defun my/bq--quote-ident (name)
  ":: BigQuery identifier quoting"
  (format "`%s`" (replace-regexp-in-string "`" "\\\\`" name)))

;; ──────────────────────────────────────────────────────
;; :: Result buffer state + rendering
;; ──────────────────────────────────────────────────────
(defvar-local my/bq--ref nil         ":: \"project:dataset.table\", nil for raw SQL")
(defvar-local my/bq--type nil        ":: TABLE / VIEW / MATERIALIZED_VIEW / EXTERNAL / ...")
(defvar-local my/bq--where nil)
(defvar-local my/bq--limit nil)
(defvar-local my/bq--order-by nil)
(defvar-local my/bq--order-desc nil)
(defvar-local my/bq--select-cols nil ":: columns to show; nil = all")
(defvar-local my/bq--force-query nil ":: run a real query even when `bq head' would do")
(defvar-local my/bq--raw-sql nil     ":: scratch / free-form SQL")
(defvar-local my/bq--title nil)
(defvar-local my/bq--cols nil        ":: columns of the last fetch (display order)")
(defvar-local my/bq--rows nil        ":: raw JSON rows of the last fetch, display order")

(define-derived-mode my/bq-result-mode special-mode "BQ-Result"
  ":: read-only BigQuery result viewer"
  (setq-local truncate-lines t))

(when (fboundp 'evil-set-initial-state)  ;; :: normal state so `,' is the localleader
  (evil-set-initial-state 'my/bq-result-mode 'normal))

;; :: dock at the bottom like the Postgres results (see db-browser.el)
(when (fboundp 'set-popup-rule!)
  (set-popup-rule! '(derived-mode . my/bq-result-mode)
    :side 'bottom :size 0.4 :select t :modeline t :quit nil :ttl nil))

(defadvice! my/bq-result-buffer-obeys-popup-rule-a (fn buffer-or-name &rest args)
  :around #'switch-to-buffer
  (let ((buf (get-buffer buffer-or-name)))
    (if (and buf (with-current-buffer buf (derived-mode-p 'my/bq-result-mode)))
        (pop-to-buffer buf)
      (apply fn buffer-or-name args))))

(defun my/bq--split-ref (ref)
  ":: \"p:d.t\" -> (p d t)"
  (if (string-match "\\`\\([^:]+\\):\\([^.]+\\)\\.\\(.+\\)\\'" ref)
      (list (match-string 1 ref) (match-string 2 ref) (match-string 3 ref))
    (user-error "Bad table reference: %s" ref)))

(defun my/bq--sql-ref (ref)
  ":: \"p:d.t\" -> `p.d.t' for Standard SQL"
  (format "`%s`" (string-join (my/bq--split-ref ref) ".")))

(defun my/bq--filtered-p ()
  (and my/bq--where (not (string-empty-p my/bq--where))))

(defun my/bq--head-p ()
  ":: can this view use the free `bq head' read? Only a real TABLE, unfiltered.
   Views have no stored rows, so they always need a query."
  (and (not my/bq--raw-sql)
       (equal my/bq--type "TABLE")
       (not (my/bq--filtered-p))
       (not my/bq--force-query)))

(defun my/bq--table-sql ()
  ":: SELECT for the current table buffer (query mode)"
  (format "SELECT %s FROM %s%s%s LIMIT %d"
          (if my/bq--select-cols
              (mapconcat #'my/bq--quote-ident my/bq--select-cols ", ")
            "*")
          (my/bq--sql-ref my/bq--ref)
          (if (my/bq--filtered-p) (concat " WHERE " my/bq--where) "")
          (if my/bq--order-by
              (format " ORDER BY %s %s" (my/bq--quote-ident my/bq--order-by)
                      (if my/bq--order-desc "DESC" "ASC"))
            "")
          my/bq--limit))

(defun my/bq--fetch ()
  ":: fetch rows for the current buffer -> plist (:cols :rows :source :sql)"
  (cond
   (my/bq--raw-sql
    (let ((r (my/bq--query my/bq--raw-sql my/bq-max-rows)))
      (list :cols (plist-get r :cols) :rows (plist-get r :rows) :sql my/bq--raw-sql
            :source (format "query · read %s" (my/bq--bytes (plist-get r :bytes))))))
   ((my/bq--head-p)
    (let ((cols (or my/bq--select-cols (my/bq--schema-cols my/bq--ref))))
      (list :cols cols
            :rows (my/bq--json (append (list "head" "-n" (number-to-string my/bq--limit))
                                       (when my/bq--select-cols
                                         (list "-c" (string-join my/bq--select-cols ",")))
                                       (list my/bq--ref)))
            :sql nil
            :source (concat "bq head · free, no query"
                            (when my/bq--order-by "  (sort = this page only; , Q to sort the whole table)")))))
   (t
    (let* ((sql (my/bq--table-sql))
           (r   (my/bq--query sql my/bq--limit)))
      (list :cols (plist-get r :cols) :rows (plist-get r :rows) :sql sql
            :source (format "query · read %s (min %s billed)"
                            (my/bq--bytes (plist-get r :bytes))
                            (my/bq--bytes my/bq--min-billed)))))))

(defun my/bq--cell (v)
  ":: grid text for a JSON value. NULL -> the shared null sentinel (shown as NULL);
   arrays / records -> compact JSON; newlines folded so a row stays one line."
  (cond ((eq v :null)  my/sql--null-sentinel)
        ((eq v :false) "false")
        ((eq v t)      "true")
        ((numberp v)   (number-to-string v))
        ((stringp v)   (replace-regexp-in-string "\n" "↵" v))
        (t             (replace-regexp-in-string "\n" "↵" (json-serialize v)))))

(defun my/bq--row-value (row col)
  ":: value of COL in a raw JSON ROW (alist with symbol keys); missing = NULL"
  (alist-get (intern col) row :null))

(defun my/bq--meta-line ()
  ":: one-line table summary from cached metadata (free)"
  (when my/bq--ref
    (let ((m (my/bq--meta my/bq--ref)))
      (format "%s · %s rows · %s"
              (alist-get 'type m)
              (my/bq--num (alist-get 'numRows m))
              (my/bq--bytes (my/bq--num (alist-get 'numBytes m)))))))

(defun my/bq--buffer-name ()
  (or my/bq--title
      (format "BQ %s%s" my/bq--ref
              (if (my/bq--filtered-p) (format " [%s]" my/bq--where) ""))))

(defun my/bq--render ()
  ":: fetch with the current state and redraw the grid in place"
  (let* ((res    (my/bq--fetch))
         (cols   (plist-get res :cols))
         (raw    (append (plist-get res :rows) nil))
         ;; :: each grid row = cell strings + the raw JSON row as a hidden last
         ;; :: element, so an in-memory sort keeps JSON view / CSV export in step
         (rows   (mapcar (lambda (r)
                           (append (mapcar (lambda (c) (my/bq--cell (my/bq--row-value r c))) cols)
                                   (list r)))
                         raw))
         (rows   (if (and my/bq--order-by (or my/bq--raw-sql (my/bq--head-p)))
                     (my/sql--sort-rows cols rows my/bq--order-by my/bq--order-desc)
                   rows))
         ;; :: raw SQL can't project columns server-side -> hide the rest
         (hide   (when (and my/bq--raw-sql my/bq--select-cols)
                   (cl-remove-if (lambda (c) (member c my/bq--select-cols)) cols)))
         (inhibit-read-only t))
    (setq my/bq--cols cols
          my/bq--rows (mapcar (lambda (r) (car (last r))) rows))
    (rename-buffer (my/bq--buffer-name) t)
    (erase-buffer)
    (insert (format "-- %s%s\n-- %s · %d row(s)\n"
                    (or my/bq--title my/bq--ref)
                    (let ((m (my/bq--meta-line))) (if m (format "  [%s]" m) ""))
                    (plist-get res :source) (length rows)))
    (when (plist-get res :sql)
      (insert "-- " (replace-regexp-in-string "\n" "\n-- " (plist-get res :sql)) "\n"))
    (insert "\n")
    (my/sql--insert-grid cols rows nil hide)
    (goto-char (point-min))))

(defun my/bq--show (buf)
  (when (fboundp 'persp-add-buffer) (persp-add-buffer buf))
  (pop-to-buffer buf)
  buf)

(defun my/bq--open-table (ref &optional where)
  ":: open (or refresh) a browse buffer for REF, optionally filtered by WHERE"
  (let ((buf (get-buffer-create
              (format "BQ %s%s" ref
                      (if (and where (not (string-empty-p where))) (format " [%s]" where) "")))))
    (with-current-buffer buf
      (my/bq-result-mode)
      (setq my/bq--ref ref
            my/bq--type (alist-get 'type (my/bq--meta ref))
            my/bq--where where my/bq--limit my/bq-default-limit
            my/bq--order-by nil my/bq--order-desc nil
            my/bq--select-cols nil my/bq--force-query nil
            my/bq--raw-sql nil my/bq--title nil)
      (my/bq--render))
    (my/bq--show buf)))

(defun my/bq--open-raw (sql title)
  ":: open a result buffer for free-form SQL"
  (let ((buf (get-buffer-create title)))
    (with-current-buffer buf
      (my/bq-result-mode)
      (setq my/bq--raw-sql sql my/bq--title title my/bq--ref nil
            my/bq--order-by nil my/bq--select-cols nil)
      (my/bq--render))
    (my/bq--show buf)))

;; ──────────────────────────────────────────────────────
;; :: Commands -- browse + in-buffer controls
;; ──────────────────────────────────────────────────────
(defun my/bq--read-table (ds)
  ":: pick a table in DS, with its type (TABLE / VIEW ...) as an annotation"
  (let* ((tables (my/bq--tables ds))
         (completion-extra-properties
          (list :annotation-function
                (lambda (c) (format "  %s" (or (cdr (assoc c tables)) ""))))))
    (completing-read "Table: " tables nil t)))

(defun my/bq-browse (&optional refresh)
  ":: pick a dataset + table and open it. C-u clears the catalog cache first."
  (interactive "P")
  (when refresh (my/bq-refresh-caches))
  (let* ((ds    (completing-read "Dataset: " (my/bq--all-datasets) nil t))
         (table (my/bq--read-table ds)))
    (my/bq--open-table (format "%s.%s" ds table))))

(defun my/bq--assert-table ()
  (unless (and (derived-mode-p 'my/bq-result-mode) my/bq--ref)
    (user-error "Only in a BigQuery table buffer (not a scratch query)")))

(defun my/bq-where ()
  ":: set/edit the WHERE clause (blank = none). A filter needs a real query."
  (interactive)
  (my/bq--assert-table)
  (setq my/bq--where (read-string "WHERE: " my/bq--where))
  (my/bq--render))

(defun my/bq-limit (n)
  ":: set how many rows to fetch"
  (interactive "nRows to fetch: ")
  (my/bq--assert-table)
  (setq my/bq--limit (max 1 (min n my/bq-max-rows)))
  (my/bq--render))

(defun my/bq-refresh ()
  ":: re-run the current fetch"
  (interactive)
  (my/bq--render))

(defun my/bq-toggle-query ()
  ":: switch a TABLE buffer between free `bq head' and a real query (whole-table
   sort, server-side LIMIT). Views always use a query."
  (interactive)
  (my/bq--assert-table)
  (setq my/bq--force-query (not my/bq--force-query))
  (my/bq--render)
  (message (if (my/bq--head-p) "Using bq head (free)" "Using a query (cost-checked)")))

(defun my/bq-switch-table ()
  ":: open another table from the same dataset in this buffer"
  (interactive)
  (my/bq--assert-table)
  (let* ((p-d-t (my/bq--split-ref my/bq--ref))
         (ds    (format "%s:%s" (nth 0 p-d-t) (nth 1 p-d-t)))
         (ref   (format "%s.%s" ds (my/bq--read-table ds))))
    (setq my/bq--ref ref
          my/bq--type (alist-get 'type (my/bq--meta ref))
          my/bq--where nil my/bq--order-by nil my/bq--order-desc nil
          my/bq--select-cols nil my/bq--force-query nil)
    (my/bq--render)))

(defun my/bq-sort-column (&optional clear)
  ":: sort by the column under point; repeat to flip ASC/DESC; C-u clears.
   In `bq head' mode this sorts the fetched page only (no query, no cost)."
  (interactive "P")
  (unless (derived-mode-p 'my/bq-result-mode) (user-error "Not a BigQuery result buffer"))
  (if clear
      (progn (setq my/bq--order-by nil my/bq--order-desc nil)
             (my/bq--render)
             (message "Sort cleared"))
    (let ((col (get-text-property (point) 'my/sql-col)))
      (unless col (user-error "Move point onto a column to sort by it"))
      (if (equal col my/bq--order-by)
          (setq my/bq--order-desc (not my/bq--order-desc))
        (setq my/bq--order-by col my/bq--order-desc nil))
      (my/bq--render)
      (my/sql--goto-column col)
      (message "Sorted by %s %s" col (if my/bq--order-desc "DESC" "ASC")))))

(defun my/bq-select-columns ()
  ":: choose which columns to show (empty = all). Fewer columns = fewer bytes read:
   BigQuery stores each column separately, so a query only pays for the ones it names."
  (interactive)
  (unless (derived-mode-p 'my/bq-result-mode) (user-error "Not a BigQuery result buffer"))
  (let* ((all  (if my/bq--ref (my/bq--schema-cols my/bq--ref) my/bq--cols))
         (pick (completing-read-multiple
                "Columns (comma-separated, empty = all): " all nil t
                (when my/bq--select-cols (string-join my/bq--select-cols ",")))))
    ;; :: keep table order, not pick order
    (setq my/bq--select-cols (when pick (cl-remove-if-not (lambda (c) (member c pick)) all)))
    (when (and my/bq--order-by my/bq--select-cols
               (not (member my/bq--order-by my/bq--select-cols)))
      (setq my/bq--order-by nil))
    (my/bq--render)))

;; ──────────────────────────────────────────────────────
;; :: Schema / metadata, JSON view, CSV export -- all from data already fetched
;; :: or cached metadata, so none of these run a query.
;; ──────────────────────────────────────────────────────
(defun my/bq--insert-fields (fields depth)
  (seq-doseq (f fields)
    (insert (format "%s%-40s %-10s %-9s %s\n"
                    (make-string (* 2 depth) ?\s)
                    (alist-get 'name f)
                    (alist-get 'type f)
                    (let ((m (alist-get 'mode f))) (if (stringp m) m ""))
                    (let ((d (alist-get 'description f))) (if (stringp d) d ""))))
    (let ((sub (alist-get 'fields f)))
      (when sub (my/bq--insert-fields sub (1+ depth))))))

(defun my/bq-describe (&optional ref)
  ":: show REF's metadata + schema (+ the SQL behind a view). Free."
  (interactive)
  (let* ((ref  (or ref
                   (and (derived-mode-p 'my/bq-result-mode) my/bq--ref)
                   ;; :: outside a table buffer: pick one
                   (let ((ds (completing-read "Dataset: " (my/bq--all-datasets) nil t)))
                     (format "%s.%s" ds (my/bq--read-table ds)))))
         (m    (my/bq--meta ref))
         (time (lambda (k) (let ((v (alist-get k m)))
                             (if (stringp v)
                                 (format-time-string "%Y-%m-%d %H:%M"
                                                     (/ (string-to-number v) 1000))
                               "-"))))
         (part (alist-get 'timePartitioning m))
         (clus (alist-get 'clustering m))
         (buf  (get-buffer-create (format "*BQ schema: %s*" ref))))
    (with-current-buffer buf
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "%s\n\n" ref))
        (insert (format "Type          %s\n" (alist-get 'type m)))
        (insert (format "Rows          %s\n" (my/bq--num (alist-get 'numRows m))))
        (insert (format "Size          %s\n" (my/bq--bytes (my/bq--num (alist-get 'numBytes m)))))
        (insert (format "Created       %s\n" (funcall time 'creationTime)))
        (insert (format "Modified      %s\n" (funcall time 'lastModifiedTime)))
        (insert (format "Partitioned   %s\n"
                        (if part
                            (format "%s on %s" (alist-get 'type part)
                                    (or (alist-get 'field part) "_PARTITIONTIME"))
                          "no")))
        (insert (format "Clustered     %s\n"
                        (if clus (string-join (append (alist-get 'fields clus) nil) ", ") "no")))
        (let ((d (alist-get 'description m)))
          (when (stringp d) (insert (format "Description   %s\n" d))))
        (insert (format "\n%-40s %-10s %-9s %s\n%s\n" "COLUMN" "TYPE" "MODE" "DESCRIPTION"
                        (make-string 72 ?─)))
        (my/bq--insert-fields (alist-get 'fields (alist-get 'schema m)) 0)
        (let ((view (alist-get 'query (alist-get 'view m))))
          (when (stringp view)
            (insert "\n-- View SQL (runs every time the view is read):\n" view "\n"))))
      (special-mode)
      (goto-char (point-min)))
    (when (fboundp 'persp-add-buffer) (persp-add-buffer buf))
    (display-buffer buf)))

(defun my/bq--shown-cols ()
  (if my/bq--select-cols
      (cl-remove-if-not (lambda (c) (member c my/bq--select-cols)) my/bq--cols)
    my/bq--cols))

(defun my/bq--export-name ()
  (replace-regexp-in-string "[^A-Za-z0-9_-]" "_"
                            (car (last (split-string (or my/bq--ref my/bq--title "query") "\\.")))))

(defun my/bq-json-view ()
  ":: the rows on screen as pretty JSON (NULLs and nested records kept as JSON)"
  (interactive)
  (unless (derived-mode-p 'my/bq-result-mode) (user-error "Not a BigQuery result buffer"))
  (let* ((cols (my/bq--shown-cols))
         (data (vconcat (mapcar (lambda (r)
                                  (mapcar (lambda (c) (cons (intern c) (my/bq--row-value r c)))
                                          cols))
                                my/bq--rows)))
         (buf  (get-buffer-create (format "*BQ JSON: %s*" (my/bq--export-name)))))
    (with-current-buffer buf
      (cond ((fboundp 'json-mode) (json-mode))
            ((fboundp 'js-json-mode) (js-json-mode))
            (t (js-mode)))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (if (zerop (length data)) "[]" (json-serialize data)))
        (ignore-errors (json-pretty-print-buffer))
        (goto-char (point-min)))
      (view-mode 1))
    (when (fboundp 'persp-add-buffer) (persp-add-buffer buf))
    (display-buffer buf)))

(defun my/bq--csv-field (v)
  ":: RFC-4180 field for JSON value V (NULL -> empty)"
  (let ((s (cond ((eq v :null) "")
                 ((eq v :false) "false")
                 ((eq v t) "true")
                 ((numberp v) (number-to-string v))
                 ((stringp v) v)
                 (t (json-serialize v)))))
    (if (string-match-p "[\",\n\r]" s)
        (concat "\"" (replace-regexp-in-string "\"" "\"\"" s) "\"")
      s)))

(defun my/bq-export-csv (file)
  ":: write the rows on screen to FILE as CSV (no new query)"
  (interactive
   (progn
     (unless (derived-mode-p 'my/bq-result-mode) (user-error "Not a BigQuery result buffer"))
     (list (read-file-name "Export CSV to: " nil nil nil
                           (concat (my/bq--export-name) ".csv")))))
  (let ((cols (my/bq--shown-cols))
        (rows my/bq--rows))
    (when (and (file-exists-p file)
               (not (yes-or-no-p (format "%s exists -- overwrite? " file))))
      (user-error "Cancelled"))
    (with-temp-file file
      (insert (mapconcat #'my/bq--csv-field cols ",") "\n")
      (dolist (r rows)
        (insert (mapconcat (lambda (c) (my/bq--csv-field (my/bq--row-value r c))) cols ",")
                "\n")))
    (message "Exported %d row(s) to %s" (length rows) (abbreviate-file-name file))))

;; ──────────────────────────────────────────────────────
;; :: Scratch -- free-form BigQuery SQL. Own major mode (derived from sql-mode
;; :: for highlighting) so its `, r' runs on BigQuery, not the Postgres scratch.
;; ──────────────────────────────────────────────────────
(define-derived-mode my/bq-sql-mode sql-mode "BQ-SQL"
  ":: sql-mode buffer whose localleader runs statements on BigQuery")

(defun my/bq-scratch ()
  ":: open the BigQuery SQL scratch buffer"
  (interactive)
  (let ((buf (get-buffer-create "*bq-scratch*")))
    (with-current-buffer buf
      (unless (derived-mode-p 'my/bq-sql-mode) (my/bq-sql-mode))
      (when (zerop (buffer-size))
        (insert "-- BigQuery scratch (Standard SQL, read-only).  , r run (region or statement)\n"
                "-- Each run is dry-run first: only SELECT runs, and big scans ask first.\n"
                "-- Name tables in full: `project.dataset.table`\n\n")))
    (switch-to-buffer-other-window buf)))

(defun my/bq-scratch-run ()
  ":: run the statement at point (or the region) on BigQuery"
  (interactive)
  (let ((sql (replace-regexp-in-string ";[ \t\n]*\\'" "" (my/sql--scratch-statement))))
    (when (string-empty-p sql) (user-error "No SQL to run"))
    (my/bq--open-raw sql "BQ scratch")))

;; ──────────────────────────────────────────────────────
;; :: Login + housekeeping
;; ──────────────────────────────────────────────────────
(defun my/bq-login (&optional adc)
  ":: run `gcloud auth login' in a comint buffer (the browser opens for sign-in; if
   gcloud asks for a code instead, paste it there). With C-u, add --update-adc so
   dbt's application-default credentials are refreshed in the same sign-in."
  (interactive "P")
  (let* ((buf  (get-buffer-create "*gcloud auth*"))
         (args (append '("auth" "login") (when adc '("--update-adc")))))
    (when (get-buffer-process buf) (user-error "A gcloud login is already running"))
    (with-current-buffer buf (let ((inhibit-read-only t)) (erase-buffer)))
    (let ((default-directory (expand-file-name "~/")))
      (apply #'make-comint-in-buffer "gcloud-auth" buf "gcloud" nil args))
    (set-process-sentinel
     (get-buffer-process buf)
     (lambda (p _)
       (when (memq (process-status p) '(exit signal))
         (message (if (zerop (process-exit-status p))
                      "gcloud login done -- re-run your BigQuery command"
                    "gcloud login failed -- see *gcloud auth*")))))
    (display-buffer buf)
    (message "Finish the sign-in in your browser…")))

(defun my/bq-whoami ()
  ":: show the gcloud account bq runs as, and the billing project"
  (interactive)
  (let ((acct (string-trim
               (with-output-to-string
                 (with-current-buffer standard-output
                   (call-process "gcloud" nil '(t nil) nil
                                 "config" "get-value" "account"))))))
    (message "bq runs as %s · jobs billed to %s"
             (if (string-empty-p acct) "(no account -- SPC d B L)" acct)
             my/bq-billing-project)))

(defun my/bq-kill-all-buffers (&optional include-scratch)
  ":: kill every BigQuery result / schema / JSON buffer. C-u also kills *bq-scratch*."
  (interactive "P")
  (let ((bufs (cl-remove-if-not
               (lambda (b)
                 (or (with-current-buffer b (derived-mode-p 'my/bq-result-mode))
                     (string-match-p "\\`\\*BQ " (buffer-name b))
                     (and include-scratch (equal (buffer-name b) "*bq-scratch*"))))
               (buffer-list))))
    (if (null bufs)
        (message "No BigQuery buffers to kill")
      (when (yes-or-no-p (format "Kill %d BigQuery buffer%s? "
                                 (length bufs) (if (cdr bufs) "s" "")))
        (mapc #'kill-buffer bufs)))))

;; ──────────────────────────────────────────────────────
;; :: Keys -- same letters as the Postgres result buffer where they mean the same
;; ──────────────────────────────────────────────────────
(map! :map my/bq-result-mode-map
      :n "q" #'quit-window
      :localleader
      :desc "Filter (WHERE)"     "f" #'my/bq-where
      :desc "Rows to fetch"      "l" #'my/bq-limit
      :desc "Re-run"             "r" #'my/bq-refresh
      :desc "Switch table"       "t" #'my/bq-switch-table
      :desc "Sort column"        "S" #'my/bq-sort-column
      :desc "Select columns"     "c" #'my/bq-select-columns
      :desc "Schema / metadata"  "d" #'my/bq-describe
      :desc "Toggle head/query"  "Q" #'my/bq-toggle-query
      :desc "JSON view"          "j" #'my/bq-json-view
      :desc "Export CSV"         "E" #'my/bq-export-csv)

(map! :map my/bq-sql-mode-map
      :localleader
      :desc "Run on BigQuery" "r" #'my/bq-scratch-run)
