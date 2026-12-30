;;; bench.el --- Time the two Blood editing workloads -*- lexical-binding: t; -*-

(require 'blood-mode)
(require 'xref)

(defmacro blood-bench--ms (&rest forms)
  "Return elapsed milliseconds for FORMS."
  (declare (indent 0))
  `(let ((start (current-time)))
     ,@forms
     (* 1000.0 (float-time (time-since start)))))

(defun blood-bench--trial (file mode trial)
  "Measure one TRIAL of MODE on FILE with I/O outside the timings."
  (with-temp-buffer
    (insert-file-contents file)
    (garbage-collect)
    (let ((activate (blood-bench--ms (funcall mode)))
          (paint (blood-bench--ms (font-lock-ensure))))
      (princ (format "%s,%s,%d,%.4f,%.4f" file mode trial activate paint))
      (if (eq mode 'fundamental-mode)
          (princ ",,,\n")
        (let* ((backend (xref-find-backend))
               (first (blood-bench--ms
                        (unless (xref-backend-definitions backend "main")
                          (error "Missing main in %s" file))))
               (warm (blood-bench--ms
                       (dotimes (_ 100) (xref-backend-definitions backend "main")))))
          (goto-char (point-min))
          (insert "// edit\n")
          (princ (format ",%.4f,%.4f,%.4f\n" first (* 10 warm)
                         (blood-bench--ms
                           (xref-backend-definitions backend "main")))))))))

(let ((default-directory (file-name-as-directory
                          (expand-file-name (pop command-line-args-left)))))
  (princ "file,mode,trial,activate_ms,fontify_ms,index_ms,cached_us,reindex_ms\n")
  (dolist (file '("corpus/transaction/transaction.blood" "src/selfhost/main.blood"))
    (dotimes (trial 12)
      (dolist (mode (if (zerop (% trial 2))
                        '(fundamental-mode blood-mode)
                      '(blood-mode fundamental-mode)))
        (blood-bench--trial file mode trial)))))
