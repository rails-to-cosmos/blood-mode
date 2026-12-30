;;; blood-project-test.el --- Project navigation tests -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-only

(require 'blood-mode)
(require 'ert)

(cl-defmethod project-root ((project (head blood-test-project)))
  (cadr project))

(cl-defmethod project-files ((project (head blood-test-project)) &optional _dirs)
  (cddr project))

(defmacro blood-test--project (files &rest body)
  "Run BODY within a temporary Blood project enumerating FILES."
  (declare (indent 1))
  `(let ((root (file-name-as-directory (file-truename (make-temp-file "blood project " t)))))
     (unwind-protect
         (let* ((default-directory root)
                (project (cons 'blood-test-project (cons root ,files)))
                (project-find-functions (list (lambda (_directory) project)))
                (xref--marker-ring (make-ring xref-marker-ring-length)))
           (with-temp-buffer
             (blood-mode)
             ,@body))
       (delete-directory root t))))

(defun blood-test--project-file (name contents)
  "Write CONTENTS to NAME within the current temporary project."
  (let ((file (expand-file-name name)))
    (with-temp-file file (insert contents))
    file))

(defun blood-test--project-fetcher (name)
  "Run the public project command for NAME and return Xref's refresh function."
  (let ((xref-show-definitions-function (lambda (fetcher _alist) fetcher)))
    (blood-find-project-definitions name)))

(ert-deftest blood-test-project-includes-only-local-members ()
  (blood-test--project '("lib.blood" "./lib.blood" "alias.blood" "escape.blood"
                         "cycle.blood" "ignored.txt" "missing.blood" "directory.blood")
    (let ((outside (make-temp-file "blood outside " nil ".blood" "fn task() {}\n"))
          (lib (blood-test--project-file "lib.blood" "fn task() {}\n")))
      (unwind-protect
          (progn
            (condition-case err
                (progn (make-symbolic-link lib "alias.blood")
                       (make-symbolic-link outside "escape.blood")
                       (make-symbolic-link "cycle.blood" "cycle.blood"))
              (file-error (ert-skip (error-message-string err))))
            (blood-test--project-file "ignored.txt" "fn task() {}\n")
            (blood-test--project-file "unlisted.blood" "fn task() {}\n")
            (make-directory "directory.blood")
            (let* ((results (funcall (blood-test--project-fetcher "task")))
                   (files (mapcar (lambda (item)
                                    (xref-location-group (xref-item-location item)))
                                  results)))
              (should (equal files (list lib)))
              (should-not (get-file-buffer lib))))
        (delete-file outside)))))

(ert-deftest blood-test-project-does-not-expand-remote-paths ()
  (blood-test--project '("/blood-test-remote:/outside.blood" "local.blood")
    (blood-test--project-file "local.blood" "fn task() {}\n")
    (let ((visited (generate-new-buffer " *blood remote*"))
          (file-name-handler-alist
           (cons '("^/blood-test-remote:" . blood-test--remote-handler)
                 file-name-handler-alist)))
      (unwind-protect
          (cl-letf (((symbol-function 'blood-test--remote-handler)
                     (lambda (operation &rest _)
                       (if (eq operation 'file-remote-p)
                           "/blood-test-remote:"
                         (ert-fail (list "Used a remote path" operation))))))
            (with-current-buffer visited
              (setq buffer-file-name "/blood-test-remote:/visited.blood"))
            (should (= (length (funcall (blood-test--project-fetcher "task"))) 1)))
        (with-current-buffer visited (setq buffer-file-name nil))
        (kill-buffer visited)))))

(ert-deftest blood-test-project-prefilters-without-activating-files ()
  (blood-test--project '("raw.blood" "prefix.blood" "case.blood" "unreadable.blood")
    (let* ((raw (blood-test--project-file
                 "raw.blood"
                 (concat "// -*- eval: (error \"executed local variables\") -*-\n"
                         "const s: &str = r#\"inner \"\nfn r#const() {}\n\"!\"#;\n"
                         "fn r#const() {}\n")))
           (unreadable (blood-test--project-file "unreadable.blood" "fn r#const() {}\n"))
           (scan (symbol-function 'blood--scan-declarations))
           (readable (symbol-function 'file-readable-p))
           (scans 0)
           (find-file-hook (list (lambda () (error "visited unopened source"))))
           (blood-mode-hook (list (lambda () (error "activated mode on unopened source"))))
           (enable-local-eval t))
      (blood-test--project-file "prefix.blood" "fn constant() {}\n")
      (blood-test--project-file "case.blood" "fn Const() {}\n")
      (cl-letf (((symbol-function 'blood--scan-declarations)
                 (lambda () (cl-incf scans) (funcall scan)))
                ((symbol-function 'file-readable-p)
                 (lambda (file) (and (not (equal file unreadable)) (funcall readable file)))))
        (let ((results (funcall (blood-test--project-fetcher "r#const"))))
          (should (= scans 1))
          (should (= (length results) 1))
          (should (equal (xref-location-group (xref-item-location (car results))) raw))))
      (should-not (get-file-buffer raw)))))

(ert-deftest blood-test-project-refresh-uses-unsaved-narrowed-source ()
  (blood-test--project '("visited.blood")
    (setq buffer-file-name (expand-file-name "origin.blood"))
    (insert "fn task() {}\n")
    (let ((origin (current-buffer))
          (visited (generate-new-buffer " *blood visited*"))
          (file (blood-test--project-file "visited.blood" "fn disk_only() {}\n")))
      (unwind-protect
          (progn
            (with-current-buffer visited
              (setq buffer-file-name file)
              (insert "fn task() {}\nfn task() {}\n")
              (narrow-to-region (line-beginning-position) (point-max)))
            (let* ((fetcher (blood-test--project-fetcher "task"))
                   (results (with-temp-buffer (funcall fetcher)))
                   (buffers (mapcar (lambda (item)
                                      (marker-buffer
                                       (xref-location-marker (xref-item-location item))))
                                    results)))
              (should (equal buffers (list origin visited visited)))
              (should (eq (xref-find-backend) 'blood))
              (should (= 1 (length (xref-backend-definitions 'blood "task"))))
              (with-current-buffer visited
                (should (eq major-mode 'fundamental-mode))
                (should (buffer-narrowed-p))
                (should (buffer-modified-p))
                (should (= (point) (point-max)))
                (widen)
                (erase-buffer)
                (insert "fn fresh_name() {}\n"))
              (should (= 1 (length (funcall fetcher))))))
        (kill-buffer visited)))))

(ert-deftest blood-test-project-jump-uses-character-columns-and-returns ()
  (blood-test--project '("math.blood")
    (let* ((coding-system-for-write 'utf-8-with-signature-dos)
           (file (blood-test--project-file "math.blood" "/* café */\tfn factorial() {}\n"))
           (origin (current-buffer)))
      (unwind-protect
          (save-window-excursion
            (switch-to-buffer origin)
            (insert "factorial(5)")
            (goto-char 3)
            (blood-find-project-definitions "factorial")
            (should (equal buffer-file-name file))
            (should (looking-at "factorial"))
            (xref-go-back)
            (should (eq (current-buffer) origin))
            (should (= (point) 3)))
        (let ((buffer (get-file-buffer file)))
          (when buffer (kill-buffer buffer)))))))

(ert-deftest blood-test-project-interactive-default-and-no-matches ()
  (blood-test--project '()
    (insert "r#const")
    (goto-char 4)
    (let ((xref-show-definitions-function (lambda (fetcher _alist) (funcall fetcher))))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (_prompt _initial _history default &rest _)
                   (should (equal default "r#const"))
                   default)))
        (should-error (call-interactively #'blood-find-project-definitions)
                      :type 'user-error)))))

(ert-deftest blood-test-project-rejects-invalid-name-and-nonlocal-project ()
  (with-temp-buffer
    (cl-letf (((symbol-function 'project-current)
               (lambda (&rest _) (ert-fail "Invalid query started project discovery"))))
      (dolist (name '("" "a.b" "r#" "a b" "1a"))
        (should-error (blood-find-project-definitions name) :type 'user-error)))
    (let ((project-find-functions nil))
      (should-error (blood-find-project-definitions "task") :type 'user-error))
    (let ((project-find-functions (list (lambda (_) '(blood-test-project "/ssh:host:/")))))
      (should-error (blood-find-project-definitions "task") :type 'user-error))
    (let ((default-directory "/ssh:host:/"))
      (cl-letf (((symbol-function 'project-current)
                 (lambda (&rest _) (ert-fail "Searched a remote directory"))))
        (should-error (blood-find-project-definitions "task") :type 'user-error)))))

(ert-deftest blood-test-project-quit-releases-scratch-buffer ()
  (blood-test--project '("lib.blood")
    (blood-test--project-file "lib.blood" "fn task() {}\n")
    (let ((fetcher (blood-test--project-fetcher "task"))
          scratch)
      (cl-letf (((symbol-function 'blood--scan-declarations)
                 (lambda () (setq scratch (current-buffer)) (signal 'quit nil))))
        (should (eq (condition-case nil (funcall fetcher) (quit 'quit)) 'quit)))
      (should (bufferp scratch))
      (should-not (buffer-live-p scratch)))))

;;; blood-project-test.el ends here
