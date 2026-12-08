# Phase R1.2I — GST Registration Sync

## Objective
Dynamically extract and verify the company's GST registrations (Tax Units) from TallyPrime, sync via the existing master-extraction endpoint, store in `TallyGstRegistration`, clear the `supplier_gstin_missing` readiness block only when a verified applicable registration exists, display the registrations in the Flutter invoice-setup screen, and add regression tests. Document the root cause, XML fields, files touched, DB state before/after, and remaining blockers.

## Root Cause
TallyPrime 3+ does **not** expose the legacy Company-level GST fields (`$GSTIN`, `$CMPGSTIN`, `$GSTREGISTRATIONNUMBER`, `$GSTREGISTRATIONTYPE`) over ODBC or the `Company`/`GST Registration`/`Company GST Details` Data reports — all return empty or only `GSTREGISTRATIONTYPE=Regular` + `GSTAPPLICABLEDATE`. The authoritative source is the **TaxUnit** collection (per-registration object with effective-dated `GSTREGISTRATIONDETAILS.LIST`).

## Live Verified XML Shape (read-only, GUID-checked company `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`)

```xml
<TAXUNIT NAME="Default Tax Unit" TAXTYPE="">
  <GSTREGISTRATIONDETAILS.LIST></GSTREGISTRATIONDETAILS.LIST>
</TAXUNIT>
<TAXUNIT NAME="Kerala Registration" TAXTYPE="GST" TAXREGISTRATION="32AAAFX2362C1ZP">
  <GSTREGNUMBER>32AAAFX2362C1ZP</GSTREGNUMBER>
  <GSTREGISTRATIONDETAILS.LIST>
    <FROMDATE>20260401</FROMDATE>
    <STATE>Kerala</STATE>
    <PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY>
    <REGISTRATIONTYPE>Regular</REGISTRATIONTYPE>
    <GSTR1PERIODICITY>Monthly</GSTR1PERIODICITY>
    <ISINACTIVE>No</ISINACTIVE>
    <ISOTHTERRITORYASSESSEE></ISOTHTERRITORYASSESSEE>
    <ISSTATECESSON>No</ISSTATECESSON>
  </GSTREGISTRATIONDETAILS.LIST>
</TAXUNIT>
```

## Files Touched

### Backend (Django)
- `backend/apps/tally/models.py` – `TallyGstRegistration` model (unique `connection+external_id`, `verified_at`, indexes).
- `backend/apps/tally/serializers.py` – `TallyGstRegistrationInputSerializer`, `TallyGstRegistrationSerializer`, `validate_gst_registrations` in batch serializer.
- `backend/apps/tally/services.py` – `resolve_supplier_registration` (prefers manual `config.supplier_gstin` override, else latest active verified registration with `effective_from ≤ today`, state-code disambiguation, ambiguity diagnostic), `upsert_gst_registrations`, readiness & snapshot wiring.
- `backend/apps/tally/views.py` – `AdminGstRegistrationListView` (`/api/tally/gst-registrations/`), `_gst_registrations_payload`, inclusion in overview/list/detail.
- `backend/apps/tally/diagnostics.py` – added `supplier_gstin_ambiguous`.
- `backend/apps/tally/migrations/0036_tally_gst_registration.py` – model migration.
- `backend/apps/tally/test_gst_registration_sync.py` – 10 regression tests (serializer, upsert, resolver: missing, verified, future effective date, inactive, ambiguous, state-code disambiguation, manual override).

