;;; denote.el --- Denote reference notes + journal -*- lexical-binding: t; -*-

;; :: Reference notes (meeting notes, feedback, feature writeups) and dailies,
;; :: deliberately kept OUT of `org-agenda-files' so braindumps can't pollute
;; :: the agenda. Notes live under `my/notes-dir'/notes/; journal under
;; :: notes/journal/. See modules/org-agenda.el for capture templates.

(use-package! denote
  :hook (dired-mode . denote-dired-mode)
  :init
  (setq denote-directory (expand-file-name "notes/" my/notes-dir))
  :config
  (setq denote-known-keywords '("meeting" "feedback" "feature" "idea" "work")
        denote-infer-keywords t
        denote-sort-keywords t
        denote-date-prompt-use-org-read-date t
        ;; :: notes/markdown/ holds Markdown copies made by the vault's
        ;; :: scripts/org2md.py. Same file names (so same identifiers) as the
        ;; :: .org notes -- skip it, or every note shows up twice and denote:
        ;; :: links can resolve to the copy. Matched against the path relative
        ;; :: to `denote-directory'.
        denote-excluded-directories-regexp "\\`markdown\\(/\\|\\'\\)")
  ;; :: buffer name shows the note title instead of the timestamp filename
  (denote-rename-buffer-mode 1))

;; :: `denote-link' only inserts. This copies a [[denote:ID][Title]] link to the
;; :: kill ring + CLIPBOARD (same pairing as `my/copy-region-as-org-link') for
;; :: pasting into another note. Always Org syntax, since that's where it lands.
(defun my/denote-copy-link (&optional pick)
  "Copy an Org denote: link to the current note.
When the buffer isn't a Denote note, or with prefix arg PICK, prompt for one.
An active region becomes the link description."
  (interactive "P")
  (require 'denote)
  (let* ((current (buffer-file-name))
         (file (if (and (not pick) current (denote-file-is-note-p current))
                   current
                 (denote-file-prompt nil "Copy link to note")))
         (link (denote-format-link file (denote-get-link-description file) 'org nil)))
    (kill-new link)
    (gui-set-selection 'CLIPBOARD link)
    (message "Copied → %s" link)))

;; :: `consult-denote-grep' runs plain grep, which ignores both the denote
;; :: exclusion above and the `.ignore' file org2md.py writes into
;; :: notes/markdown/. Skip that folder for this one grep only.
(defun my/consult-denote-grep-skip-markdown (&optional dir initial)
  ":: `consult-grep' over DIR, minus the notes/markdown/ copies"
  (interactive)
  (require 'grep)
  (let ((grep-find-ignored-directories (cons "markdown" grep-find-ignored-directories)))
    (consult-grep dir initial)))

(use-package! consult-denote
  :after denote
  :config
  (setq consult-denote-grep-command #'my/consult-denote-grep-skip-markdown)
  (consult-denote-mode 1))

(use-package! denote-journal
  :commands (denote-journal-new-entry denote-journal-new-or-existing-entry)
  :config
  (setq denote-journal-directory (expand-file-name "journal" denote-directory)
        denote-journal-keyword "journal"
        denote-journal-title-format 'day-date-month-year))

(provide 'denote)
;;; denote.el ends here
