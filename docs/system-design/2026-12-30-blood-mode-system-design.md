# Editing and navigating Blood in Emacs

## First release

Open `corpus/transaction/transaction.blood` from the Blood checkout in
Emacs 29.1 or later. Once the package is installed, the `.blood` extension
selects `blood-mode`. The words `effect`, `linear` and `fn` appear as
keywords. The type `i32`, the declaration name `transfer`, and the strings in
`main` use the corresponding standard Emacs faces. The `///` comments above
the transaction functions use the documentation face.
[Transaction example](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/corpus/transaction/transaction.blood)

Use Imenu to jump to `transfer`, `DB`, or `TestDB`. The operations named
`query_balance` appear under their respective owners, `DB` and `TestDB`.
Within `transfer`, use `C-M-a` and `C-M-e` to move to its start and just
past its closing brace, following Emacs's normal line motion. With
Which Function mode enabled, the mode line shows the enclosing
declaration. At a call to `transfer` in `main`, use `M-.` to jump to
the function definition and `M-,` to return. At the `query_balance`
call in `transfer`, Xref offers two locations. Line 19 declares the
operation in `DB` and line 97 defines it in `TestDB`.

## How Emacs finds syntax and definitions

The package derives from `prog-mode` and registers its autoload and file
association. The syntax table describes ordinary strings, nested block
comments, line comments and balanced delimiters. Buffer-local syntax
properties distinguish raw strings and character literals from identifiers
and lifetimes. For example, the inner quotes in `r#"say "hello""#` stay
inside the string, while `'scope:` introduces a label. A raw identifier
such as `r#fn` stays one token for highlighting and navigation. The
self-hosted lexer accepts any number of hashes before a raw string's
opening quote. A closing quote ends the string when followed by that
many hashes. Font Lock uses the syntax state to keep code faces out of
comments and literals. Contextual words get keyword faces in recognizable
forms such as a handler declaration or a bare `resume(...)` call.
[Blood grammar](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/docs/spec/GRAMMAR.md)
[Self-hosted lexer](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/src/selfhost/lexer.blood#L756-L786)

A declaration scan reads the live buffer and uses that same syntax state
to skip comments and literals. It records names, kinds, source positions
and known extents. It recognizes function signatures with effect rows such
as `/ {DB, Abort}` and declarations inside traits and implementations,
along with operations inside effects and handlers. The resulting index
gives operations and methods qualified names and feeds Imenu, definition motion, Which Function and the local Xref backend.
A buffer-local cache lets those commands share one scan per text revision.
The first navigation command after an edit rebuilds the index from the
buffer, including unsaved edits. Imenu and Xref can navigate across the
whole buffer. Definition motion respects narrowing. Saving remains an
ordinary Emacs action.

An edit invalidates cached syntax from the start of the affected line.
The next syntax query sees changes to earlier parts of a token on that
line, even before Emacs repaints the buffer.

## While editing

| Change | What you see |
|---|---|
| Add a comment containing `fn transfer() {}` | The comment gets a comment face and contributes no definition. |
| Rename `transfer` and its calls without saving | The next lookup follows the new name and position. |
| Add another `transfer` with a different signature | Imenu retains both entries, and Xref can show both definition locations. |
| Leave the closing brace off a function under edit | The declaration name remains available if the header can be recognized. End-of-definition motion needs a complete extent. |
| Delete the closing quote from `'a'` | The remaining `'a` is read as a lifetime, even if you immediately ask Emacs about the earlier `a`. Restoring the quote makes it a character literal again. |
| Close a previously unfinished comment or raw string | The syntax state updates and definitions beyond the closing delimiter become eligible for indexing again. |
| Ask for a name defined in another file | The local backend reports no definition. Use the project command to search siblings. |

The initial Xref backend finds declarations by name in the current buffer.
Multiple matches remain visible so the user can choose by location. Xref
selects one backend before looking up the name. A language server or
another backend takes precedence when it registers ahead of the local
backend. Blood overload and scope resolution require compiler information.
The mode uses built-in Emacs facilities and runs in Emacs without launching
the compiler or installing a grammar. Compiler-backed resolution is a
separate extension.

## Find definitions across a local project

Open `corpus/identity/main.blood` in the Blood project. Put point on
`factorial` in `factorial(5)` on line 27 and invoke
`M-x blood-find-project-definitions`. The prompt defaults to
`factorial`. Xref offers the definition in `corpus/identity/mathlib.blood`
on line 3 along with any other matching declarations in the project.
Choose a result, then use `M-,` to return to the call.
[Call](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/corpus/identity/main.blood#L27)
· [Definition](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/corpus/identity/mathlib.blood#L3)

The command asks `project.el` for the local project and its files.
It searches `.blood` files within the project root and includes the
originating file if it is inside that root. For a visited file,
unsaved text is authoritative. For an unopened file, a temporary
buffer reads the file without entering a major mode or applying file-local
settings. The search checks for the exact identifier text before parsing
each candidate with the same declaration scanner as local Xref.
It releases the temporary buffers during the search, including on
`C-g`. Selecting a disk result then visits that file through standard Xref.

Xref uses the project backend for this command and its result buffer.
Refresh the results with `g` to search the project again, including
further unsaved changes. Regular `M-.` still selects the buffer's usual
backend. The project command has no persistent index, and each search
reads the candidate files afresh.

| What changes | What you see |
|---|---|
| An unsaved edit renames `factorial` in `mathlib.blood` | Refresh uses the current buffer text. The old name no longer matches that declaration. |
| An overload or separate declaration uses the same name | Xref lists both locations. The search uses declaration names and leaves dispatch and import resolution to you. |
| The project lists a missing or unreadable file | A live visiting buffer can still supply its source text. Without one, the file is skipped and other results remain available. |
| A symbolic link points outside the root or forms a cycle | The search skips it. Multiple in-root paths to one file contribute one set of results. |
| Emacs finds no local project or the prompt receives an invalid name | The command reports an error. Start from a local project and enter one identifier, including a raw identifier if needed. |
| No declarations match | Xref reports that it found no definitions. |

## Implementation and verification

The package applies Font Lock in Emacs's requested regions and defers the
declaration scan until a navigation command needs it. The tests exercise
syntax, delimiter edits, incomplete buffers and navigation against small
fixtures. The 0.1.0 [timings](../perf/local.org) for the compiler entry point
show 60.432 ms to highlight the whole file and 20.186 ms to find
`main` for the first time. Cached lookups took 74.38 µs.
The [project measurements](../perf/project.org) compare 0.1.1 and 0.2.0
and report the cost of collecting results across files.

[Implementation](../../blood-mode.el) · [ERT tests](../../test/blood-mode-test.el) ·
[Release plan](../roadmap.org)
