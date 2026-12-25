# Language coverage

One ast-grep rule pack per language in `packs/`, checked by a small fixture project in
`tests/fixtures/<lang>/` whose `expect.txt` lists the nodes and edges the graph must (and must not)
contain. Run `tests/run-fixtures.sh [lang…]`; a build warning counts as a failure.

Every language ast-grep 0.51 ships a grammar for is covered except Json and Yaml, which hold data,
not code (their manifests are read by `scripts/manifests.sh`). Tsx and JavaScript share the
TypeScript pack (`# aa-also:` line).

Edge confidence tells how a reference was resolved; see `graph-format.md`. The `unique` and
`ambiguous` levels are name-based guesses: filter them out (`graph-check --confidence`, the viewer's
confidence filter) where precision matters.

| Language | Pack | Rules | Fixture | Known gaps |
|---|---|---:|---|---:|
| Bash | `packs/bash.yml` | 6 | 24 checks | 0 |
| C | `packs/c.yml` | 17 | 35 checks | 0 |
| C++ | `packs/cpp.yml` | 27 | 26 checks | 1 |
| C# | `packs/csharp.yml` | 27 | 56 checks | 0 |
| CSS | `packs/css.yml` | 2 | no fixture | 0 |
| Dart | `packs/dart.yml` | 26 | 55 checks | 1 |
| Elixir | `packs/elixir.yml` | 8 | 32 checks | 2 |
| Go | `packs/go.yml` | 19 | 61 checks | 0 |
| Haskell | `packs/haskell.yml` | 15 | 32 checks | 1 |
| HCL (Terraform) | `packs/hcl.yml` | 7 | 21 checks | 0 |
| HTML | `packs/html.yml` | 2 | 21 checks | 1 |
| Java | `packs/java.yml` | 24 | 56 checks | 1 |
| Kotlin | `packs/kotlin.yml` | 20 | 62 checks | 0 |
| Lua | `packs/lua.yml` | 10 | 27 checks | 1 |
| Nix | `packs/nix.yml` | 5 | no fixture | 0 |
| PHP | `packs/php.yml` | 24 | 51 checks | 2 |
| Python | `packs/python.yml` | 22 | 64 checks | 2 |
| Ruby | `packs/ruby.yml` | 16 | 46 checks | 1 |
| Rust | `packs/rust.yml` | 31 | 56 checks | 0 |
| Scala | `packs/scala.yml` | 21 | 57 checks | 2 |
| Solidity | `packs/solidity.yml` | 23 | 38 checks | 2 |
| Swift | `packs/swift.yml` | 21 | 51 checks | 1 |
| TypeScript / TSX / JavaScript | `packs/typescript.yml` | 41 | 61 checks | 0 |

