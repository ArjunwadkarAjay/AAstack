# Level 1: inline docs in the 27 ast-grep languages

Level 1 is a doc comment on every exported symbol, written in the language's own convention so that IDEs, documentation generators and the code graph all pick it up. `aastack docs coverage` reports the share of exported symbols that have one.

## What to write

A doc comment is for the caller, not for the reader of the body.

1. **First sentence:** what the symbol does or is, in the present tense, from the caller's point of view. For example: "Returns the cart subtotal in cents." or "A product line in the cart." Do not restate the name ("Gets the subtotal" on `getSubtotal`) or the types the signature already shows.
2. **Then, only what applies:**
   - inputs: their units, ranges, defaults and whether they may be null or empty;
   - the result, and what it is when there is nothing to return;
   - errors and exceptions, and when they are raised;
   - side effects: I/O, mutation of arguments or shared state, locking, retries;
   - thread safety and re-entrancy;
   - cost, when it is not obvious (for example "O(n) over all orders");
   - a short example, when the call is easy to get wrong.
3. **Link to intent where it helps.** For example: "Implements CART-003 (reject lines with a quantity below one)." The id makes `grep CART-003` find the code, the requirement and the tests.

Do not:

- narrate the implementation;
- leave `TODO` in a doc comment;
- keep `@param` lines for parameters that no longer exist.

A wrong comment does more harm than a missing one. Macke & Doyle (NAACL Findings 2024) found that incorrect documentation hurt LLM code understanding far more than missing documentation did. When you change behaviour, change the comment in the same commit, or delete it.

## What the coverage counts

The graph (`aastack graph build`) records `exported` and `doc` on every symbol node. The language packs in `skills/aa-graph/packs/` find doc comments with ast-grep rules whose metadata has `aa: doc`. Each rule has a style.

| Style | Counts as documentation of a symbol when it ... |
| --- | --- |
| `doc` | is a block or run of doc comments that ends at most 3 lines above the symbol, with no other symbol between them. Attributes, annotations and decorators may sit between. |
| `line` | is a plain comment on the line just above the symbol, in languages whose convention is a plain comment, such as Go's `// Name ...`. |
| `docstring` | is a string that is the first statement inside the symbol's body, at most 3 lines below the definition (Python, Elixir `@doc`). |

The exact rules for each language live in its pack. If a pack has no doc rule, every symbol of that language reads as undocumented, so check `byLanguage` in `--format json` before you set `--min`.

By default only exported symbols count; `--all` counts every symbol and `--kinds class,function,method` narrows the kinds. Implicit nodes (types inferred from use) and external packages never count. `--min 80` makes CI fail below 80%. Track the trend instead of chasing 100%: generated or trivial code (getters, DTO fields) is better excluded with `--kinds` than padded with comments that restate the name.

## Conventions by language

Each example is the smallest comment the convention accepts. "Exported" means what each language means by public.

