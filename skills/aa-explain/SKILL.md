---
name: aa-explain
description: Explain a part of the codebase, or a change, from the code graph instead of from memory. Fetch only the nodes and edges that matter and show them as a Mermaid diagram, with file:line pointers. Use it when asked how a feature, flow, module or file works, what calls or uses something, or to draw its structure; after you change code, to report what the change touches and what it can break; and before you read a large file, to see its outline and read only the lines you need. Needs the aa-graph skill (aastack graph query).
---

# aa-explain: answer from a slice of the graph

The code graph (`aastack graph build`, see the aa-graph skill) holds every file, symbol and relation of
the repository. A question is usually about a few of them. This skill fetches only that slice and
shows it in three ways:
- **Mermaid** for people.
- **Text** for you.
- **Exact `file:line` pointers** for reading the code itself.

Answer from the code you read at those pointers, not from the diagram alone.

## The commands

| Command | Use it to |
|---|---|
| `aastack graph query find <words>` | turn the question's words (identifiers, error text, type names) into node ids |
| `aastack graph query overview <dir\|file\|id>` | see what it holds, how its parts relate, what it depends on and what uses it |
| `aastack graph query outline <file>` | get the skeleton of one file: imports, then every class, function, method, field and constant with its line range and signature. It scans the file afresh, so it stays right while you edit |
| `aastack graph query view <id>... [--depth N] [--direction in\|out] [--level file]` | get a Mermaid flowchart of those nodes and their neighbours (at most `--limit` nodes, default 30) |
| `aastack graph query view <id>... --format text` | get the same slice as a node and edge list, cheaper to read |
| `aastack graph query changes [REF]` | map the lines you changed (against `HEAD`, or a branch such as `main`) to symbols, see what they can break, and get the tests to run |
| `aastack graph query view --changed [--base REF]` | draw the changed symbols and their neighbours |
| `aastack graph query context <id>` / `callers` / `callees` / `impact` | look up one symbol (see aa-graph) |

Every command takes `--json`. A name can be an id (`src/lib/cart.ts::Cart.add`), a partial path or a bare
name. An ambiguous bare name exits 2 and lists the candidates.

## When asked how something works

1. **Find the seeds.** Run `find` on the words in the question and keep one to three ids. Prefer the
   entry point of the flow: a handler, a public function, a class.
2. **Get the shape.** Run `overview <dir or file>` for a module question, or `overview <id>` for a class.
3. **Draw the slice.** Run `view <ids>`.
   - **Flows:** "what happens when X" → `--direction out --depth 2`.
   - **Users:** "who uses X" → `--direction in`.
   - **Modules:** structure across directories → `--level file`.
   - **Size:** keep the diagram readable. If the output says nodes were hidden, narrow the seeds, lower
     `--depth`, or switch to `--level file` instead of raising `--limit` past about 40.
4. **Read only what matters.** Run `outline <file>` for each file you need to read. Then read just the
   line ranges it gives (the Read tool with offset and limit, or `sed -n 'A,Bp' FILE`) rather than
   whole files.
5. **Answer.**
   - **Diagram:** paste the Mermaid block inside a fenced ```` ```mermaid ```` block.
   - **Explanation:** a short explanation that cites `file:line` for each step.
   - **Guessed calls:** dashed edges (`-.->`, labelled `calls?`) were matched by name only, not proven. Say
     so, or confirm them in the code before relying on them.
   - **What's missing:** the graph has no dynamic dispatch, reflection or config-driven wiring. If the flow
     goes through those, say where the graph stops.

## After you change code

1. Run `aastack graph query changes` (or `changes main` for everything on the branch). It lists:
   - the changed symbols, with new files and code at file level marked;
   - the files and symbols the change can reach;
   - the test files to run.

   It rebuilds the graph when the graph is older than the changed files.
2. Run the listed tests, or say why not.
3. When you report the change, include `view --changed --direction in` to show who is affected, and the
   test list. Use `--level file` for a large change.

## Rules

- **Generate diagrams, don't edit them.** Diagrams come from the graph. Do not add nodes or edges by hand.
  If something is missing, say so and point to the code.
- **Prefer slices.** One diagram per question, at most about 30 nodes. Two small diagrams beat one large
  one.
- **Use the cheapest format.** For your own reasoning, use `--format text` and `outline`. Use Mermaid only
  in what you show the user.
- **Keep the graph fresh.** If `find` or `view` cannot find something you just wrote, rebuild:
  `aastack graph build`, or add `--rebuild` to the query. `outline` and `changes` refresh what they need
  themselves.

## Why it works this way

- **Agentless** (Xia et al., FSE 2025) localizes in a fixed order: first files, then a "skeleton" of each
  file (class and function signatures, no bodies), and only then the edit location. `outline` is that
  skeleton, with line numbers to jump to.
- **SWE-agent** (Yang et al., NeurIPS 2024) found that an agent did better with a file viewer that shows
  a window of lines than with the whole file printed at once. Read the outline first, then the window you
  need.
- **RepoGraph** (ICLR 2025) helped existing agents by giving them the k-hop neighbourhood of the code in
  question, not the whole repository. `view --depth k` is that neighbourhood.
- **Change impact.** `changes` is the reverse closure over calls, imports and inheritance, starting from
  the symbols your diff touches. It is a static over-approximation for those relations, and blind to
  dynamic calls.
