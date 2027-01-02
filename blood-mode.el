;;; blood-mode.el --- Edit Blood source code -*- lexical-binding: t; -*-

;; Copyright (C) 2026-2027 Dmitry Akatov

;; Author: Dmitry Akatov <dmitry.akatov@protonmail.com>
;; Maintainer: Dmitry Akatov <dmitry.akatov@protonmail.com>
;; URL: https://github.com/rails-to-cosmos/blood-mode
;; Version: 0.2.2
;; Package-Requires: ((emacs "29.1"))
;; Keywords: languages
;; SPDX-License-Identifier: GPL-3.0-only

;;; Commentary:

;; Font Lock and buffer-local declaration navigation for Blood.

;;; Code:

(require 'cl-lib)
(require 'imenu)
(require 'project)
(require 'rx)
(require 'subr-x)
(require 'thingatpt)
(require 'xref)

(defvar blood-mode-syntax-table
  (let ((table (make-syntax-table)))
    (dolist (char '(?+ ?- ?% ?& ?| ?^ ?! ?= ?< ?> ?. ?, ?: ?\; ?@ ?# ?? ?'))
      (modify-syntax-entry char "." table))
    (modify-syntax-entry ?_ "_" table)
    (modify-syntax-entry ?/ ". 124b" table)
    (modify-syntax-entry ?* ". 23n" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?\r "> b" table)
    table)
  "Syntax table for Blood buffers.")

(defconst blood--identifier-re
  (rx (optional "r#") (any "A-Z" "a-z" "_")
      (zero-or-more (any "A-Z" "a-z" "0-9" "_"))))

(defun blood--identifier-p (name)
  "Return non-nil if NAME is one Blood identifier."
  (let ((case-fold-search nil))
    (and (stringp name)
         (string-match-p (concat "\\`" blood--identifier-re "\\'") name))))

(defconst blood--literal-start-re
  (rx (or (seq symbol-start "r"
               (or (seq (group (* "#")) "\"")
                   (seq "#" (any "A-Z" "a-z" "_"))))
          (seq "'" (or (not (any "'\\\n"))
                       (seq "\\"
                            (or (seq "x" hex hex)
                                (seq "u{" (+ hex) "}")
                                nonl)))
               "'"))))

(defun blood--parse-state (pos)
  "Return the syntax state at POS without moving point."
  (save-excursion (syntax-ppss pos)))

(defun blood--flush-syntax-before-change (beg _end)
  "Invalidate syntax from the beginning of the line about to change at BEG."
  ;; A delimiter edit can change the syntax of an earlier part of a token.
  (save-excursion
    (save-restriction
      (widen)
      (goto-char beg)
      (syntax-ppss-flush-cache (line-beginning-position)))))

(defun blood--raw-body (hashes end)
  "Apply raw string syntax through END using delimiter HASHES.
Point starts inside the string and advances past its terminator or to END."
  (let* ((start (point))
         (finish (search-forward (concat "\"" hashes) end 'move)))
    ;; Fence syntax still permits escapes.  Raw strings do not.
    (save-excursion
      (goto-char start)
      (while (search-forward "\\" (or finish end) t)
        (put-text-property (1- (point)) (point) 'syntax-table '(1))))
    (when finish
      (put-text-property (1- finish) finish 'syntax-table '(15)))))

(defun blood--syntax-propertize (start end)
  "Apply syntax properties for Blood literals between START and END."
  (let* ((case-fold-search nil)
         (state (blood--parse-state start))
         (opener (nth 8 state))
         (hashes (and (eq (nth 3 state) t) opener
                      (get-text-property opener 'blood--raw-hashes))))
    (remove-text-properties start end '(blood--raw-hashes nil))
    (goto-char start)
    (when hashes
      (blood--raw-body hashes end))
    (while (re-search-forward blood--literal-start-re end t)
      (let* ((beg (match-beginning 0))
             (state (blood--parse-state beg)))
        (unless (or (nth 8 state) (nth 5 state))
          (cond
           ((match-beginning 1)
            (let ((hashes (match-string-no-properties 1)))
              (put-text-property beg (1+ beg) 'syntax-table '(15))
              (put-text-property beg (1+ beg) 'blood--raw-hashes hashes)
              (blood--raw-body hashes end)))
           ((eq (char-after beg) ?')
            (put-text-property beg (1+ beg) 'syntax-table '(15))
            (put-text-property (1- (point)) (point) 'syntax-table '(15)))
           (t
            (put-text-property (1+ beg) (+ beg 2) 'syntax-table '(3)))))))))

(defun blood--syntactic-face (state)
  "Select a face for a string or comment according to syntax STATE."
  (cond
   ((nth 3 state) 'font-lock-string-face)
   ((and (nth 4 state)
         (save-excursion
           (goto-char (nth 8 state))
           (looking-at (rx "///" (or eos (not (any "/")))))))
    'font-lock-doc-face)
   (t 'font-lock-comment-face)))

(defconst blood--strict-declaration-kinds
  '("const" "effect" "enum" "fn" "impl" "macro" "mod" "module" "op"
    "static" "struct" "trait" "type")
  "Strict keywords that introduce declarations.")

(defconst blood--declaration-kinds
  (append blood--strict-declaration-kinds '("bridge" "callback" "handler" "union"))
  "Keywords that introduce declarations, including contextual keywords.")

(defconst blood--declaration-re
  (concat "\\(?:\\_<pub\\_>\\(?:[ \t]*([^()\n]*)\\)?[ \t\n]+\\)?"
          "\\(?:\\(?:\\_<" (regexp-opt '("const" "deep" "default" "fiber" "shallow"))
          "\\_>\\|@unsafe\\_>\\)[ \t\n]+\\)*"
          "\\_<" (regexp-opt blood--declaration-kinds t) "\\_>"))

(defun blood--name-bounds (kind limit)
  "Find KIND's name after point up to LIMIT, or nil.
Move point past the name on success."
  (forward-comment (point-max))
  (cond
   ((equal kind "static")
    (when (looking-at (rx "mut" symbol-end))
      (goto-char (match-end 0))
      (forward-comment (point-max))))
   ((and (equal kind "bridge") (looking-at (rx (optional (seq "r" (* "#"))) "\"")))
    (let ((end (ignore-errors (scan-sexps (point) 1))))
      (when end
        (goto-char end)
        (forward-comment (point-max))))))
  (when (and (< (point) limit)
             (looking-at (concat blood--identifier-re "\\_>"))
             (<= (match-end 0) limit)
             ;; Do not take a strict keyword from the next declaration.
             (not (member (match-string-no-properties 0)
                          blood--strict-declaration-kinds)))
    (cons (point) (goto-char (match-end 0)))))

(defun blood--declaration-face ()
  "Select a standard face for the declaration in match group 1."
  (pcase (match-string-no-properties 1)
    ((or "fn" "op" "macro" "callback") 'font-lock-function-name-face)
    ((or "const" "static") 'font-lock-variable-name-face)
    (_ 'font-lock-type-face)))

(defun blood--preceding-code-char (pos)
  "Return the character before POS after skipping whitespace and comments."
  (save-excursion
    (goto-char pos)
    (forward-comment (- (point)))
    (char-before)))

(defun blood--signature-const-p (kind pos)
  "Return non-nil if KIND at POS looks like a const within a signature."
  (and (equal kind "const")
       (memq (blood--preceding-code-char pos) '(?< ?, ?*))))

(defun blood--match-declaration (limit)
  "Find a Blood declaration beginning after point and ending before LIMIT."
  (catch 'found
    (while (re-search-forward blood--declaration-re limit t)
      (let* ((start (match-beginning 0))
             (keyword (match-beginning 1))
             (end (point))
             (kind (match-string-no-properties 1))
             (name (unless (or (nth 8 (blood--parse-state keyword))
                               (and (equal kind "const")
                                    (eq (blood--preceding-code-char keyword) ?*)))
                     (save-excursion (blood--name-bounds kind limit)))))
        (when name
          (goto-char (cdr name))
          (set-match-data (list start (point) keyword end (car name) (cdr name)))
          (throw 'found t))))))

(defun blood--match-resume (limit)
  "Find a bare resume call before LIMIT."
  (catch 'found
    (while (re-search-forward (rx symbol-start (group "resume") symbol-end
                                  (* space) "(")
                              limit t)
      (unless (save-excursion
                (goto-char (match-beginning 1))
                (skip-chars-backward " \t\n")
                (eq (char-before) ?.))
        (throw 'found t)))))

(defconst blood--font-lock-keywords
  `((blood--match-declaration
     (1 font-lock-keyword-face) (2 (blood--declaration-face)))
    (,(regexp-opt (append blood--strict-declaration-kinds
                          '("as" "break" "continue" "crate" "dyn" "else" "extern"
                            "fiber" "for" "forall" "if" "in" "let" "linear"
                            "loop" "match" "move" "mut" "pub" "pure" "ref"
                            "region" "return" "self" "Self" "super" "suspend"
                            "try" "unsafe" "use" "where" "while"))
                  'symbols)
     . font-lock-keyword-face)
    (,(regexp-opt '("bool" "char" "str" "f32" "f64" "i8" "i16" "i32" "i64"
                    "i128" "isize" "u8" "u16" "u32" "u64" "u128" "usize")
                  'symbols)
     . font-lock-type-face)
    (,(regexp-opt '("true" "false") 'symbols) . font-lock-constant-face)
    (,(rx symbol-start (group (or "deep" "shallow")) (+ space) "handler" symbol-end)
     (1 font-lock-keyword-face))
    (,(rx symbol-start (group "perform") (+ space) (+ (any "a-zA-Z0-9_."))
          (* blank) "(")
     (1 font-lock-keyword-face))
    (blood--match-resume (1 font-lock-keyword-face))
    (,(rx symbol-start (group "with") (+ space)
          (or "{" (seq (+ (any "a-zA-Z0-9_.")) (* space) (any "{("))))
     (1 font-lock-keyword-face))
    (,(rx symbol-start (group (or "finally" "handle")) (* space) "{")
     (1 font-lock-keyword-face))
    (,(rx "'" (any "a-zA-Z_") (* (any "a-zA-Z0-9_")) symbol-end)
     . font-lock-constant-face)
    (,(rx symbol-start digit (* (any "a-zA-Z0-9_")) symbol-end)
     . font-lock-constant-face))
  "Font Lock rules for Blood source.")

(cl-defstruct (blood--declaration (:constructor blood--make-declaration))
  kind name label start target end)

(defvar-local blood--index-cache nil
  "Pair of buffer text tick and declarations in source order.")

(defconst blood--member-kinds
  '(("effect" "op")
    ("handler" "op")
    ("trait" "fn" "const" "type")
    ("impl" "fn" "const" "type")
    ("bridge" "fn" "const" "type" "struct" "union" "callback")
    ("mod" . all))
  "Declaration kinds supported immediately inside each owner.")

(defconst blood--extent-re
  (concat "[][{}();/]\\|^[ \t]*" blood--declaration-re)
  "Search for a signature delimiter or the start of another declaration.")

(defun blood--declaration-extent (kind)
  "Return (BODY . END) for KIND starting with point after its name.
BODY is the opening brace of a block, when present.  END is the first
position following the declaration, or nil for an incomplete extent."
  (let ((blockp (member kind '("bridge" "effect" "enum" "fn" "handler" "impl"
                              "macro" "mod" "op" "struct" "trait" "union")))
        body end stop)
    (while (and (not stop) (re-search-forward blood--extent-re nil t))
      (let ((pos (match-beginning 0)))
        (unless (nth 8 (blood--parse-state pos))
          (cond
           ((match-beginning 1)
            (unless (blood--signature-const-p (match-string-no-properties 1)
                                              (match-beginning 1))
              (setq stop t)))
           ((memq (char-after pos) '(?\( ?\[ ?\{))
            (let ((close (ignore-errors (scan-sexps pos 1))))
              (if (and blockp (eq (char-after pos) ?\{))
                  (setq body pos end close stop t)
                (if close (goto-char close) (setq stop t)))))
           ((eq (char-after pos) ?/)
            (when (and blockp (not (memq (char-after) '(?/ ?*))))
              (forward-comment (point-max))
              (when (eq (char-after) ?\{)
                (let ((close (ignore-errors (scan-sexps (point) 1))))
                  (if close (goto-char close) (setq stop t))))))
           ((eq (char-after pos) ?\;)
            (setq end (point) stop t))
           (t (setq stop t))))))
    (cons body end)))

(defun blood--entry (kind start keyword-end owner)
  "Build a KIND declaration at START from KEYWORD-END and OWNER."
  (save-excursion
    (goto-char keyword-end)
    (let* ((implp (equal kind "impl"))
           (name (unless implp (blood--name-bounds kind (point-max)))))
      (when (or name implp)
        (let* ((extent (blood--declaration-extent kind))
               (body (car extent))
               (end (cdr extent))
               (spelling (and name (buffer-substring-no-properties (car name) (cdr name))))
               (label (if implp
                          (if body
                              (string-join (split-string
                                            (buffer-substring-no-properties start body))
                                           " ")
                            "impl")
                        spelling)))
          (list (blood--make-declaration
                 :kind kind :name (and spelling (string-remove-prefix "r#" spelling))
                 :label (if owner (concat (blood--declaration-label owner) "." label) label)
                 :start start :target (or (car name) start) :end end)
                body (cdr name)))))))

(defun blood--scan-declarations ()
  "Collect declarations of the entire current buffer in source order."
  (save-excursion
    (save-restriction
      (widen)
      (syntax-propertize (point-max))
      (goto-char (point-min))
      (let ((owners (make-hash-table :test #'eql))
            (case-fold-search nil)
            entries)
        (while (re-search-forward blood--declaration-re nil t)
          (let* ((start (match-beginning 0))
                 (kind-start (match-beginning 1))
                 (kind (match-string-no-properties 1))
                 (state (blood--parse-state kind-start))
                 (owner (gethash (nth 1 state) owners))
                 (members (and owner (cdr (assoc (blood--declaration-kind owner)
                                                 blood--member-kinds)))))
            (when (and (not (nth 8 state))
                       (not (blood--signature-const-p kind kind-start))
                       (or (<= (car state) 0)
                           (eq members 'all) (member kind members)))
              (let ((item (blood--entry kind
                                        (if (nth 8 (blood--parse-state start))
                                            kind-start
                                          start)
                                        (point) owner)))
                (when item
                  (cl-destructuring-bind (entry body name-end) item
                    (push entry entries)
                    (cond
                     ((and body (assoc kind blood--member-kinds))
                      (puthash body entry owners)
                      (goto-char (1+ body)))
                     ((blood--declaration-end entry)
                      (goto-char (blood--declaration-end entry)))
                     (name-end (goto-char name-end)))))))))
        (nreverse entries)))))

(defun blood--declarations ()
  "Return declarations of the current text revision."
  (let ((tick (buffer-chars-modified-tick)))
    (unless (eql tick (car blood--index-cache))
      (setq blood--index-cache (cons tick (blood--scan-declarations))))
    (cdr blood--index-cache)))

(defun blood--imenu-index ()
  "Build an Imenu alist with qualified names and unique labels."
  (let ((counts (make-hash-table :test #'equal)))
    (mapcar
     (lambda (item)
       (let* ((label (blood--declaration-label item))
              (count (1+ (gethash label counts 0))))
         (puthash label count counts)
         (cons (if (= count 1) label (format "%s [%d]" label count))
               (blood--declaration-target item))))
     (blood--declarations))))

(defun blood--current-defun ()
  "Return the name of the innermost known declaration enclosing point."
  (let ((here (point)) current)
    (cl-loop for item in (blood--declarations)
             for start = (blood--declaration-start item)
             for end = (blood--declaration-end item)
             while (<= start here)
             when (or (= here start) (and end (< here end)))
             do (setq current (blood--declaration-label item)))
    current))

(defun blood--beginning-of-defun (arg)
  "Move to the ARGth preceding declaration, or following if ARG is negative."
  (let* ((here (point))
         (backward (> arg 0))
         (remaining (abs arg))
         (items (blood--declarations)))
    (catch 'found
      (when (> remaining 0)
        (dolist (item (if backward (reverse items) items))
          (let ((start (blood--declaration-start item)))
            (when (and (<= (point-min) start (point-max))
                       (if backward
                           (< start here)
                         (> start (if (bolp) (line-end-position) here)))
                       (zerop (cl-decf remaining)))
              (goto-char start)
              (throw 'found t))))))))

(defun blood--end-of-defun ()
  "Move to the known end of the declaration starting at point."
  (let* ((here (point))
         (item (cl-find here (blood--declarations) :key #'blood--declaration-start))
         (end (and item (blood--declaration-end item))))
    (when (and end (<= end (point-max)))
      (goto-char end))))

(defun blood--xref-backend ()
  "Offer Blood's local definition search."
  'blood)

(cl-defmethod xref-backend-identifier-at-point ((_backend (eql blood)))
  (save-restriction
    (widen)
    (unless (nth 8 (blood--parse-state (point)))
      (let ((symbol (thing-at-point 'symbol t)))
        (and (blood--identifier-p symbol) symbol)))))

(cl-defmethod xref-backend-identifier-completion-table ((_backend (eql blood)))
  (delete-dups (delq nil (mapcar #'blood--declaration-name (blood--declarations)))))

(defun blood--xref-location (target line destination)
  "Make an Xref location for TARGET at LINE in DESTINATION.
DESTINATION is a live buffer or the name of the scanned file."
  (if (bufferp destination)
      (xref-make-buffer-location destination (set-marker (make-marker) target destination))
    (save-excursion
      (goto-char target)
      (xref-make-file-location destination line (- target (line-beginning-position))))))

(defun blood--xref-matches (predicate &optional destination)
  "Return Xref entries for names satisfying PREDICATE.
DESTINATION identifies the source of the text scanned here.  It defaults
to the current buffer."
  (save-restriction
    (widen)
    (cl-loop for item in (blood--declarations)
             for name = (blood--declaration-name item)
             for target = (blood--declaration-target item)
             when (and name (funcall predicate name))
             collect (let ((line (line-number-at-pos target)))
                       (xref-make
                        (format "%s %s (line %d)"
                                (blood--declaration-kind item)
                                (blood--declaration-label item) line)
                        (blood--xref-location target line (or destination (current-buffer))))))))

(cl-defmethod xref-backend-definitions ((_backend (eql blood)) identifier)
  (let ((name (string-remove-prefix "r#" identifier)))
    (blood--xref-matches (lambda (candidate) (string= name candidate)))))

(cl-defmethod xref-backend-apropos ((_backend (eql blood)) pattern)
  (let ((case-fold-search nil))
    (blood--xref-matches (lambda (name) (string-match-p pattern name)))))

(cl-defstruct (blood--project-search (:constructor blood--make-project-search))
  project root origin)

(defun blood--project-member (path root)
  "Return PATH's canonical name if it is a local Blood file within ROOT."
  (let ((default-directory root))
    (when (and (stringp path) (string-suffix-p ".blood" path)
               (not (file-remote-p path)))
      (let* ((file-name-handler-alist nil)
             ;; A symlink cycle can signal a plain error from file-truename.
             (canonical (ignore-errors (file-truename (expand-file-name path)))))
        (when (and canonical (string-prefix-p root canonical)
                   (string-suffix-p ".blood" canonical))
          canonical)))))

(defun blood--project-buffers (root origin)
  "Map canonical Blood file names within ROOT to their live buffers.
Prefer ORIGIN when several buffers contain text for the same file."
  (let ((buffers (make-hash-table :test #'equal)))
    (dolist (buffer (cons origin (buffer-list)))
      (when (buffer-live-p buffer)
        (let* ((file (buffer-file-name (or (buffer-base-buffer buffer) buffer)))
               (member (blood--project-member file root)))
          (when (and member (not (gethash member buffers)))
            (puthash member buffer buffers)))))
    buffers))

(defun blood--text-has-name-p (pattern)
  "Search for a possible identifier matching PATTERN in the entire buffer."
  (let ((case-fold-search nil))
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (re-search-forward pattern nil t)))))

(defun blood--insert-project-file (file)
  "Insert FILE literally if it can be read as a regular local file."
  (let ((file-name-handler-alist nil))
    (condition-case nil
        (when (and (file-regular-p file) (file-readable-p file))
          (insert-file-contents-literally file))
      (file-error nil))))

(defun blood--project-file-matches (file buffer name pattern)
  "Find declarations of NAME in FILE or its live BUFFER.
PATTERN cheaply excludes text without a possible match before parsing."
  (when (or (not buffer) (with-current-buffer buffer (blood--text-has-name-p pattern)))
    (let ((inhibit-modification-hooks t))
      (with-temp-buffer
        (when (if buffer
                  (progn
                    (insert (with-current-buffer buffer
                              (save-restriction
                                (widen)
                                (buffer-substring-no-properties (point-min) (point-max)))))
                    t)
                (blood--insert-project-file file))
          (when (or buffer (blood--text-has-name-p pattern))
            (unless buffer
              (decode-coding-region (point-min) (point-max) 'utf-8-with-signature))
            (set-syntax-table blood-mode-syntax-table)
            (setq-local syntax-propertize-function #'blood--syntax-propertize
                        parse-sexp-ignore-comments t)
            (blood--xref-matches (lambda (candidate) (string= name candidate))
                                 (or buffer file))))))))

(cl-defmethod xref-backend-definitions ((backend blood--project-search) identifier)
  (let* ((project (blood--project-search-project backend))
         (root (blood--project-search-root backend))
         (origin (blood--project-search-origin backend))
         (origin-file (and (buffer-live-p origin)
                           (buffer-file-name (or (buffer-base-buffer origin) origin))))
         (buffers (blood--project-buffers root origin))
         (seen (make-hash-table :test #'equal))
         (name (string-remove-prefix "r#" identifier))
         (pattern (concat "\\(?:\\`\\|[^a-zA-Z0-9_]\\)" (regexp-quote name)
                          "\\(?:\\'\\|[^a-zA-Z0-9_]\\)")))
    (cl-loop for path in (cons origin-file (project-files project))
             for member = (blood--project-member path root)
             when (and member (not (gethash member seen)))
             append (progn
                      (puthash member t seen)
                      (blood--project-file-matches member (gethash member buffers) name pattern)))))

;;;###autoload
(defun blood-find-project-definitions (identifier)
  "Find declarations of IDENTIFIER in Blood files of the current local project.
Use the identifier at point as the prompt default.  Include unsaved
text of visited project files.  Results are name matches, including
overloads.  Use \\[xref-go-back] to return from a definition."
  (interactive
   (let ((name (xref-backend-identifier-at-point 'blood)))
     (list (read-string (format-prompt "Find Blood project definitions of" name)
                        nil nil name))))
  (unless (blood--identifier-p identifier)
    (user-error "Enter one Blood identifier"))
  (let* ((directory (or project-current-directory-override default-directory))
         (project (and (not (file-remote-p directory)) (project-current nil directory)))
         (root (and project (project-root project))))
    (unless (and root (not (file-remote-p root)))
      (user-error "Current buffer has no local project"))
    (let* ((backend (blood--make-project-search
                     :project project
                     :root (file-name-as-directory (file-truename root))
                     :origin (current-buffer)))
           (xref-backend-functions (list (lambda () backend))))
      (xref-find-definitions identifier))))

;;;###autoload
(define-derived-mode blood-mode prog-mode "Blood"
  "Major mode for editing Blood source code."
  :syntax-table blood-mode-syntax-table
  (setq-local syntax-propertize-function #'blood--syntax-propertize
              parse-sexp-ignore-comments t
              font-lock-defaults '(blood--font-lock-keywords nil nil)
              font-lock-syntactic-face-function #'blood--syntactic-face
              comment-start "// "
              comment-end ""
              comment-start-skip "//+\\s-*\\|/\\*+\\s-*"
              imenu-create-index-function #'blood--imenu-index
              imenu-auto-rescan t
              imenu-auto-rescan-maxout most-positive-fixnum
              beginning-of-defun-function #'blood--beginning-of-defun
              end-of-defun-function #'blood--end-of-defun
              add-log-current-defun-function #'blood--current-defun)
  (add-hook 'before-change-functions #'blood--flush-syntax-before-change nil t)
  (add-hook 'xref-backend-functions #'blood--xref-backend nil t))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.blood\\'" . blood-mode))

(provide 'blood-mode)

;;; blood-mode.el ends here
