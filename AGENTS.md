## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.

## Phase Progress

### R1.3 — Tally Invoice Sync Safety Fixes ✅ COMPLETE

**Phase report:** `docs/tally/PHASE_R1_3L_FINAL_SAFETY_FIXES.md`

| Task | Status |
|------|--------|
| SSL redirect fix | ✅ |
| Stock freshness (`is_stale` property) | ✅ |
| Poll query stale-master guard | ✅ |
| Snapshot staleness in enqueue (in-place refresh) | ✅ |
| Actor type safety for agent credentials | ✅ |
| Stock deduction config acceptance | ✅ |
| Admin overview GST-rate fixture | ✅ |
| DispatchInvoice + DispatchInvoiceAudit models restored | ✅ |
| 4 new regression tests added | ✅ |
| All 415 tally tests pass | ✅ |

**Known constraints:**
- `backend-web-1` has no source-code mount — changes are ephemeral until rebuilt via Dockerfile.
- `.NET test runner` unavailable inside container (not required for R1.3 scope).
- No production deploy was made; all changes are local/source-level only.
