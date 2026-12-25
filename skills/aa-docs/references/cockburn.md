# App flows: Cockburn use cases in `docs/app-flows/<domain>.md`

Each domain has one file. It holds the domain's user goals as use cases in Alistair Cockburn's *fully dressed* form (*Writing Effective Use Cases*, 2001). A use case describes, in business language, how an actor reaches a goal with the system, and what happens when things go wrong.

## Template

```markdown
## UC-CART-01: Put a product in the cart

- **Goal in context:** The shopper keeps a product in the cart to buy it later in the session.
- **Scope:** Shop (web app)
- **Level:** User goal
- **Primary actor:** Shopper
- **Stakeholders & interests:**
  - Shopper: sees the right quantity and price.
  - Business: no lines that cannot be priced.
- **Preconditions:** The product is listed.
- **Minimal guarantees:** The cart is unchanged when adding fails.
- **Success guarantees:** The cart holds the line and the subtotal includes it.
- **Trigger:** The shopper presses "Add to cart".

### Main success scenario

1. The shopper chooses a quantity and adds the product.
2. The shop stores the line in the cart.
   - App logic: `src/cart/cart.ts::Cart.add`
3. The shop shows the new subtotal.

### Extensions

- 2a. The quantity is below one:
  - 2a1. The shop rejects the line and leaves the cart unchanged; the use case ends.

### Technology & data variations

- 1a. The quantity is typed or chosen from a list.

### Related information

- **Frequency:** Many times per session.
- **Requirements:** CART-001, CART-002, CART-003

### Open issues

- None.
```

## Fields

`docs-check` reports a missing **required** field as an error (`uc-field`). A missing **recommended** field is a warning.

| Field | Required | What it holds |
| --- | --- | --- |
| Goal in context | yes | What the primary actor wants and why, in one or two sentences. |
| Scope | yes | The system under design: the box whose behaviour the use case describes. |
| Level | yes | Summary (kite, cloud), User goal (sea level) or Subfunction (fish, clam). Most use cases are user goals: one person, one sitting, a goal they would be happy to have reached. Any other value is a `uc-level` warning. |
| Primary actor | yes | The role (not a person) whose goal this is. |
| Stakeholders & interests | yes | Everyone with something to protect, and what that is. The guarantees and the extensions must satisfy them. |
| Preconditions | yes | What the system has *already ensured* before the use case starts. It is not checked again in the steps. |
| Minimal guarantees | yes | What still holds when the goal fails, such as "no partial order" or "the attempt is logged". |
| Success guarantees | yes | What holds when the goal is reached. |
| Trigger | yes | The event that starts the use case. |
| Main success scenario | yes | Numbered steps of the happy path; 3 to 9 is normal (`uc-steps`). |
| Extensions | yes | Everything else that can happen, keyed to the step where it can happen. |
| Technology & data variations | recommended | Different ways of doing a step that do not change the flow. |
| Frequency | recommended | How often it happens; this is what makes performance requirements concrete. |
| Open issues | recommended | Questions still undecided. Write "None." when there are none. |

Write a field as a bold label (`**Scope:** ...`), a plain label at the start of a line (`Scope: ...`) or a level-3 heading (`### Main success scenario`). Several bold labels can share one line. The checker also accepts these synonyms:

- *Goal* or *Context of use* for Goal in context;
- *Primary actors*;
- *Stakeholders*;
- *Pre-conditions*;
- *Minimum guarantees*;
- *Postconditions* or *Success end condition* for Success guarantees;
- *Main scenario*, *Basic flow* or *Main flow* for Main success scenario;
- *Variations*.

A use case starts at its `## UC-<CODE>-NN: <goal>` heading and ends at the next `#` or `##` heading.

## Writing the steps

- **Grammar.** Each step is *subject … verb … object*: "The shopper confirms the order." or "The shop reserves the stock."
- **Every step moves the goal forward.** If a step only checks something, write the check as "The shop validates …" and put the failure in an extension.
- **No user-interface or database detail** in the main text ("clicks the blue button", "inserts into `orders`"). It belongs in an `App logic` item under the step, as a code citation (see below).
- **Extensions** are labelled after the step they branch from: `2a.` is the first alternative at step 2, and `2a1.` and `2a2.` are its own steps. `*a.` can happen at any step. Each extension states the condition, then how it is handled, then where the flow goes ("returns to step 3", "the use case ends"). An extension of a step that does not exist is an error (`uc-ext-step`).
- **Sub-goals** that recur are their own use cases at Subfunction level, referenced by id ("The shopper signs in (UC-ACC-02).").

## Code citations: App logic

Business readers skip the `App logic` items, and `docs-check` verifies them. They take these forms:

- `path::Symbol` or `path::Type.member`: the symbol must be in the file, and in the code graph when the graph is fresh;
- `path:42` or `path:10-20`: the lines must exist;
- `path/`: the folder must exist;
- a span whose first folder does not exist in the repository, such as `and/or`, is not read as a path and is not checked;
- `repo:path::Symbol`: the file is in another repository, and is checked only when `--repo repo=DIR` is passed.

Cite the entry point of a step, not every function it touches. One or two citations per step is plenty.

## References between documents

- A use case is referenced as `UC-CART-01`. A step or extension is referenced as `UC-CART-01 step 2`, `UC-CART-01 ext 2a`, `UC-CART-01.2`, `UC-CART-01#2a` or `UC-CART-01/2a`. `docs-check` reports an unknown use case (`ref-unknown`) and an unknown step (`ref-step`).
- Number use cases `UC-<CODE>-NN`, where CODE is the code of the file's domain (`uc-id-code`). Ids are unique across all files (`uc-id-dup`) and are never reused.
- Each EARS requirement names its use case step in **Source**. Each use case lists its requirements under **Related information**.