Manifests read for packages and `depends_on` edges: package.json, composer.json, go.mod, Cargo.toml,
pyproject.toml, requirements*.txt, pom.xml, build.gradle(.kts), build.sbt, *.csproj/*.fsproj/*.vbproj,
Gemfile, mix.exs, Package.swift, pubspec.yaml and *.cabal.

## Per language

What each pack extracts, from the pack's header comment, and the gaps its fixture records as
`# KNOWN GAP` (commented-out assertions that would fail today).

### Bash

Format and metadata: see typescript.yml. Calls are commands whose name is a function defined in the repo.

No known gaps in the fixture.

### C

Header prototypes and `extern` declarations are not nodes; calls resolve to definitions.

No known gaps in the fixture.

### C++

Out-of-class definitions `T::m` become methods of T via $RECV; namespaces are not nodes
(members of a namespace stay top-level in their file).

**Known gaps**

- access sections (private:) are not applied, so Circle.r_ reads as exported.

### C#

- Namespaces are `ns` facts, not definitions: `using Shop.Models;` resolves to the directory of the
files that declare that namespace, and `using M = Shop.Models.Money;` to the file that declares Money.
- Records are classes (`record struct` is a struct), delegates are types, properties and events are
fields, constructors are methods named after their class, `const` and `static readonly` fields are
constants. Exported means `public` (or a member of an interface).
- Calls on `this.` / `base.` are plain calls, so they resolve to members of the enclosing class.

No known gaps in the fixture.

### CSS

@import targets are imports; custom properties declared in :root are constants.
Note: graph-build.sh does not scan Css files yet (see the source filter after lang.tsv).

No known gaps in the fixture.

### Dart

- Mixins are traits; named extensions are extension nodes (their `on` type is an `extends` base);
methods of unnamed extensions carry $RECV = the extended type.
- Constructors are methods: `Cart(..)` is Cart.Cart, `Cart.empty()` is Cart.empty. Getters and setters
are methods. `const` / `final` / `static final` declarations are constants, other fields fields.
- Names starting with `_` are library-private (not exported). `this.x()` is a plain call.

**Known gaps**

- inherited members are not looked up, so `log(..)` in Cart (from the Logging mixin) and `price()` in the CartTotals extension (a member of Cart) are unresolved.

### Elixir

defmodule -> module (nested modules nest), def/defp/defmacro -> function (exported unless defp),
module attributes -> constant, alias/import/require/use -> import by module name.

**Known gaps**

- calls to functions brought in by `import M` (with_tax) and alias-qualified calls resolve by unique name, not through the import: module members are not top-level names of their file.
- defstruct fields are not nodes (keyword names carry a trailing colon).

### Go

- `type X struct{}` is a struct, `type X interface{}` an interface, any other `type X ...` or
`type X = Y` a type. Struct fields (one fact per name) are fields; interface methods are methods.
- Methods carry their receiver type in $RECV, so graph.jq attaches them to that type even when it is
declared in another file of the package. Receiver pointers and type parameters are stripped.
- Embedded struct fields and embedded interfaces are `extends` bases (method promotion).
- Package-level `const` names are constants, `var` names variables; inside functions they are locals.
- Imports: `import "a/b"` (local name = last path segment, resolved by graph.jq) and `import x "a/b"`.
- Composite literals `T{...}` / `pkg.T{...}` are instantiations. Doc comments are the `//` lines
directly above a declaration (style line).

No known gaps in the fixture.

### Haskell

data/newtype/type -> type, constructors -> function, record fields -> field (all top-level, as in
Haskell), type classes -> interface with their signatures as methods, instances -> implements.
Functions are their equations (top-level signatures are not nodes, so the node spans the code);
the equations of one function share a node (deduplicated by id).

**Known gaps**

- a function's node spans its first equation only; calls in later equations go to the file.

### HCL (Terraform)

resource/data blocks -> type named by their label (aws_s3_bucket "logs" -> logs); variable/output/module/locals entries -> defs;
module sources are imports (local paths resolve; registry sources stay external).
Note: graph-build.sh does not scan Hcl files yet (see the source filter after lang.tsv).

No known gaps in the fixture.

### HTML

Pages link to the scripts, styles, images, frames and pages they load (src / href) as imports.
Inline <script> and <style> code is not analysed.

**Known gaps**

- inline <script> and <style> code and DOM ids/classes are not analysed.

### Java

- Types: class, interface (and @interface), enum, record. Constructors and methods are methods;
enum constants and `static final` / interface fields are constants; other fields are fields;
record components are fields.
- Field facts match the whole declaration so the signature keeps its modifiers (visibility);
with `int a, b;` only the first name is recorded.
- Imports: `import a.b.C;` ($SRC a.b.C, $NAME C), `import static a.b.C.m;` ($NAME m) and
`import a.b.*;` (form wildcard). graph.jq maps unresolved packages to a declared Maven/Gradle
dependency when the package matches its coordinates (pkg:maven purl).
- Bases: `extends` superclass, `implements` interfaces, interface `extends` lists.
- Javadoc `/** ... */` comments document the declaration that follows them.

**Known gaps**

- calls through a static import (round) are not resolved

### Kotlin

The Kotlin grammar has almost no field names, so rules select children by kind and position.
- `class` / `data class` / `sealed class` are classes, `interface` interfaces, `enum class` enums
(entries are constants), `object` objects, `typealias` types. Companion objects are not nodes:
their members belong to the class (as `Cart.create()` reads in Kotlin).
- Properties: in a class body or a `val`/`var` constructor parameter -> field; `const val` -> constant;
top-level `val` -> constant, top-level `var` -> variable. Locals inside functions are not recorded.
- Imports: `import a.b.C` ($SRC a.b.C, $NAME C), `import a.b.C as D`, `import a.b.*` (form wildcard).
Top-level functions are found in any file of the imported package directory.
- Supertypes (`: Base(), Sizer`) are `extends`; graph.jq turns those naming an interface into implements.
- Calls: `f()`, `x.f()`; constructor calls look like calls and become instantiations in graph.jq.
- KDoc `/** ... */` documents the declaration that follows it.

No known gaps in the fixture.

### Lua

`function M.f` / `function M:f` are methods of the module table M. An empty `local M = {}` is not a
variable node, so M becomes an implicit type that holds its functions.

**Known gaps**

- members of a required module table (util.trim, Cart.new) are not found through the import, because lookup_in_target searches only top-level names of the target file.

### Nix

let/attrset bindings -> variable (function when bound to a lambda); `import ./x.nix` and
callPackage ./x.nix -> imports; applications of a bound name -> calls.
Note: graph-build.sh does not scan Nix files yet (see the source filter after lang.tsv).

No known gaps in the fixture.

### PHP

- `use A\B\C;` imports C from namespace A\B (resolved by path suffix: PSR-4 puts it in .../B/C.php);
group uses carry the group prefix in $SRC (form group); `use function` / `use const` resolve to the
directory of the namespace (form function). require / include are file imports (form module).
- Trait `use` inside a class body is an `implements` base. Constants come from `const` and define().
- Constructor property promotion (`__construct(private Money $price)`) is not extracted.

**Known gaps**

- classes of the same namespace need no `use`; `new Money(0)` in Cart is `unique` (Php is not in the same-directory `scoped` list of resolve_ref).
- promoted constructor properties (`__construct(private Money $price)`) are not fields.

### Python

- Classes: `class X(Enum)` is an enum (its members are constants), `class X(Protocol)` an interface.
- Fields are class-level attributes (annotated or assigned, dataclass fields included). Attributes
only assigned through `self.x = ...` inside methods are not recorded (they would nest in the method).
- Module-level assignments: UPPER_CASE names are constants, the others variables; `x = lambda ...`
is a function; `type X = ...` and `X: TypeAlias = ...` are types.
- Imports: `import a.b` (form module, local name a.b), `import a.b as c`, `from m import x [as y]`,
`from m import *` (form module). Relative modules keep their dots in $SRC.
- Docstrings are the first string statement of a class or function body (style docstring).

**Known gaps**

- attributes assigned only via self.x in methods are not fields
- calls to a nested function from its enclosing function are not resolved (generic resolve_ref)

### Ruby

- A module is a node only when it holds no class or module: namespace modules (`module Shop`) are
left out, so the classes inside them stay top-level names that requires can resolve.
- `def` inside a class or module is a method, at top level a function; `private def x` is not exported.
- include / extend / prepend are `implements` bases; `X.new` instantiates X.
- Comments directly above a definition are its docs (YARD style).
- attr_reader / attr_accessor fields use a transform (the symbol without its colon), which the
graph builder does not read yet, so they produce nothing for now.

**Known gaps**

- `private` on its own line (section form) is not seen; only `private def x` is.

### Rust

- `impl` blocks are not nodes: their functions are methods with $RECV set to the implemented type, so
graph.jq attaches them to that struct / enum / trait, in this file or another one.
`impl Trait for Type` is an `implements` base of Type; supertraits are `extends`.
- Trait items are containers: their functions (with or without a default body) are methods.
- `use a::b::C` facts carry the path in $SRC and the last segment in $NAME (form named); items of
`use a::b::{C, D as E}` carry the list path in $SRC. `mod x;` is an import with form mod.
- Calls inside macro arguments are not parsed by the grammar, so they are not seen.

No known gaps in the fixture.

### Scala

- class / case class -> class, trait -> interface, object -> object, enum (Scala 3) -> enum,
`type X = ...` -> type, def -> function (a method when inside a type).
- val/var in a class, trait or object body -> field; top-level val -> constant, var -> variable;
`val`/`var` constructor parameters and all case-class parameters -> field.
- Imports: the grammar has no node for the dotted path, so $SRC is the whole declaration
(graph.jq strips `import `): `import a.b.C`, `import a.b.{C, D => E}` (one fact per selector),
`import a.b._` / `import a.b.*` (form wildcard).
- `extends A with B` -> extends; graph.jq turns bases naming a trait into implements.
- Calls: `f(x)`, `x.f(y)`; `new C(..)` instantiates; `C(..)` of a case class becomes an instantiation in graph.jq.
Parameterless calls (`xs.size`) look like field reads and are not recorded.
- Scaladoc `/** ... */` documents the declaration that follows it.

**Known gaps**

- a class and its companion object share one node id; the object's private call is not resolved
- parameterless calls (`size`, `xs.length`) read like field accesses and are not recorded

### Solidity

contract/interface/library are class-like; functions, modifiers and events are their members;
state variables are fields (constants when `constant` or `immutable`).

**Known gaps**

- graph.jq turns extends->implements only for class/struct/record/object/impl, not contract.
- `mapping(a => b) private x` reads as exported: the signature is cut at "=>".

### Swift

- `class_declaration` covers class, struct, enum, actor and extension; the keyword decides the kind
(actor is a class). Extensions are not nodes: their methods carry $RECV = the extended type, so
graph.jq attaches them to it, and their conformances are bases of that type.
- Properties are fields inside types; at file level `let` is a constant and `var` a variable.
Computed properties inside extensions are left out (they have no owner node here).
- `init` is a method named init. Constructor calls look like plain calls (`Money(cents: 1)`), and
graph.jq turns calls to a type into `instantiates`.

**Known gaps**

- computed properties declared in extensions (Cart.description) are not extracted.

### TypeScript / TSX / JavaScript

aa-also: Tsx JavaScript
Every document is a plain ast-grep rule. `metadata` says what a match adds to the graph:
aa: def     a definition      (kind: class|interface|enum|type|function|method|field|variable|constant)
aa: ref     a reference       (rel: calls|instantiates|renders)
aa: import  an import         ($SRC source, $NAME imported name, $ALIAS local name)
aa: base    a base type       (rel: extends|implements, $NAME base name)
aa: export  an exported name  ($NAME)
aa: doc     a doc comment     (style: doc|line)
Captures: $NAME, $RECV (receiver of a member call), $SRC, $ALIAS.
graph-build.sh copies this pack for each `aa-also` language and drops the rules whose
node kinds do not exist in that grammar, so keep one node kind per rule where grammars differ.

No known gaps in the fixture.
