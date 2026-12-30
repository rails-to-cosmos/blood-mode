;;; corpus.el --- Verify editor behavior against the Blood checkout -*- lexical-binding: t; -*-

(require 'blood-mode)
(require 'ert)
(require 'xref)

(defun blood-corpus--lines (name)
  "Return sorted source lines found through the active Xref backend for NAME."
  (sort (mapcar (lambda (item)
                  (line-number-at-pos (xref-location-marker (xref-item-location item))))
                (xref-backend-definitions (xref-find-backend) name))
        #'<))

(defun blood-corpus--check (file)
  "Exercise FILE without evaluating local variables or visiting it."
  (with-temp-buffer
    (insert-file-contents file)
    (blood-mode)
    (let ((index (funcall imenu-create-index-function)))
      (font-lock-ensure)
      (pcase file
        ("corpus/transaction/transaction.blood"
         (should (= 17 (length index)))
         (should (equal (blood-corpus--lines "query_balance") '(19 97)))
         (goto-char (point-min))
         (search-forward "DB.query_balance")
         (beginning-of-defun)
         (should (= 61 (line-number-at-pos)))
         (end-of-defun)
         (skip-chars-backward " \t\r\n")
         (should (= 76 (line-number-at-pos))))
        ("examples/multiple_dispatch.blood"
         (should (equal (blood-corpus--lines "area") '(60 65 70))))
        ("examples/blood_typeck.blood"
         (should (member 129 (blood-corpus--lines "union"))))
        ("examples/blood_lexer.blood"
         (should (equal (blood-corpus--lines "main") '(1205))))
        ("tests/golden/t10_raw_ident.blood"
         (should (equal (blood-corpus--lines "r#return") '(11))))
        ("tests/golden/t05_visibility.blood"
         (should (equal (blood-corpus--lines "crate_fn") '(5))))))))

(let* ((default-directory (file-name-as-directory
                           (expand-file-name (pop command-line-args-left))))
       (revision (car (process-lines "git" "rev-parse" "HEAD")))
       (files (process-lines "git" "ls-files" "--" "*.blood")))
  (unless (equal revision "3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2")
    (error "Line-number checks require Blood 3ceccbd, found %s" revision))
  (should (= (length files) 1288))
  (dolist (file files)
    (condition-case err
        (blood-corpus--check file)
      (error (error "%s: %S" file err))))
  (with-temp-buffer
    (setq buffer-file-name (expand-file-name "corpus/identity/main.blood"))
    (insert-file-contents buffer-file-name)
    (blood-mode)
    (let* (locations
           (xref-show-definitions-function
            (lambda (fetcher _options)
              (dolist (item (funcall fetcher))
                (let ((location (xref-item-location item)))
                  (push (cons (file-relative-name (xref-location-group location))
                              (xref-location-line location))
                        locations))))))
      (blood-find-project-definitions "factorial")
      (should (equal (sort locations (lambda (a b) (string< (car a) (car b))))
                     '(("corpus/identity/mathlib.blood" . 3)
                       ("examples/test_framework.blood" . 19)
                       ("src/bootstrap/bloodc/tests/codegen_fixtures/recursion.blood" . 1)
                       ("tests/blood-test/test_framework.blood" . 19)
                       ("tests/golden/t00_recursion.blood" . 5)
                       ("tests/golden/t05_dispatch_recursive.blood" . 7)
                       ("tests/golden/t09_spec_clauses.blood" . 14)
                       ("tests/proving/mathlib.blood" . 3))))))
  (message "Indexed and highlighted %d files at %s" (length files) revision))
