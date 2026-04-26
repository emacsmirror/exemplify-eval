;;; exemplify-eval.el --- Create arrowified examples from sexps -*- lexical-binding: t -*-

;; SPDX-FileCopyrightText: © flandrew <https://flandrew.srht.site/listful>

;;---------------------------------------------------------------------------
;; Author:    flandrew
;; Created:   2024-09-29
;; Updated:   2026-04-26
;; Keywords:  convenience, lisp
;; Homepage:  <https://flandrew.srht.site/listful/software.html>
;;---------------------------------------------------------------------------
;; Package-Version:  0.5-git
;; Package-Requires: ((emacs "25.1"))
;;---------------------------------------------------------------------------

;; SPDX-License-Identifier: GPL-3.0-or-later

;; This file is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published
;; by the Free Software Foundation, either version 3 of the License,
;; or (at your option) any later version.
;;
;; This file is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this file. If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:
;;
;; Exemplify-Eval creates Exemplify-ERT–like evaluations.
;;
;; From this:
;;   (* 6 7)
;;   (cons :a 1)
;;   (vector 'a 'b 'c)
;;   (make-hash-table :test 'equal)
;;   (h<-alist '((:a . 1) (:b . 2)))
;;   (h<-alist '((:a . 1) (:b . 2) (:c . 3) (:d . 4) (:e . 5)))
;;
;; To this:
;;   (* 6 7) => 42
;;   (cons :a 1) => '(:a . 1)
;;   (vector 'a 'b 'c) => [a b c]
;;   (make-hash-table :test 'equal) H=> (h*)
;;   (h<-alist '((:a . 1) (:b . 2))) H=> (h* :a 1 :b 2)
;;   (h<-alist '((:a . 1) (:b . 2) (:c . 3) (:d . 4) (:e . 5)))
;;   H=> (h* :a 1
;;           :b 2
;;           :c 3
;;           :d 4
;;           :e 5)
;;
;; The native hash table format can also be used instead of xht's:
;;   (make-hash-table) => #s(hash-table)
;;
;; These examples can double as ERT tests when used with Exemplify-ERT.
;;
;;;; For all the details, please do see the README
;;
;; Open it easily with:
;;   (find-file-read-only "README.org")   <--- C-x C-e here¹
;;
;; or from any buffer:
;;   M-x exemplify-eval-see-readme
;;
;; or read it online:
;;   <https://flandrew.srht.site/listful/sw-emacs-exemplify-eval.html>
;;
;; ¹ or the key that ‘eval-last-sexp’ is bound to, if not C-x C-e.
;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;;; Acknowledgments:
;;
;; The functions ‘exemplify-eval--s-esc’, ‘exemplify-eval--s-escape’, and
;; ‘exemplify-eval--s-escape-ws’ were adapted from string-edit.el.
;;
;; string-edit
;;   SPDX-FileCopyrightText:  © 2013 Magnar Sveen
;;   Author:                  Magnar Sveen
;;   Homepage:                <https://github.com/magnars/string-edit.el>
;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;



;;; Code:
;;;; Libraries

(require 'pp)
(require 'lisp-mnt)  ; ‘lm-summary’, ‘lm-homepage’, ‘lm-version’, ‘lm-header’


;;;; Symbols from other packages

;; Silence "not known to be defined" compiler warnings
(declare-function exemplify-align-arrowheads
                  "ext:exemplify-align" (&optional spacing))
(declare-function h-h*-cm-str "ext:xht" (table))
(declare-function h-h*-pp-str "ext:xht" (table))
(declare-function h-type      "ext:xht" (obj))


;;;; Package metadata

(defvar exemplify-eval--name "Exemplify-Eval")

(defvar exemplify-eval--dot-el
  (format "%s.el" (file-name-sans-extension (eval-and-compile
                                              (or load-file-name
                                                  buffer-file-name)))))
(defvar exemplify-eval--readme-org
  (expand-file-name "README.org" (file-name-directory exemplify-eval--dot-el)))

(defvar exemplify-eval--summary  (lm-summary   exemplify-eval--dot-el))
(defvar exemplify-eval--homepage (lm-homepage  exemplify-eval--dot-el))
(defvar exemplify-eval--version  (lm-with-file exemplify-eval--dot-el
                                   (or (lm-header "package-version")
                                       (lm-version))))


;;;; Customizable variables

(defgroup exemplify-eval nil
  (format "%s." exemplify-eval--summary)
  :group 'convenience
  :link  '(emacs-library-link :tag "Lisp file" "exemplify-eval.el")
  :link  `(file-link :tag "README.org" ,exemplify-eval--readme-org)
  :link  `(url-link  :tag "Homepage"   ,exemplify-eval--homepage))

(defcustom exemplify-eval-use-xht t
  "Whether to use xht when evaluating hash tables.

If t, use xht's (h*…) format and H=> arrows.
If nil, use native #s(hash-table…) format and => arrows.

The following example shows what the evaluation inserted would look like
in Emacs 30 (where printed representation of native format is much
simplified) if this customizable variable is t or nil, respectively:

  (make-hash-table) H=> (h*)
  (make-hash-table)  => #s(hash-table)

If xht cannot be required, this variable will have no effect, and the
evaluation will fall back to using native format."
  :package-version '(exemplify-eval "0.2.0")
  :type 'boolean
  :local t)

(defcustom exemplify-eval-ex-ert-like (list "exemplify-ert")
  "Exemplify-ert–like top-level functions under which we can eval.

This is a list of strings. Each string represents a function name.

Whenever one of these names show up in the car of the top-level function
we're at, ‘exemplify-eval-arrowify-sexp’ refrains from going all the way
to the top: it looks for the beginning at one level below.

In practical terms, what this means is that you can evaluate things that
are wrapped in macros that evaluate to something else.

- With this, expressions wrapped in these macros evaluate normally, as
  if they were at top level.

- Without this, you wouldn't be able to evaluate them at all: running
  ‘exemplify-eval-arrowify-sexp’ anywhere inside it would eval that
  top-most expression.

The default value has only one item, ‘exemplify-ert’, which is an
example of such macros. If you use others of similar behavior, you can
add them to this list."
  :package-version '(exemplify-eval "0.5.0")
  :type '(repeat string)
  :local t)


;;;; Other variables
;;;;; Regular expressions

(defvar exemplify-eval--space-rx "[\s\t\r\n]*")
(defvar exemplify-eval--arrow-rx "\\([[:alnum:]]*=+>\\|!!>\\|~>\\)")
(defvar exemplify-eval--space-arrow-rx (concat exemplify-eval--space-rx
                                               exemplify-eval--arrow-rx))
(defvar exemplify-eval--at-comments-rx "[\s\t]*\\(;\\|#\\+\\|[\n\r]\\)"
  "Comments, boundaries of org src blocks, and empty lines.")


;;;; Functions
;;;;; Description macro

(defmacro exemplify-eval--describe (str)
  "Describe with string STR the contents under this heading.
Think of it as a docstring for the headings of your elisp files.
For the full docstring, look for ‘orgreadme-fy-describe’ in the
package ‘orgreadme-fy’."
  (declare (indent 0))
  (unless (stringp str)
    (user-error "‘exemplify-eval--describe’ must receive a string")))


;;;;; Arrowify or dearrowify

(exemplify-eval--describe
  "Commands to create or remove arrowified evaluations.

| Dispatcher | All creation and removal actions under one command |
| Arrowify   | Create Exemplify-ERT–like evaluations              |
| Dearrowify | Remove Exemplify-ERT–like evaluations              |")

;;;;;; Core
;;;;;;; Dispatcher

(exemplify-eval--describe
  "All actions can be accessed from here using numeric prefix keys.")

;;;###autoload
(defun exemplify-eval-do (&optional arg)
  "Run an exemplify-eval command.
Numeric prefix ARG selects the command.

ARG defaults to 1, and can be:
- 1: Run ‘exemplify-eval-arrowify-sexp’.
- 2: Run ‘exemplify-eval-arrowify-region’.
- 3: Run ‘exemplify-eval-arrowify-region-and-align’.
- 5: Run ‘exemplify-eval-dearrowify-sexp’.
- 6: Run ‘exemplify-eval-dearrowify-region’.
- Otherwise: choose from menu."
  (interactive "p")
  (pcase arg
    (1 (exemplify-eval-arrowify-sexp))
    (2 (exemplify-eval-arrowify-region))
    (3 (exemplify-eval-arrowify-region-and-align))
    (5 (exemplify-eval-dearrowify-sexp))
    (6 (exemplify-eval-dearrowify-region))
    (_ (exemplify-eval-do (exemplify-eval--choose)))))


;;;;;;; Arrowify

(exemplify-eval--describe
  "Commands to create arrowified evaluations.")

;;;###autoload
(defun exemplify-eval-arrowify-sexp ()
  "Insert evaluation of sexp, preceded by an appropriate arrow.
If there were previous results, replace them.

If the sexp evals to:

- error, print ‘!!>’ followed by the error type;

- a hash table, use the symbol ‘H=>’ instead, followed by a (h*…)
  representation — or (h-st*…) when the test used isn't \\='equal;

- anything else, use ‘=>’ followed by the regular evaluation, which
  gets quoted if it's either a symbol or a non-lambda cons.

If the sexp:

- spans a single line, then:
  - if compact results would fit this line, put them there
  - otherwise put the arrow at the start of the next line

- spans multiple lines, then put the arrow at the start of the next
  line, and
  - if compact results would fit this line, put them there
  - else pretty-print results, which can thereby span several lines

This command can be run from anywhere inside the sexp to be eval'd,
or from the end of the line where the sexp ends (even if that is
inside previous evaluation results)."
  (interactive)
  (barf-if-buffer-read-only)
  (save-excursion
    (let (1line?  ; is last sexp in a single line?
          fit1st? ; would the result fit that line?
          fit2nd? ; would the result fit the next line?
          break?  ; should we put the result in the next line?
          escnl?  ; if result is string, add escaped newline to start?
          read    ; eval of last sexp (or error type as string)
          xhtp    ; whether to use xht for hash table evaluations
          type    ; if error :err; elif xhtp, the ‘h-type’ of last sexp
          typof   ; ‘type-of’ read
          isstr?  ; is it a string?
          before  ; possible space before the arrow
          arrow   ; arrow as string
          after   ; possible space after the arrow, and maybe a [']
          arrstr) ; before + arrow + after
      ;; Delete arrow and results, if any
      (exemplify-eval--dearrowify-sexp-1)
      ;; Check what kind of thing the last sexp is
      (condition-case err
          (setq read (eval-last-sexp nil)
                xhtp (exemplify-eval--use-xht-p)
                type (when xhtp (h-type read)))
        (error (setq read (format "%s" (car err))
                     type :err)))
      ;; Select arrow and decide whether to put results in next line
      (setq arrow  (pcase type (:err "!!>") (:ht "H=>") (_ "=>"))
            typof  (type-of read)
            isstr? (eq typof 'string)
            1line? (exemplify-eval--last-sexp-in-single-line-p))
      (let* ((alen (length arrow))
             (slen (length (pcase type
                             (:err read)
                             (:ht  (h-h*-cm-str read))
                             (_    (exemplify-eval--s-esc
                                    (format "%s" read))))))
             (2len (+ alen 1 slen 2))
             (1len (+ 2len (- (point) (line-beginning-position)))))
        (setq fit1st? (<= 1len (window-width))
              fit2nd? (<= 2len (window-width))
              break?  (or  (not 1line?)  (not fit1st?))
              escnl?  (and isstr? break? (not fit2nd?))))
      ;; Insert sexp
      (save-excursion
        (pcase type
          (:err (insert read))
          (:ht  (insert (if (and break? (not fit2nd?))
                            (h-h*-pp-str read)
                          (h-h*-cm-str read))))
          (_    (cond (isstr?        (if escnl?
                                         (eval-last-sexp  'insert)
                                       (pp-eval-last-sexp 'insert)
                                       (exemplify-eval--chomp)))
                      ((not break?)  (eval-last-sexp
                                      (if (eq typof 'integer)
                                          'insert  ; just the integer
                                        0)))       ; do not truncate
                      (:otherwise    (pp-eval-last-sexp 'insert)
                                     (exemplify-eval--chomp))))))
      ;; Insert arrow string
      (setq before (if break?
                       "\n"
                     (and 1line?
                          (not (exemplify-eval--prev-str-p "\s"))
                          "\s"))
            after  (concat "\s" (pcase type
                                  (:err) (:ht) ;nil
                                  (_ (when (exemplify-eval--quotable-p read)
                                       "'"))))
            arrstr (concat before arrow after))
      (insert arrstr)
      (when escnl? (exemplify-eval--add-escaped-newline)))))

;;;###autoload
(defun exemplify-eval-arrowify-region ()
  "Run ‘exemplify-eval-arrowify-sexp’ on this region.
If no region is selected, act on the current paragraph.

Do it on every valid line. Some invalid lines that are skipped are
those that are commented, or empty, or representing ‘exemplify-ert’
sexps, or starting with an arrow."
  (interactive)
  (exemplify-eval--run-on-region #'exemplify-eval-arrowify-sexp))

;;;###autoload
(defun exemplify-eval-arrowify-region-and-align ()
  "Run ‘exemplify-eval-arrowify-region’, then align arrowheads.
To align arrowheads you need the package ‘exemplify-align’."
  (interactive)
  (exemplify-eval-arrowify-region)
  (if (require 'exemplify-align nil 'noerror)
      (exemplify-align-arrowheads 1)
    (error "To align arrowheads you need the package ‘exemplify-align’")))


;;;;;;; Dearrowify

(exemplify-eval--describe
  "Commands to remove arrowified evaluations.")

;;;###autoload
(defun exemplify-eval-dearrowify-sexp ()
  "Remove arrowified results and the whitespace before arrow.
Act on the sexp that ends on current line.

If arrowify results don't exist, do nothing."
  (interactive)
  (barf-if-buffer-read-only)
  (with-syntax-table emacs-lisp-mode-syntax-table
    (save-excursion
      (exemplify-eval--dearrowify-sexp-1)
      ;; This works fine in the absence of comments:
      ;;   (delete-trailing-whitespace (line-beginning-position)
      ;;                               (line-end-position))
      ;;
      ;; But when we have comments, we want to preserve the spacing before it.
      ;; With this, the relative position of a trailing comment is preserved
      ;; after alternately producing and removing evaluations.
      (let* ((nsp "[^\s\t]+")
             (pnt (point))
             (lbp (line-beginning-position))
             (beg (unless (looking-back nsp (1- pnt))
                    (save-match-data
                      (save-excursion
                        (1+ (re-search-backward nsp lbp t 1)))))))
        (when beg
          (delete-region beg pnt))))))

;;;###autoload
(defun exemplify-eval-dearrowify-region ()
  "Run ‘exemplify-eval-dearrowify-sexp’ on this region.
If no region is selected, act on the current paragraph.

Do it on every valid line. Some invalid lines that are skipped are
those that are commented, or empty, or representing ‘exemplify-ert’
sexps, or starting with an arrow."
  (interactive)
  (exemplify-eval--run-on-region #'exemplify-eval-dearrowify-sexp))


;;;;;; Helpers

(defun exemplify-eval--use-xht-p ()
  "Decide whether xht will be used for hash table evaluations."
  (and exemplify-eval-use-xht
       (require 'xht nil 'noerror)))

(defun exemplify-eval--choose ()
  "Show options to choose from."
  (let* ((str '("1. Arrowify sexp"
                "2. Arrowify region"
                "3. Arrowify region and align"
                "5. Dearrowify sexp"
                "6. Dearrowify region"
                "> "))
         (str (mapconcat #'identity str "\n"))
         (chr '(?1 ?2 ?3 ?5 ?6)))
    (read (string (read-char-choice str chr)))))

(defun exemplify-eval--dearrowify-sexp-1 ()
  "Delete results and arrow, if they exist.
Act on the sexp that ends on this line.
Helper for ‘exemplify-eval-arrowify-sexp’ and
‘exemplify-eval-dearrowify-sexp’."
  ;; Find the arrow, if any
  (exemplify-eval--goto-sexp-arrow-maybe)
  ;; If before an arrow, delete arrow and results
  (when (looking-at exemplify-eval--space-arrow-rx)
    (exemplify-eval--delete-sexp 2)))

(defun exemplify-eval--run-on-region (fun)
  "Run FUN on this region or paragraph.
Helper for ‘exemplify-eval-arrowify-region’ and
‘exemplify-eval-dearrowify-region’."
  (let ((num 0) beg end lnb lne)
    (save-excursion
      (if mark-active
          (setq beg (min (point) (mark))
                end (max (point) (mark)))
        (backward-paragraph) (setq beg (1+ (point)))
        (forward-paragraph)  (setq end (1- (point))))
      (setq lnb (line-number-at-pos beg)
            lne (line-number-at-pos end))
      (goto-char (point-min))
      ;; Backwards, because result could span to next lines
      (forward-line (1- lne))
      (while (>= (line-number-at-pos) lnb)
        ;; Invalid lines such as comments and exemplify-ert sexps are skipped.
        ;; Arrows are also skipped, because they must come from previous
        ;; line's evaluation.
        (unless (or (looking-at exemplify-eval--at-comments-rx)
                    (looking-at exemplify-eval--space-arrow-rx)
                    (exemplify-eval--looking-at-ex-ert-like-p))
          (funcall fun)
          (setq num (1+ num)))
        ;; Deal with bobp case: break loop after eval
        (if (> (line-number-at-pos) lnb)
            (forward-line -1)
          (setq lnb (1+ lnb)))))
    (message "%d sexp%s." num (if (= num 1) "" "s"))))


;;;;;; Strings

(defun exemplify-eval--s-esc (str)
  "Escape blanks in string STR."
  ;; Adapted from string-edit.el; was: se/string-at-point/escape
  (with-temp-buffer
    (insert str)
    (exemplify-eval--s-escape "\\")
    (exemplify-eval--s-escape-ws "n" "\n")
    (exemplify-eval--s-escape-ws "r" "\r")
    (exemplify-eval--s-escape-ws "t" "\t")
    (exemplify-eval--s-escape-ws "v" "\v")
    (exemplify-eval--s-escape "\"")
    (goto-char (point-min))    (insert "\"")
    (goto-char (point-max))    (insert "\"")
    (buffer-substring-no-properties (point-min) (point-max))))

(defun exemplify-eval--s-escape (quote)
  ;; Adapted from string-edit.el; was: se/escape
  "Escape quotes of type QUOTE in buffer."
  (goto-char (point-min))
  (while (search-forward quote nil t)
    (replace-match "")
    (insert "\\" quote)))

(defun exemplify-eval--s-escape-ws (signifier char)
  ;; Adapted from string-edit.el; was: se/escape-ws
  "Escape whitespace in buffer given SIGNIFIER and CHAR."
  (goto-char (point-min))
  (while (search-forward char nil t)
    (replace-match "")
    (insert "\\" signifier)))

(defun exemplify-eval--add-escaped-newline ()
  "If looking at a string, add escaped newline to its start."
  (when (looking-at "\"") (forward-char 1) (insert "\\\n")))


;;;;;; Movement

(defun exemplify-eval--goto-sexp-arrow-maybe ()
  "If there's an arrow after the sexp-to-be-eval'd, go there."
  (exemplify-eval--goto-after-sexp)
  (exemplify-eval--goto-arrow))

(defun exemplify-eval--goto-after-sexp ()
  "Go to the very end of the sexp we want to eval.
The sexp is the one that we're either inside, just before,
or anywhere in its last line."
  (goto-char (line-beginning-position))
  (let* ((inside (exemplify-eval--inside-ex-ert-like-p))
         (depth  (if inside 1 0)))
    (while (> (car (syntax-ppss)) depth)
      (up-list -1 t t))
    (forward-sexp)))

(defun exemplify-eval--goto-arrow ()
  "If arrow is in this line, go to its beginning."
  (let (arrw)
    (save-excursion
      (save-match-data
        (goto-char (line-end-position))
        (when (re-search-backward exemplify-eval--arrow-rx
                                  (line-beginning-position) t 1)
          (forward-char)
          (backward-sexp)
          (setq arrw (point)))))
    (when arrw (goto-char arrw))))

(defun exemplify-eval--goto-top-of-list (&optional backward)
  "Move forward to the top level, out of all parentheses.
When prefix BACKWARD is non-nil, move backward."
  (condition-case nil
      (while t
        (up-list (if backward -1 1) t t))
    (error nil)))


;;;;;; Deletion

(defun exemplify-eval--delete-sexp (&optional n)
  "Delete N sexps forward.
If N is nil, delete 1. If N is negative, delete backward."
  (delete-region (point) (save-excursion
                           (forward-sexp (or n 1))
                           (point))))

(defun exemplify-eval--chomp ()
  "Delete one newline before point, if present."
  (exemplify-eval--prev-str-delete-maybe "\n"))

(defun exemplify-eval--prev-str-delete-maybe (str)
  "If STR precedes point, delete it."
  (when (exemplify-eval--prev-str-p str)
    (delete-char (- (length str)))))


;;;;;; Predicates

(defun exemplify-eval--quotable-p (obj)
  "Whether OBJ is a quotable symbol or looking at quotable list."
  (or (exemplify-eval--quotable-symbol-p obj)
      (exemplify-eval--looking-at-quotable-list-p)))

(defun exemplify-eval--quotable-symbol-p (obj)
  "Whether OBJ is a quotable symbol."
  (and (eq (type-of obj) 'symbol)
       (not (keywordp obj))
       (not (booleanp obj))))

(defun exemplify-eval--looking-at-quotable-list-p ()
  "Whether looking at a quotable list."
  (and (looking-at "(")
       (not (looking-at "(lambda"))))

(defun exemplify-eval--prev-str-p (str)
  "Return t if STR precedes point."
  (looking-back str (- (point) (length str))))

(defun exemplify-eval--last-sexp-in-single-line-p ()
  "Return t if the last sexp begins and ends in the same line."
  (= (line-number-at-pos) (save-excursion
                            (backward-sexp)
                            (line-number-at-pos))))

(defun exemplify-eval--inside-ex-ert-like-p ()
  "Whether we're inside an ‘exemplify-ert’ sexp."
  (save-excursion
    (exemplify-eval--goto-top-of-list 'backward)
    (exemplify-eval--looking-at-ex-ert-like-p)))

(defun exemplify-eval--looking-at-ex-ert-like-p ()
  "Whether we're looking at an exemplify-ert–like sexp."
  (let* ((ex-str (rx-to-string `(| ,@exemplify-eval-ex-ert-like)))
         (ex-rx  (concat "[\s\t]*(" ex-str exemplify-eval--space-rx)))
    (looking-at ex-rx)))


;;;;; See README

(exemplify-eval--describe
  "Commands to open exemplify-eval's README.org.
Optionally, find things in it.")

;;;###autoload
(defun exemplify-eval-see-readme (&optional heading narrow)
  "Open exemplify-eval's README.org file.
Search for the file in exemplify-eval.el's directory.

If found, open it read-only.

If optional argument HEADING is passed, try to navigate to the
heading after opening it. HEADING should be a string.

If optional argument NARROW is non-nil, narrow to that heading.
This argument has no effect if HEADING is nil or not found."
  (interactive)
  (let ((readme exemplify-eval--readme-org))
    (if (file-exists-p readme)
        (let ((pr (make-progress-reporter
                   (format "Opening %s ... "
                           (abbreviate-file-name readme)))))
          (find-file-read-only readme)
          (when heading
            (exemplify-eval--goto-org-heading heading narrow))
          (progress-reporter-done pr))
      (message "Couldn't find %s's README.org" exemplify-eval--name))))

;;;###autoload
(defun exemplify-eval-see-news ()
  "See the News in exemplify-eval's README.org file."
  (interactive)
  (exemplify-eval-see-readme "News" 'narrow)
  (exemplify-eval--display-org-subtree))

(defun exemplify-eval--display-org-subtree ()
  "Selectively display org subtree."
  (let ((cmds '( outline-hide-subtree outline-show-children
                 outline-next-heading outline-show-branches)))
    (and (equal (mapcar #'fboundp cmds) '(t t t t))
         (mapc #'funcall cmds))))

(defun exemplify-eval--goto-org-heading (heading &optional narrow)
  "Navigate to org HEADING and optionally NARROW to it."
  (let* ((hrx (format "^[*]+ %s" heading))
         (pos (save-match-data
                (save-excursion
                  (save-restriction
                    (widen)  (goto-char (point-max))
                    (re-search-backward hrx nil t 1))))))
    (when pos
      (widen)  (goto-char pos)  (recenter-top-bottom 1)
      (and (fboundp 'org-narrow-to-subtree) narrow (org-narrow-to-subtree))
      (and (fboundp 'outline-show-subtree)         (outline-show-subtree))
      (and (fboundp 'org-flag-drawer) (save-excursion (forward-line 1)
                                                      (org-flag-drawer t))))))


;;;; Wrapping up

(provide 'exemplify-eval)

;; Local Variables:
;; coding:                     utf-8
;; indent-tabs-mode:           nil
;; sentence-end-double-space:  nil
;; outline-regexp:             ";;;;* "
;; End:

;;; exemplify-eval.el ends here
