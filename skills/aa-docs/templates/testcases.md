# Test cases — {{SYSTEM}}

How the system is tested and which test verifies which requirement. The strategy and the conventions are written by hand; the matrix at the end is generated from the EARS files and the test sources by `aastack docs trace` (never edit it by hand).

## Strategy

| Level | What it covers | Tool | Where | Command |
| --- | --- | --- | --- | --- |
| Unit | TODO | TODO | `<tests/unit/>` | TODO |
| Integration | TODO | TODO | TODO | TODO |
| End to end | TODO | TODO | TODO | TODO |

## Conventions

- Name or tag each test with the id of the requirement it verifies: `it("CODE-001 adds a line", ...)`, `@pytest.mark.req("CODE-001")` or `def test_code_001_...`, `t.Run("CODE-001 ...", ...)`, `@Tag("CODE-001")`, `[Trait("Requirement", "CODE-001")]`. `aastack docs trace` finds the ids in test sources (`CODE-001` and `code_001`, any case).
- Or name the test in the requirement's **Verified by** cell: `tests/<file>.test.ts`, `tests/<file>.test.ts::<test name>` or a test name.
- A requirement that cannot be automated says `manual: <procedure>` in its **Verified by** cell.
- TODO: test data, fixtures, environments, the policy for flaky tests.

## Traceability (generated)

<!-- aa:trace:start -->
<!-- aa:trace:end -->
