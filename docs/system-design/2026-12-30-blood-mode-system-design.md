# Editing and navigating Blood in Emacs

## Proposed first release

Open `corpus/transaction/transaction.blood` from the Blood checkout in
Emacs 29.1 or later. Once the package is installed, the `.blood` extension
selects `blood-mode`. The words `effect`, `linear` and `fn` appear as
keywords. The type `i32`, the declaration name `transfer`, and the strings in
`main` use the corresponding standard Emacs faces. The `///` comments above
the transaction functions use the documentation face.
[Transaction example](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/corpus/transaction/transaction.blood)

Use Imenu to jump to `transfer`, `DB`, or `TestDB`. The operations named
`query_balance` appear under their respective owners, `DB` and `TestDB`.
Within `transfer`, use `C-M-a` and `C-M-e` to move to its start and end.
With Which Function mode enabled, the mode line shows the enclosing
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
comments and literals.
[Blood grammar](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/docs/spec/GRAMMAR.md)
[Self-hosted lexer](https://github.com/jkindrix/blood/blob/3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2/src/selfhost/lexer.blood#L756-L786)

A declaration scan reads the live buffer and uses that same syntax state
to skip comments and literals. It records names, kinds, source positions
and known extents. It recognizes function signatures with effect rows such
as `/ {DB, Abort}` and declarations inside traits and implementations,
along with operations inside effects and handlers. The resulting index
feeds Imenu, definition motion, Which Function and the local Xref backend.
A buffer-local cache lets those commands share one scan per text revision.
The first navigation command after an edit rebuilds the index from the
buffer, including unsaved edits. Saving remains an ordinary Emacs action.

## While editing

| Change | What you see |
|---|---|
| Add a comment containing `fn transfer() {}` | The comment gets a comment face and contributes no definition. |
| Rename `transfer` and its calls without saving | The next lookup follows the new name and position. |
| Add another `transfer` with a different signature | Imenu retains both entries, and Xref can show both definition locations. |
| Leave the closing brace off a function under edit | The declaration name remains available if the header can be recognized. End-of-definition motion needs a complete extent. |
| Close a previously unfinished comment or raw string | The syntax state updates and definitions beyond the closing delimiter become eligible for indexing again. |
| Ask for a name defined in another file | The local backend reports no definition. |

The initial Xref backend finds declarations by name in the current buffer.
Multiple matches remain visible so the user can choose by location. Xref
selects one backend before looking up the name. A language server or
another backend takes precedence when it registers ahead of the local
backend. Blood overload and scope resolution require compiler information. The mode uses
built-in Emacs facilities and runs in Emacs without launching the compiler
or installing a grammar. A later addition could offer opt-in cross-file
search through `project.el`, with definitions distinguished from textual
matches. Compiler-backed resolution is a separate extension.

## Verification to run during implementation

Use small synthetic fixtures for comments, incomplete edits, delimiter
ambiguities and repeated names. Verify the worked example against the
pinned source. Measure first highlighting and indexing separately from
cached navigation on `transaction.blood` and the larger
`src/selfhost/main.blood`. Keep fontification tied to Emacs's requested
regions and defer the declaration scan until a navigation command needs it.
The new mode has no earlier implementation for timing comparisons.