### Connector (.NET)
- `tally-agent/src/StockFlowTallyAgent.Core/Models/GstRegistration.cs`
- `tally-agent/src/StockFlowTallyAgent.Core/Interfaces/ITallyDataSource.cs` – `GetGstRegistrationsVerifiedAsync`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` – `BuildTaxUnitCollectionRequest`, `ParseGstRegistrations`, `FirstNonEmpty`, `LooksLikeGstin`, `ParseTallyDate`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs` – extraction block after voucher types, upload via `UploadMasterExtrasAsync`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs` – `UploadMasterExtrasAsync` payload includes `gst_registrations`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Odbc/OdbcTallyDataSource.cs` – stub returning empty list
- Tests: `XmlTallyDataSourceTests.cs` – `ParseGstRegistrations_ParsesActiveRegistrationWithEffectiveDate`, `ParseGstRegistrations_SkipsTaxUnitWithoutGstin`

### Flutter
- `mobile/lib/data/repositories.dart` – `gstRegistrations(connectionId)`
- `mobile/lib/features/tally/tally_accounting_screen.dart` – `_registrations` state, lookup fetch, `_RegistrationSection` card showing GSTIN, state, type, effective date, active flag.

## Database State (Connection 2, Company `Stock_flow`)
| Before | After (post-extraction) |
|--------|-------------------------|
| No `TallyGstRegistration` rows | 1 row: `external_id="Kerala Registration:20260401"`, `gstin="32AAAFX2362C1ZP"`, `state="Kerala"`, `registration_type="Regular"`, `effective_from=2026-04-01`, `is_active=true`, `gstr1_periodicity="Monthly"`, `verified_at=now` |

Readiness before: `supplier_gstin_missing` (blocking)  
Readiness after: `supplier_gstin_missing` **cleared** (resolver finds verified registration; state code `32` derived from GSTIN prefix; manual `supplier_gstin`/`supplier_state_code` in config remain optional override).

## Tests
| Layer | Command | Outcome |
|-------|---------|---------|
| Django | `set DJANGO_SETTINGS_MODULE=config.settings_local_test&& python manage.py test apps.tally.test_gst_registration_sync` | 10/10 passed |
| Django | `set DJANGO_SETTINGS_MODULE=config.settings_local_test&& python manage.py test apps.tally` | 361 passed (11 skipped) |
| .NET | `dotnet test tally-agent/StockFlowTallyAgent.sln` | 169 passed (1 skipped) |
| Flutter | `flutter test mobile/test/tally_accounting_screen_test.dart` | 3/3 passed |

## Remaining Blockers (not addressed in R1.2I)
- **Stock neutrality**: 75-piece discrepancy on `Juniour Shirt` (opening 1000, closing 925, voucher 55+20). `ISINVENTORYVOUCHER` never exported → `voucher_inventory_capability_unverified`.
- **Mapping**: no StockFlow item/category mapped to `Juniour Shirt`.
- **Import/readback/idempotency/Optional**: all outbound write gates remain `false`; no controlled import, readback, or Optional-voucher test possible.
- **Stale Compose backend**: running `backend-web-1` serves image-baked code; must be rebuilt/restarted before live backend serves R1.2H/I changes.
- **DropdownButtonFormField.value** deprecations (informational, left unfixed).

## How to Refresh Registrations Locally (guarded)
```powershell
cd backend
set DJANGO_SETTINGS_MODULE=config.settings_local_test
python -c "
from apps.tally.models import TallyCompanyConnection, TallySyncRun
from apps.tally.services import upsert_gst_registrations
from types import SimpleNamespace
from django.utils import timezone
conn = TallyCompanyConnection.objects.get(pk=2)
run = SimpleNamespace(connection=conn, company=conn.company)
# Call connector endpoint via existing sync path or mock payload:
payload = [{
  'external_id': 'Kerala Registration:20260401',
  'name': 'Kerala Registration',
  'gstin': '32AAAFX2362C1ZP',
  'state': 'Kerala',
  'registration_type': 'Regular',
  'effective_from': '2026-04-01',
  'is_active': True,
  'gstr1_periodicity': 'Monthly',
}]
print('upserted', upsert_gst_registrations(run, payload))
"
```
(Real sync runs via the connector agent; above is a one-off script against local DB.)

## Graphify Refresh
```bash
graphify update .
```