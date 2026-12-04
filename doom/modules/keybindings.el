(map! :leader
      (:prefix ("d" . "dev")

               ;; :: Project commands (.dev.el)
               ;; :: NOTE: avoid `r' (reminders), `s' (sql prefix), `R' (redis prefix), `B' (bigquery prefix),
               ;; :: `c'/`t' etc.
               :desc "Run command"        "d" #'my/project-run
               :desc "Stop server"        "S" #'my/project-stop
               :desc "Logs"               "l" #'my/project-logs
               :desc "Clear logs"         "L" #'my/project-logs-clear
               :desc "Edit .dev.el"       "e" #'my/dev-config-edit

               ;; :: Workspaces
               (:prefix ("w" . "workspace")
                :desc "Frontend workspace" "f" #'my/workspace-frontend
                :desc "Backend workspace"  "b" #'my/workspace-backend
                :desc "Notes workspace"    "n" #'my/notes-workspace)

               ;; :: Window zoom (tmux-ish: enlargen focus / re-balance)
               :desc "Enlargen window"    "Z" #'doom/window-enlargen
               :desc "Balance windows"    "z" #'balance-windows

               ;; :: SQL / DB (read-only Postgres workflow)
               (:prefix ("s" . "sql")
                :desc "Browse DB tables"   "b" #'my/sql-browse
                :desc "Connect to preset"  "c" #'sql-connect
                :desc "Reload connections" "r" #'my/sql-reload-connections
                :desc "SQL scratch buffer" "s" #'my/sql-scratch
                :desc "Run template"       "t" #'my/sql-run-template
                :desc "Preview template"   "T" #'my/sql-preview-template
                :desc "Save query"         "w" #'my/sql-save-query
                :desc "Saved queries"      "q" #'my/sql-run-saved
                :desc "Delete saved query" "d" #'my/sql-delete-saved
                :desc "Kill all DB buffers" "K" #'my/sql-kill-all-buffers)

               ;; :: Docker (modules/docker.el) -- C-u on any of these includes
               ;; :: stopped containers
               (:prefix ("D" . "docker")
                :desc "docker ps"          "p" #'my/docker-ps
                :desc "dps (short ps)"     "d" #'my/dps
                :desc "Exec into container" "e" #'my/docker-exec
                :desc "Follow logs"        "l" #'my/docker-logs)

               ;; :: Redis (modules/redis*.el) -- same shape as the SQL prefix
               (:prefix ("R" . "redis")
                :desc "Browse keys"        "b" #'my/redis-browse
                :desc "INFO dashboard"     "i" #'my/redis-info
                :desc "Redis scratch"      "s" #'my/redis-scratch
                :desc "Redis REPL (vterm)" "c" #'my/redis-repl
                :desc "Reload connections" "r" #'my/redis-reload-connections
                :desc "Save command"       "w" #'my/redis-save-command
                :desc "Saved commands"     "q" #'my/redis-run-saved
                :desc "Delete saved"       "d" #'my/redis-delete-saved
                :desc "Kill all Redis buffers" "K" #'my/redis-kill-all-buffers)

               ;; :: BigQuery (modules/bq-browser.el) -- read-only, uses your gcloud login
               (:prefix ("B" . "bigquery")
                :desc "Browse tables"      "b" #'my/bq-browse
                :desc "BigQuery scratch"   "s" #'my/bq-scratch
                :desc "Table schema"       "d" #'my/bq-describe
                :desc "Clear catalog cache" "r" #'my/bq-refresh-caches
                :desc "gcloud re-login"    "L" #'my/bq-login
                :desc "Who am I"           "w" #'my/bq-whoami
                :desc "Kill all BQ buffers" "K" #'my/bq-kill-all-buffers)

               ;; :: Tools
               :desc "Toggle TSX engine"  "x" #'my/tsx-toggle-treesit
               ;; :: carry-over daily agenda retired -> denote journal (see backlog.md)
               :desc "Journal (today)"    "a" #'my/vault-journal
               :desc "Reminders"          "r" #'my/reminders
               ;; :: prompted capture -- title, date/time, details; never opens
               ;; :: the file, so it is usable from the middle of anything
               :desc "New reminder"       "n" #'my/reminders-add
               :desc "Magit status"       "g" #'magit-status
               :desc "Claude Code"        "c" #'my/claude-code
               :desc "Spawn Claude agent" "C" #'my/claude-spawn
               :desc "Ask Claude (region)" "A" #'my/claude-ask-region
               :desc "ncspot (music)"     "m" #'my/ncspot
               :desc "Project vterm"      "t" #'my/project-vterm
               :desc "New vterm"          "T" #'my/project-vterm-new
               :desc "Switch vterm"       "v" #'my/vterm-switch
               :desc "Kill vterm"         "k" #'my/vterm-kill
               :desc "Status"             "?" #'my/dev-status))

