;;; project-lookup.el --- Measure explicit Blood project searches -*- lexical-binding: t; -*-

(require 'blood-mode)
(require 'xref)

(let* ((root (file-name-as-directory
              (expand-file-name (pop command-line-args-left))))
       (enable-local-variables nil)
       (file (expand-file-name "corpus/identity/main.blood" root)))
  (find-file file)
  (princ "trial,name,count,ms\n")
  (dotimes (trial 6)
    (let ((names '("blood_no_such_name_1234" "factorial" "main")))
      (dolist (name (if (zerop (% trial 2)) names (reverse names)))
        (garbage-collect)
        (let* ((count 0)
               (xref-show-definitions-function
                (lambda (fetcher _options)
                  (setq count (length (funcall fetcher)))))
               (start (current-time)))
          (condition-case problem
              (blood-find-project-definitions name)
            (user-error
             (unless (and (equal name "blood_no_such_name_1234")
                          (string-match-p "No definitions?" (error-message-string problem)))
               (signal (car problem) (cdr problem)))))
          (let ((ms (* 1000.0 (float-time (time-since start)))))
            (unless (pcase name
                      ("factorial" (= count 8))
                      ("main" (> count 1000))
                      (_ (zerop count)))
              (error "Unexpected result count for %s: %d" name count))
            (princ (format "%d,%s,%d,%.3f\n" trial name count ms))))))))
