# Standards catalog

One line per library rule: `id` (language, severity) — the standard. Rules that share an
`aa_standard` key are the per-language variants of one standard. Copy packs into a repository with
`aastack sg init --with PACK[,PACK]` (`--list` shows them); regenerate a repository's own list with
`aastack sg standards`.

## hygiene

completeness and clean-up (placeholder comments, console/debugger leftovers, empty catch blocks, long parameter lists)

- `max-params-cs` (CSharp, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-java` (Java, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-js` (JavaScript, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-kt` (Kotlin, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-php` (Php, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-py` (Python, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-rs` (Rust, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-ts` (TypeScript, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `max-params-tsx` (Tsx, warning) — Functions take at most 5 parameters; more parameters are grouped into an options object or struct.
- `no-console-log-js` (JavaScript, warning) — Application code does not call console.log, console.debug, console.info, console.trace, console.dir or console.table; it logs through the project logger.
- `no-console-log-ts` (TypeScript, warning) — Application code does not call console.log, console.debug, console.info, console.trace, console.dir or console.table; it logs through the project logger.
- `no-console-log-tsx` (Tsx, warning) — Application code does not call console.log, console.debug, console.info, console.trace, console.dir or console.table; it logs through the project logger.
- `no-debugger-js` (JavaScript, error) — Committed code contains no debugger statements or breakpoints.
- `no-debugger-py` (Python, error) — Committed code contains no debugger statements or breakpoints.
- `no-debugger-rb` (Ruby, error) — Committed code contains no debugger statements or breakpoints.
- `no-debugger-ts` (TypeScript, error) — Committed code contains no debugger statements or breakpoints.
- `no-debugger-tsx` (Tsx, error) — Committed code contains no debugger statements or breakpoints.
- `no-empty-catch-cs` (CSharp, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-go` (Go, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-java` (Java, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-js` (JavaScript, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-kt` (Kotlin, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-php` (Php, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-py` (Python, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-ts` (TypeScript, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-empty-catch-tsx` (Tsx, error) — Errors are never silently swallowed: a catch block handles, rethrows or logs the error, or holds a comment that says why it is ignored.
- `no-placeholder-comment-cs` (CSharp, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-go` (Go, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-java` (Java, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-js` (JavaScript, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-kt` (Kotlin, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-php` (Php, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-py` (Python, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-rb` (Ruby, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-rs` (Rust, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-swift` (Swift, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-ts` (TypeScript, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".
- `no-placeholder-comment-tsx` (Tsx, error) — Code is complete: it has no placeholder comments such as "// ... rest of code", "TODO: implement" or "implementation goes here".

## security

eval, hardcoded secrets, SQL built from strings

- `no-eval-js` (JavaScript, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-eval-php` (Php, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-eval-py` (Python, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-eval-rb` (Ruby, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-eval-ts` (TypeScript, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-eval-tsx` (Tsx, error) — Code never executes strings as code (eval, exec, new Function, string timers, create_function).
- `no-hardcoded-secret-go` (Go, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-java` (Java, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-js` (JavaScript, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-php` (Php, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-py` (Python, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-rb` (Ruby, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-ts` (TypeScript, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-hardcoded-secret-tsx` (Tsx, error) — Source code contains no credentials: passwords, tokens and API keys come from the environment or a secret manager.
- `no-sql-string-concat-go` (Go, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-java` (Java, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-js` (JavaScript, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-php` (Php, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-py` (Python, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-ts` (TypeScript, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.
- `no-sql-string-concat-tsx` (Tsx, error) — SQL statements never include values by string concatenation or interpolation; values are passed as bound parameters.

## testing

focused and skipped tests

- `no-focused-test-js` (JavaScript, error) — Committed tests are never focused with .only, fit or fdescribe.
- `no-focused-test-ts` (TypeScript, error) — Committed tests are never focused with .only, fit or fdescribe.
- `no-focused-test-tsx` (Tsx, error) — Committed tests are never focused with .only, fit or fdescribe.
- `no-skipped-test-go` (Go, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.
- `no-skipped-test-java` (Java, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.
- `no-skipped-test-js` (JavaScript, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.
- `no-skipped-test-py` (Python, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.
- `no-skipped-test-ts` (TypeScript, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.
- `no-skipped-test-tsx` (Tsx, warning) — Committed tests are not skipped; a test that cannot pass is fixed, deleted or tracked in an issue.

## architecture

deep relative imports and a layer-boundary template (src/domain must not import infra/ui)

- `layer-domain-imports-js` (JavaScript, error) — Code under src/domain does not import from src/infra or src/ui; dependencies point inwards.
- `layer-domain-imports-py` (Python, error) — Code under src/domain does not import from src/infra or src/ui; dependencies point inwards.
- `layer-domain-imports-ts` (TypeScript, error) — Code under src/domain does not import from src/infra or src/ui; dependencies point inwards.
- `layer-domain-imports-tsx` (Tsx, error) — Code under src/domain does not import from src/infra or src/ui; dependencies point inwards.
- `no-deep-relative-import-js` (JavaScript, warning) — Imports do not climb three or more directories (../../../); distant modules are imported through a path alias or package name.
- `no-deep-relative-import-ts` (TypeScript, warning) — Imports do not climb three or more directories (../../../); distant modules are imported through a path alias or package name.
- `no-deep-relative-import-tsx` (Tsx, warning) — Imports do not climb three or more directories (../../../); distant modules are imported through a path alias or package name.

## python

bare except, mutable default arguments

- `no-bare-except-py` (Python, error) — Python code never uses a bare `except:`; it names the exceptions it handles.
- `no-mutable-default-arg-py` (Python, error) — Function defaults are immutable; lists, dicts and sets are created inside the function.

## typescript

explicit any, @ts-ignore

- `no-explicit-any-ts` (TypeScript, error) — TypeScript code does not use the any type; it uses unknown, precise types or generics.
- `no-explicit-any-tsx` (Tsx, error) — TypeScript code does not use the any type; it uses unknown, precise types or generics.
- `no-ts-ignore-ts` (TypeScript, error) — Type errors are fixed, not suppressed; @ts-ignore and @ts-nocheck are not used.
- `no-ts-ignore-tsx` (Tsx, error) — Type errors are fixed, not suppressed; @ts-ignore and @ts-nocheck are not used.

## rust

unwrap() in library code

- `no-unwrap-in-lib-rs` (Rust, warning) — Library code returns errors instead of panicking; unwrap() is only used in tests, examples and binaries.