| # | Language | Convention | Exported means | Example |
| --- | --- | --- | --- | --- |
| 1 | TypeScript | TSDoc / JSDoc `/** ... */` | `export` | `/** Returns the subtotal in cents. @throws RangeError if a quantity is negative. */` |
| 2 | Tsx | TSDoc on components and props | `export` | `/** Cart summary; renders nothing for an empty cart. */ export function CartSummary(p: Props) {}` |
| 3 | JavaScript | JSDoc `/** ... */` with `@param {T} name` | `export`, `module.exports` | `/** @param {number} cents amount in cents @returns {string} "12.30 EUR" */` |
| 4 | Python | PEP 257 docstring, first statement | no leading `_`, or listed in `__all__` | `def subtotal(lines):\n    """Return the subtotal in cents."""` |
| 5 | Go | `// Name ...` line comment directly above (godoc) | capitalised name | `// Subtotal returns the cart subtotal in cents.` |
| 6 | Java | Javadoc `/** ... */` with `@param`, `@return`, `@throws` | `public` | `/** Returns the subtotal in cents. @throws IllegalStateException if the cart is closed */` |
| 7 | Kotlin | KDoc `/** ... */` with `@param`, `@return`, `@throws` | not `private` / `internal` | `/** Adds [line]; returns the new number of lines. */` |
| 8 | CSharp | XML doc `/// <summary>...</summary>` | `public` | `/// <summary>Adds a line.</summary>\n/// <exception cref="ArgumentException">qty &lt; 1</exception>` |
| 9 | Rust | `///` outer doc, `//!` for the module | `pub` | `/// Adds a line. # Panics\n/// If `qty` is zero.` |
| 10 | Ruby | YARD `#` comments above, `@param`, `@return` | public methods (the default) | `# Adds a line.\n# @param line [Line]\n# @return [Integer] the number of lines` |
| 11 | Php | PHPDoc `/** ... */` | `public` | `/** @param Line $line @return int number of lines @throws InvalidArgumentException */` |
| 12 | Swift | `///` Markdown with `- Parameter`, `- Returns`, `- Throws` | `public` / `open` | `/// Adds a line.\n/// - Returns: The number of lines.` |
| 13 | C | Doxygen `/** ... */` or `///` in the header | declared in a header, not `static` | `/** Adds a line. @return 0 on success, -EINVAL if qty < 1. */` |
| 14 | Cpp | Doxygen `/** ... */` or `///` | in a header, not in an anonymous namespace | `/// Adds a line; throws std::invalid_argument if qty < 1.` |
| 15 | Scala | Scaladoc `/** ... */` | not `private` / `protected` | `/** Adds a line. @return the number of lines */` |
| 16 | Lua | LDoc / LuaCATS `---` | in the returned module table | `--- Adds a line.\n-- @tparam Line line\n-- @treturn integer` |
| 17 | Elixir | `@moduledoc` and `@doc` heredocs | `def` (not `defp`) | `@doc """\nAdds a line. Returns {:ok, cart} or {:error, :qty}.\n"""` |
| 18 | Haskell | Haddock `-- \|` before, `-- ^` after | in the export list | `-- \| Adds a line; 'Left' when the quantity is below one.` |
| 19 | Bash | `#` comment block above the function, plus a usage header | functions meant to be sourced or called | `# cart_add LINE: append LINE to $CART_FILE; exit 2 if the quantity is below 1.` |
| 20 | Dart | `///` doc comments (dartdoc), `[name]` references | no leading `_` | `/// Adds [line] and returns the number of lines.` |
| 21 | Solidity | NatSpec `///` or `/** */` with `@notice`, `@dev`, `@param`, `@return` | `public` / `external` | `/// @notice Adds a line. @param qty units, must be > 0` |
| 22 | Nix | `/** ... */` RFC 145 doc comment above the attribute | attributes of the output set | `/** Builds the shop package. */\nshop = pkgs.callPackage ./shop.nix {};` |
| 23 | Hcl | `description` argument on `variable`, `output` and module inputs, plus `#` comments | `variable`, `output`, `module` | `variable "region" {\n  description = "AWS region of the shop stack"\n}` |
| 24 | Html | `<!-- ... -->` comment above a template, component or custom element | templates and components reused elsewhere | `<!-- Cart summary: expects data-cart-id; emits cart:changed. -->` |
| 25 | Css | `/** ... */` above a block (KSS / SassDoc style) | classes and custom properties used outside the file | `/** .cart-line: one row of the cart; modifiers --error, --muted. */` |
| 26 | Json | no comments: JSON Schema `description` / `title`, or a sibling README | schema properties | `"qty": { "type": "integer", "minimum": 1, "description": "Units of the product" }` |
| 27 | Yaml | `#` comment above a key; `description:` fields where the schema has them (OpenAPI, GitHub Actions inputs) | top-level keys, inputs and outputs | `# Number of replicas of the cart service; 2 or more in production.\nreplicas: 3` |

## Where level 1 stops

Level 1 explains a symbol. It does not explain why a module exists or what the business needs. That belongs in level 2:

- the words go in `docs/terms.md`;
- behaviour goes in `docs/ears/<domain>.md` and `docs/app-flows/<domain>.md`;
- structure goes in the C4 pages and `architecture.md`.

Link the two levels with ids and code citations, and do not copy text between them.
