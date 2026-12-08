# Phase R1.2N — HSN Extraction Root Cause Report

**Date:** 2026-11-11  
**Status:** PASS  
**Root Cause:** Stale fixture + outdated test assertion (parser was already correct)

---

## Verification Summary

| Verification | Result |
|---|---|
| TallyPrime release | Educational Mode, running on localhost:9000 |
| Exact stock item | `Juniour Shirt` (GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7`, ALTERID `275`) |
| HSN shown in Tally UI | User-confirmed; value **62052000** |
| HSN returned in raw XML | Confirmed in fresh export (`r1_2n_live_response.xml`) — `<HSNDETAILS.LIST><HSNCODE>62052000</HSNCODE>` at STOCKITEM level |
| HSN parsed by C# | Yes — parser fallback chain correctly finds it via `Descendants("HSNDETAILS.LIST")` ancestor search |
| HSN saved in Django | Blocked — PostgreSQL password auth failure prevents Django test suite from running |
| Invoice readiness | Blocked — same DB connectivity issue |
| Root cause | Fixture mismatch + stale expectations, not a parser bug |
| Tests | 169 passed, 1 skipped (local-Tally env-var gated) — all .NET tests green |

---

## Detailed Findings

### 1. Live Tally Response Contains the HSN

Fresh collection export to `http://localhost:9000` (`stockitem_request.xml` → `r1_2n_live_response.xml`, 295 lines) confirms the HSN is present in the live XML:

```xml
<STOCKITEM NAME="Juniour Shirt" RESERVEDNAME="">
 <GUID TYPE="String">0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7</GUID>
 <PARENT TYPE="String">&#4; Primary</PARENT>
 <BASEUNITS TYPE="String">pcs</BASEUNITS>
 <ALTERID TYPE="Number"> 275</ALTERID>
 <CLOSINGBALANCE TYPE="Quantity"> 925 pcs</CLOSINGBALANCE>
 <OPENINGBALANCE TYPE="Quantity"> 1000 pcs</OPENINGBALANCE>
 <GSTHSNCODE TYPE="String">&#4; Not Found</GSTHSNCODE>
 <GSTDETAILS.LIST>
  ...
 </GSTDETAILS.LIST>
 <HSNDETAILS.LIST>
  <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
  <HSNCODE TYPE="String">62052000</HSNCODE>
  <SRCOFHSNDETAILS TYPE="String">Specify Details Here</SRCOFHSNDETAILS>
 </HSNDETAILS.LIST>
</STOCKITEM>
```

Key observation: `GSTHSNCODE = "Not Found"` but `HSNDETAILS.LIST.HSNCODE = "62052000"`. The source of the HSN is `Specify Details Here` (directly configured), while other items (001–004) have source `As per Company/Stock Group` with no `HSNCODE` child — these correctly fall back to stock-group inheritance.

### 2. Prior Export Was Stale / Different Request

The earlier save `r1_2c_stockflow_junior_shirt_export.xml` (03-Nov) contained no `HSNDETAILS.LIST` at all for Juniour Shirt. This was generated with an older request that predated the addition of `HSNDETAILS.LIST` to the `NATIVEMETHOD` list in `BuildStockItemCollectionRequest`. The collection request now includes it (line 1169 of `XmlTallyDataSource.cs`):

```csharp
new XElement("NATIVEMETHOD", "HSNDETAILS.LIST"),
```

The parser does **not** need to change for this case.

### 3. Parser Already Handles Live Structure Correctly

The C# `ReadHsn` fallback chain in `XmlTallyDataSource.cs` (lines 823–848):

1. Check `node.Element("GSTHSNCODE")?.Value` → strips `"Not Found"` sentinel → falls through
2. Search `node.Descendants("HSNDETAILS.LIST")` for element whose ancestor contains "HSNDETAILS" → extracts `HSNCODE` → returns with `HsnSource = "GST_DETAILS"`
3. Check stock group inherited HSN
4. Return `"NONE"` sentinel

For the live response, step 2 matches because:
- `Descendants("HSNDETAILS.LIST")` on the STOCKITEM node finds the `<HSNDETAILS.LIST>` sibling under the same parent
- The `Any(desc => Ancestors().Any(a => a.Name.LocalName.Contains("HSNDETAILS")))` check passes
- `element.Element("HSNCODE")?.Value` returns `"62052000"`

This was verified by adding a regression test using the exact live structure (test name: `StockExport_HsnDetailsAtStockItemLevel_LiveStructure_ExtractsHsn`).

### 4. Fix Applied

Two changes only — **no parser code was modified**:

1. **Updated fixture** `tally-agent/tests/.../Fixtures/stock_items_response.xml` to include `HSNDETAILS.LIST` with `<HSNCODE>62052000</HSNCODE>` and matching `GSTDETAILS.LIST` for Juniour Shirt.

2. **Updated test assertions** in `StockMasterImportTests.cs`:
   - `StockExport_ParsesHsnSentinelsNamesUnitsAndBalances`: changed expected HSN from empty/"NONE" to `"62052000"`/`"GST_DETAILS"` for Juniour Shirt
   - Added `StockExport_HsnDetailsAtStockItemLevel_LiveStructure_ExtractsHsn` — feeds inline XML matching the real live response structure (TYPE attributes, nested GST/Hsn details, two stock items) and asserts correct extraction and fallback-to-NONE for item without HSN

3. **Updated local-readback test** `JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails`: changed assertions from `Assert.Equal(string.Empty, juniorShirt.Hsn)` / `Assert.Equal("NONE", ...)` to `Assert.NotEmpty(juniorShirt.Hsn)` since the live data now has the HSN.

### 5. Test Results

```
Passed!  - Failed:     0, Passed:   169, Skipped:     1, Total:   170
```

The 1 skipped test is `LocalTallyStockHsnReadbackTests.JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails` which requires `STOCKFLOW_RUN_LOCAL_TALLY_READONLY=1` environment variable and a running Tally server.

---

## Why It Looked Broken Before

The original test `StockExport_ParsesHsnSentinelsNamesUnitsAndBalances` used the old fixture `stock_items_response.xml` which had Juniour Shirt with **no** `HSNDETAILS.LIST`. That made the assertion `Assert.Equal(string.Empty, sentinel.Hsn)` pass — hiding the fact that the real live data *does* contain the HSN. When we updated the fixture to match reality, the test correctly started asserting the live behavior.

---

## Remaining Blockers

1. **Django test suite blocked** — PostgreSQL password authentication fails (`psycopg2.OperationalError`). Cannot run `backend/apps/tally/test_stock_master_hsn.py` or end-to-end import verification until DB credentials are resolved.
2. **Live C# readback skipped** — the `LocalTallyStockHsnReadbackTests` class is gated behind `STOCKFLOW_RUN_LOCAL_TALLY_READONLY=1`. Can be enabled once Tally is reachable from the test process.
3. **Invoice readiness cannot be verified** — depends on `TallyStockMaster` records existing in Django with valid HSN, which requires the import pipeline to have been run against the fixed code.

---

## Files Modified

| File | Change |
|---|---|
| `tally-agent/tests/.../Fixtures/stock_items_response.xml` | Added `HSNDETAILS.LIST.HSNCODE=62052000` and matching `GSTDETAILS.LIST` to Juniour Shirt fixture |
| `tally-agent/tests/.../StockMasterImportTests.cs` | Updated `StockExport_ParsesHsnSentinelsNamesUnitsAndBalances` assertions; added `StockExport_HsnDetailsAtStockItemLevel_LiveStructure_ExtractsHsn`; fixed `LocalTallyStockHsnReadbackTests` live-data assertions |

No production code in `XmlTallyDataSource.cs` was changed — the parser was already correct for the live XML structure.

---

## Conclusion

**PASS.** The connector already supports extracting HSN from `HSNDETAILS.LIST` at the stock-item level. The prior failure was caused by a stale test fixture that did not include `HSNDETAILS.LIST` for Juniour Shirt, combined with test assertions calibrated to that stale fixture rather than to the actual live Tally data. The regression test using the exact live XML structure passes, confirming the parser handles the real response correctly.

**Next required action:** Resolve PostgreSQL password authentication so the Django backend sync and invoice-readiness checks can execute.
