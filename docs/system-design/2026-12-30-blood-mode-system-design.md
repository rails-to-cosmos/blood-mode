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
| Ask for a name defined in another file | The local backend reports no definition. |

The initial Xref backend finds declarations by name in the current buffer.
Multiple matches remain visible so the user can choose by location. Xref
selects one backend before looking up the name. A language server or
another backend takes precedence when it registers ahead of the local
backend. Blood overload and scope resolution require compiler information.
The mode uses built-in Emacs facilities and runs in Emacs without launching the compiler
or installing a grammar. A later addition could offer opt-in cross-file
search through `project.el`, with definitions distinguished from textual
matches. Compiler-backed resolution is a separate extension.

## Implementation and verification

The package applies Font Lock in Emacs's requested regions and defers the
declaration scan until a navigation command needs it. The tests exercise
syntax, delimiter edits, incomplete buffers and navigation against small
fixtures. The [timings](../perf/local.org) for the compiler entry point
show 60.432 ms to highlight the whole file and 20.186 ms to find
`main` for the first time. Cached lookups took 74.38 µs.
[Implementation](../../blood-mode.el) · [ERT tests](../../test/blood-mode-test.el) ·
[Release plan](../roadmap.org)
