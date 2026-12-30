;;; blood-mode-test.el --- Tests for Blood mode -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-only

(require 'blood-mode)
(require 'ert)
(require 'which-func)

(defmacro blood-test--buffer (source &rest body)
  "Run BODY in a Blood buffer containing SOURCE."
  (declare (indent 1))
  `(with-temp-buffer
     (insert ,source)
     (goto-char (point-min))
     (blood-mode)
     ,@body))

(defun blood-test--at (text &optional offset)
  "Move to the first TEXT plus OFFSET and return point."
  (goto-char (point-min))
  (search-forward text)
  (goto-char (+ (match-beginning 0) (or offset 0))))

(defun blood-test--face (text &optional offset)
  "Return the face at TEXT plus OFFSET after fontification."
  (font-lock-ensure)
  (get-text-property (blood-test--at text offset) 'face))

(defun blood-test--names ()
  "Return the names offered by Imenu."
  (mapcar #'car (imenu--make-index-alist t)))

(ert-deftest blood-test-auto-mode-and-comment-command ()
  (with-temp-buffer
    (setq buffer-file-name "/tmp/example.blood")
    (set-auto-mode)
    (should (eq major-mode 'blood-mode))
    (should (derived-mode-p 'prog-mode))
    (insert "fn f() {}\n")
    (comment-region (point-min) (point-max))
    (should (string-prefix-p "// " (buffer-string)))
    (uncomment-region (point-min) (point-max))
    (should (equal (buffer-string) "fn f() {}\n"))))

(ert-deftest blood-test-nested-and-documentation-comments ()
  (blood-test--buffer "/// Documentation\n//// Ordinary\n/* outer /* nested */ fn hidden() {} */\nfn visible() {}\n"
    (should (eq (blood-test--face "Documentation") 'font-lock-doc-face))
    (should (eq (blood-test--face "Ordinary") 'font-lock-comment-face))
    (should (eq (blood-test--face "hidden") 'font-lock-comment-face))
    (should (equal (blood-test--names) '("visible")))))

(ert-deftest blood-test-char-lifetime-and-byte-string ()
  (blood-test--buffer "fn f<'a>(s: &'a str) { let c = '\\u{61}'; let b = b\"// bytes\"; }\n"
    (should-not (nth 3 (syntax-ppss (blood-test--at "'a" 1))))
    (should (nth 3 (syntax-ppss (blood-test--at "u{61}"))))
    (should (eq (blood-test--face "bytes") 'font-lock-string-face))
    (should (eq (blood-test--face "str") 'font-lock-type-face))))

(ert-deftest blood-test-raw-string-hash-count-and-backslash ()
  (blood-test--buffer
      (concat "const s: &str = r####\"a\\\"###\nfn hidden() {}\n\\\"####;\n"
              "const trailing: &str = r\"raw\\\";\nfn visible() {}\n")
    (should (eq (blood-test--face "hidden") 'font-lock-string-face))
    (should (equal (blood-test--names) '("s" "trailing" "visible")))))

(ert-deftest blood-test-raw-delimiter-edits-before-fontification ()
  (let ((syntax-propertize-chunk-size 64))
    (blood-test--buffer
        (concat "const s: &str = r###\"\n" (make-string 90 ?a)
                "\n\"###;\nfn visible() {}\n")
      (syntax-propertize (+ 50 (point-min)))
      (blood-test--at "\"###;" 1)
      (delete-char 1)
      (should-not (member "visible" (blood-test--names)))
      (blood-test--at "\"##;" 1)
      (insert "#")
      (should (equal (blood-test--names) '("s" "visible")))
      (should (eq (blood-test--face "visible") 'font-lock-function-name-face)))))

(ert-deftest blood-test-deleted-delimiter-agrees-with-fresh-syntax ()
  (cl-flet ((state (pos)
              (save-excursion
                (mapcar
                 (lambda (at)
                   (goto-char at)
                   (list (nth 3 (syntax-ppss))
                         (xref-backend-identifier-at-point (xref-find-backend))))
                 (list (1+ (point-min)) pos)))))
    (dolist (source '("'a'" "'\\n'" "r#\"" "r#a" "r#\"x\"#"
                      "'a'\nfn visible() {}\n"))
      (dolist (fontified '(nil t))
        (blood-test--buffer source
          (if fontified (font-lock-ensure) (syntax-ppss (point-max)))
          (goto-char (point-min))
          (goto-char (1- (line-end-position)))
          (let* ((pos (point))
                 (before (state pos))
                 (deleted (delete-and-extract-region pos (1+ pos)))
                 (actual (state pos))
                 (text (buffer-substring-no-properties (point-min) (point-max))))
            (blood-test--buffer text
              (should (equal (state pos) actual)))
            (insert deleted)
            (should (equal (state pos) before))))))))

(ert-deftest blood-test-delimiter-edit-away-from-point-in-narrowing ()
  (blood-test--buffer "// previous\nr#########\"\nfn visible() {}\n"
    (should (nth 3 (syntax-ppss (point-max))))
    (let ((prefix (blood-test--at "r#" 2))
          (quote-pos (blood-test--at "#\"" 1)))
      (save-restriction
        (narrow-to-region (+ prefix 2) (point-max))
        (goto-char (point-max))
        (delete-region quote-pos (1+ quote-pos))
        (should (buffer-narrowed-p))
        (should (= (point) (point-max))))
      (should-not (nth 3 (syntax-ppss prefix))))))

(ert-deftest blood-test-raw-identifier-keeps-its-name-and-face ()
  (blood-test--buffer "fn r#const() {} \nfn user() { r#const(); }\n"
    (should (eq (blood-test--face "r#const" 2) 'font-lock-function-name-face))
    (blood-test--at "r#const();" 2)
    (let ((backend (xref-find-backend)))
      (should (eq backend 'blood))
      (should (equal (xref-backend-identifier-at-point backend) "r#const"))
      (should (= (length (xref-backend-definitions backend "r#const")) 1))
      (should (equal (xref-backend-identifier-completion-table backend)
                     '("const" "user"))))))

(ert-deftest blood-test-contextual-effect-faces ()
  (blood-test--buffer
      "deep handler H for E { op step() { resume(1) } }\nfn handler() {\n let with = 1;\n object.resume();\n with H {} handle { perform E.step(); }\n}\n"
    (dolist (text '("deep" "handler H" "resume(1)" "with H" "handle {" "perform"))
      (should (eq (blood-test--face text) 'font-lock-keyword-face)))
    (should-not (blood-test--face "with ="))
    (should-not (blood-test--face ".resume();" 1))
    (should (equal (blood-test--names) '("H" "H.step" "handler")))))

(ert-deftest blood-test-case-sensitive-declarations ()
  (blood-test--buffer "FN wrong() {}\nfn right() {}\n"
    (should-not (blood-test--face "FN"))
    (should (equal (blood-test--names) '("right")))))

(ert-deftest blood-test-signature-contents-are-not-declarations ()
  (blood-test--buffer
      (concat "fn grow<const N: usize>(data: [i32; N]) -> *const i32 {}\n"
              "type handler = i32;\n"
              "fn convert<T>(value: T) -> handler where T: Copy { 42 }\n")
    (should (eq (blood-test--face "const i32" 6) 'font-lock-type-face))
    (should (equal (blood-test--names) '("grow" "handler" "convert")))))

(ert-deftest blood-test-multiline-signature-continues-past-const ()
  (blood-test--buffer
      (concat "fn inspect< /* generics */\n    const N: usize,\n    const M: usize\n"
              ">(data: [u8; N]) -> * // pointer qualifier\n    const u8 {\n"
              "    data\n}\nconst AFTER: usize = 1;\n")
    (should (eq (blood-test--face "const u8" 6) 'font-lock-type-face))
    (should (equal (blood-test--names) '("inspect" "AFTER")))
    (blood-test--at "    data")
    (should (equal (which-function) "inspect"))
    (end-of-defun)
    (skip-chars-backward " \t\n")
    (should (eq (char-before) ?\}))))

(ert-deftest blood-test-xref-offers-owners-and-overloads ()
  (blood-test--buffer
      "effect E { op step() -> (); }\ndeep handler H for E { op step() {} }\ntrait T { fn run(a: i32); }\nimpl T for S { fn run(a: i32) {} }\nfn f(a: i32) {}\nfn f(a: bool) {}\n"
    (should (equal (blood-test--names)
                   '("E" "E.step" "H" "H.step" "T" "T.run"
                     "impl T for S" "impl T for S.run" "f" "f [2]")))
    (cl-flet ((definition-lines
               (id)
               (mapcar (lambda (item)
                         (line-number-at-pos
                          (xref-location-marker (xref-item-location item))))
                       (xref-backend-definitions (xref-find-backend) id))))
      (should (equal (definition-lines "step") '(1 2)))
      (should (equal (definition-lines "f") '(5 6))))))

(ert-deftest blood-test-xref-uses-wide-syntax-state ()
  (blood-test--buffer "const s: &str = r#\"\nfn hidden() {}\n\"#;\nfn visible() {}\n"
    (blood-test--names)
    (narrow-to-region (blood-test--at "fn hidden") (point-max))
    (blood-test--at "hidden" 2)
    (should-not (xref-backend-identifier-at-point (xref-find-backend)))))

(ert-deftest blood-test-xref-location-follows-later-insertion ()
  (blood-test--buffer "fn example() {}\n"
    (let* ((result (car (xref-backend-definitions (xref-find-backend) "example")))
           (location (xref-item-location result)))
      (goto-char (point-min))
      (insert "// Earlier text\n")
      (goto-char (xref-location-marker location))
      (should (looking-at "example")))))

(ert-deftest blood-test-imenu-updates-on-unsaved-rename ()
  (blood-test--buffer "fn before() {}\nfn next() {}\n"
    (imenu "before")
    (should (looking-at "before"))
    (delete-region (point) (+ (point) (length "before")))
    (insert "after")
    (should (equal (blood-test--names) '("after" "next")))
    (imenu "after")
    (should (looking-at "after"))))

(ert-deftest blood-test-navigation-shares-one-scan-per-text-revision ()
  (blood-test--buffer "fn example() { 1 }\n"
    (let ((scans 0)
          (scan (symbol-function 'blood--scan-declarations)))
      (cl-letf (((symbol-function 'blood--scan-declarations)
                 (lambda () (cl-incf scans) (funcall scan))))
        (dotimes (revision 2)
          (imenu "example")
          (xref-backend-definitions (xref-find-backend) "example")
          (which-function)
          (should (= scans (1+ revision)))
          (insert "  "))))))

(ert-deftest blood-test-defun-motion-past-effect-row ()
  (blood-test--buffer "fn first() / /* row */ {DB} {\n  42\n}\n\nfn second() {\n  7\n}\n\nfn third() {\n  9\n}\n"
    (blood-test--at "42")
    (should (equal (which-function) "first"))
    (end-of-defun)
    (save-excursion
      (skip-chars-backward " \t\n")
      (should (eq (char-before) ?\}))
      (should (= (line-number-at-pos) 3)))
    (beginning-of-defun -1)
    (should (looking-at "fn second"))
    (blood-test--at "  7")
    (beginning-of-defun 2)
    (should (looking-at "fn first"))
    (blood-test--at "  9")
    (end-of-defun -2)
    (skip-chars-backward " \t\n")
    (should (= (line-number-at-pos) 3))))

(ert-deftest blood-test-motion-does-not-stick-on-indented-member ()
  (blood-test--buffer "effect E {\n    op one() -> ();\n    op two() -> ();\n}\n"
    (blood-test--at "two")
    (beginning-of-defun 2)
    (should (looking-at "    op one"))
    (beginning-of-defun -1)
    (should (looking-at "    op two"))))

(ert-deftest blood-test-incomplete-declaration-remains-searchable ()
  (blood-test--buffer "fn good() {}\nfn incomplete() {\n"
    (should (equal (blood-test--names) '("good" "incomplete")))
    (goto-char (point-max))
    (insert "    1\n}\n")
    (blood-test--at "    1")
    (should (equal (which-function) "incomplete"))))

(load (expand-file-name "blood-project-test.el" (file-name-directory load-file-name))
      nil 'nomessage)

(provide 'blood-mode-test)

;;; blood-mode-test.el ends here
