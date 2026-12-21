"""Authorized current financial observations for the native projection."""

from collections import defaultdict
from contextlib import contextmanager
from re import fullmatch

from django.contrib.auth import get_user_model
from django.db.models import Count, F, Max, Q, Value
from django.db.models.functions import Lower, Replace
from django.utils import timezone
from django.utils.cache import add_never_cache_headers
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.response import Response

from apps.accounts.permissions import admin_business
from apps.agents.models import Agent
from apps.business.commercial_views import check_workspace
from apps.tally.customer_workflow import authorized_customers
from apps.tally.financial_reporting import (FinancialReports, _movement_versions, _posted_snapshots, _report_member,
                                            _reporting_operation, _tally_sides, ledger_associations,
                                            provenance, read_reports)
from apps.tally.models import (TallyAgentGroupAssignment, TallyFinancialCheckpoint, TallyGstRegistration,
                               TallyLedger, TallyLedgerGroup, TallyMasterCheckpoint, TallyStockGroup,
                               TallyStockMaster, TallyUnitOfMeasure, TallyVoucher, TallyVoucherType)
from apps.tally.connection_lifecycle import normalized_guid
from apps.tally.serializers import (TallyGstRegistrationSerializer, TallyStockGroupSerializer, TallyStockMasterSerializer,
                                    TallyUnitOfMeasureSerializer, TallyVoucherTypeSerializer)
from apps.tally.operating_scope import operational_connections
from apps.tally.services import canonical_hash
from apps.tally.supplier_finance import _population, retained_supplier_rows
from apps.tally.voucher_classification import category, qualified_catalog

from .events import MASTER_REFERENCE_TOPICS, flush_publication_changes, pruned_through
from .models import SyncChange
from .projection import numeric_targets, projection_page
from .visibility import visible_changes


BILL_PAGE_SIZE = 50
BILL_OBSERVATION_FIELDS = ("snapshot_row_id", "as_of", "source", "aging_as_of", "aging_status", "aging_bucket")

MASTER_REFERENCES = {
    "tally-units": ("units", TallyUnitOfMeasure, TallyUnitOfMeasureSerializer),
    "tally-stock-items": ("stock_masters", TallyStockMaster, TallyStockMasterSerializer),
    "tally-stock-groups": ("stock_groups", TallyStockGroup, TallyStockGroupSerializer),
    "tally-voucher-types": ("voucher_types", TallyVoucherType, TallyVoucherTypeSerializer),
    "tally-gst-registrations": ("gst_registrations", TallyGstRegistration, TallyGstRegistrationSerializer),
}
DESCRIPTIVE_MASTER_FIELDS = {
    "units": {"formal_name": "formal_name", "decimal_places": "decimal_places"},
    "stock_masters": {"unit": "unit", "parent_group": "parent"},
    "stock_groups": {"parent_external_id": "parent"},
}


def bill_projection(bills):
    """Separate unchanged bill details from observations about a publication."""
    records = []
    for bill in sorted(bills, key=lambda row: row["_identity"]):
        detail = {key: value for key, value in bill.items()
                  if key not in BILL_OBSERVATION_FIELDS and key != "_identity"}
        observed = {key: bill[key] for key in BILL_OBSERVATION_FIELDS if key in bill}
        fingerprint = canonical_hash([bill["_identity"], detail])
        records.append((fingerprint, detail, observed))
    revision = canonical_hash([
        [fingerprint, {**observed, "source": {
            key: value for key, value in observed["source"].items() if key != "freshness"
        }}] for fingerprint, _, observed in records
    ])
    return revision, records


def customer_bill_page(request, queryset, *, company, context, connection_id, scope):
    query = request.query_params
    customer = query["bill_customer"]
    revision = query.get("bill_revision")
    after = query.get("bill_after", "0")
    keys = query.getlist("bill_key")
    if (not fullmatch(r"[1-9][0-9]{0,17}", customer)
            or (revision is not None and not fullmatch(r"[0-9a-f]{64}", revision))
            or not fullmatch(r"[0-9]{1,10}", after) or len(keys) > BILL_PAGE_SIZE or len(set(keys)) != len(keys)
            or any(not fullmatch(r"[0-9a-f]{64}", key) for key in keys)):
        raise ValidationError("Use the customer, revision and bill page from the financial projection.")
    person = queryset.filter(pk=customer).values_list("pk", "name").first()
    if not person:
        raise NotFound()
    reports, _, _, _ = read_reports(company, dict([person]), {}, include_exposure=False,
                                    connection_id=connection_id, include_activity=False, include_bill_identity=True)
    report = reports[person[0]]
    actual_revision, records = bill_projection(report["bills"])
    def respond(**values):
        response = Response({"schema": 2, "scope": scope, "workspace": context.event_scope, **values})
        add_never_cache_headers(response)
        return response

    if revision is None and not keys and after == "0":
        return respond(mode="bill-plan", revision=actual_revision, count=len(records),
                       summary=FinancialReports.bill_availability(report))
    if actual_revision != revision:
        return respond(mode="bill-reset")
    if keys:
        requested = set(keys)
        details = {key: detail for key, detail, _ in records if key in requested}
        if len(details) != len(keys):
            raise NotFound()
        return respond(mode="bill-details", revision=revision, details=details)
    start = int(after)
    if start > len(records):
        raise ValidationError("Bill page is outside the current revision.")
    page = records[start:start + BILL_PAGE_SIZE]
    observations = []
    observation_ids = {}
    entries = []
    for key, _, observed in page:
        signature = canonical_hash(observed)
        if signature not in observation_ids:
            observation_ids[signature] = len(observations)
            observations.append(observed)
        entries.append([key, observation_ids[signature]])
    end = start + len(page)
    return respond(mode="bill-index", revision=revision, count=len(records), after=start,
                   next_after=end if end < len(records) else None, entries=entries, observations=observations)


@contextmanager
def tally_workspace(request, roles=("ADMIN", "AGENT")):
    user = request.user
    if not user.brand_id or user.role not in roles:
        raise PermissionDenied()
    company = user.brand
    flush_publication_changes(company.pk)
    with _reporting_operation(company.pk, committed_snapshot=True) as (context, shared):
        check_workspace(request, context)
        if context.mode != "TALLY":
            raise PermissionDenied("The active workspace has no Tally financial projection.")
        actor = _report_member(get_user_model().objects.filter(
            pk=user.pk, brand=company, role=user.role, is_active=True,
        ), shared)
        if not actor:
            raise PermissionDenied()
        agent = None
        if actor.role == "AGENT":
            agent = _report_member(Agent.objects.filter(user=actor, is_active=True), shared)
            if not agent:
                raise PermissionDenied()
        connection_id = operational_connections(company.pk, context=context).values_list("pk", flat=True).first()
        if not connection_id:
            raise PermissionDenied("The active Tally company is unavailable.")
        business = admin_business(actor) or ""
        agent_id = agent.pk if agent else None
        scope = f"{company.pk}:{actor.pk}:{actor.role}:{business}:{agent_id or 0}:{context.event_scope}"
        yield actor, company, agent_id, context, connection_id, scope


def customer_finance(request, limit):
    with tally_workspace(request) as (actor, company, agent_id, context, connection_id, scope):
        checkpoint = TallyFinancialCheckpoint.objects.filter(
            connection_id=connection_id, workspace_revision=context.provenance,
        ).values_list("source", flat=True).first() or {}
        masters = TallyMasterCheckpoint.objects.filter(
            connection_id=connection_id, workspace_revision=context.provenance,
            component="ledgers", recovery_reason="", publication__status="COMPLETED",
        )
        master_epoch = masters.values_list("source__epoch", flat=True).first()
        # Refresh existing agent projections once to populate their newly eligible
        # history targets while keeping administrator generations stable.
        history_format = "ledger-history-agent-1" if agent_id else "ledger-history-2"
        generation = canonical_hash([connection_id, checkpoint.get("epoch"), master_epoch,
                                     checkpoint.get("period_start"), checkpoint.get("period_end"),
                                     history_format])
        scope = f"{scope}:{generation}"
        queryset = authorized_customers(actor, company_id=company.pk)
        paged_bills = request.query_params.get("bill_pages") == "1"
        if "bill_customer" in request.query_params:
            return customer_bill_page(request, queryset, company=company, context=context,
                                      connection_id=connection_id, scope=scope)

        def serialize(customers, count):
            people = dict(customers.order_by("pk").values_list("pk", "name")[:count])
            if not people:
                return []
            reports, _, _, _ = read_reports(company, people, {}, include_exposure=False,
                                            connection_id=connection_id, include_activity=False,
                                            include_bill_identity=paged_bills)
            tracking = masters.values_list("evidence__records", flat=True).first() or {}
            history = ledger_associations(company, people)
            history_versions = {}
            history_floor = 0
            if history:
                history_versions = dict(SyncChange.objects.filter(
                    company_id=company.pk, commercial_scope=context.event_scope,
                ).filter(
                    Q(entity__in=("customer", "financial"), entity_id__in=[str(pk) for pk in history])
                    | Q(entity="financial", entity_id="0"),
                ).order_by().values("entity_id").annotate(last=Max("seq")).values_list("entity_id", "last"))
                # Pruned evidence can no longer distinguish older versions of a ledger.
                history_floor = max(pruned_through(company.pk), history_versions.get("0", 0))
            rows = []
            for customer_id in people:
                report = reports[customer_id]
                bills = report["bills"]
                association = report["association"]
                observation = tracking.get(association["ledger_guid"], {}).get("bill_wise") if association else None
                retained_bills = not paged_bills and len(bills) <= 200
                bill_revision = bill_projection(bills)[0] if paged_bills and bills else None
                link = history.get(customer_id) if association else None
                rows.append({
                    "id": customer_id, "name": people[customer_id],
                    **({"ledger_history": {
                        "ledger_id": link[2],
                        "revision": f"{generation}:{max(history_floor, history_versions.get(str(customer_id), 0))}",
                    }}
                       if link and link[0] == connection_id else {}),
                    "overview": FinancialReports.customer_overview(report),
                    "bill_summary": {
                        **FinancialReports.bill_availability(report),
                        "bill_tracking": ("BILL_WISE" if observation else "NON_BILL_WISE")
                        if type(observation) is bool else "UNKNOWN",
                    },
                    "bill_count": len(bills) if paged_bills or retained_bills else None,
                    **({"bill_revision": bill_revision} if bill_revision else {}),
                    "bills": bills if retained_bills else [],
                })
            return rows

        def affected(changes):
            ids = {pk for _, pk in numeric_targets(changes)}
            return ids, ids

        return projection_page(
            request, queryset,
            company=company.pk, scope=scope, limit=limit, serialize=serialize,
            visible=lambda changes: visible_changes(
                changes.filter(entity__in=("customer", "financial")), actor, agent_id, context,
            ), affected=affected, minutes=15, salt="stockflow.customer-finance.snapshot.v3",
            row_key="rows", removal_key="removed_ids", reset_on=("financial", "0"), delta_limit=25,
            metadata={"workspace": context.event_scope, "dataset_id": context.dataset_id,
                      "source_generation": generation, "connection_id": connection_id},
        )


def ledger_masters(request, limit, *, groups):
    component = "ledger_groups" if groups else "ledgers"
    topic = "ledger_group" if groups else "ledger_master"
    model = TallyLedgerGroup if groups else TallyLedger
    with tally_workspace(request) as (actor, company, agent_id, context, connection_id, scope):
        checkpoints = TallyMasterCheckpoint.objects.filter(
            connection_id=connection_id, workspace_revision=context.provenance,
            recovery_reason="", publication__status="COMPLETED",
        )
        checkpoint = checkpoints.filter(component=component).values("source", "evidence").first()
        if checkpoint is None:
            raise PermissionDenied("The active company has no verified ledger master checkpoint.")
        source = checkpoint["source"]
        evidence = checkpoint["evidence"]
        records = evidence.get("records", {})
        rows = model.objects.filter(company=company, connection_id=connection_id).alias(
            source_key=Replace(Lower("external_id"), Value("-")),
        ).filter(source_key__in=evidence.get("usable", {}).keys())
        if agent_id:
            customers = authorized_customers(actor, company_id=company.pk).filter(
                tally_ledger__connection_id=connection_id,
            )
            if groups:
                allowed_groups = set()
                for ancestry, parent in customers.values_list("tally_ancestry", "tally_ledger__parent_group_id").iterator():
                    allowed_groups.update(ancestry or ())
                    if parent is not None:
                        allowed_groups.add(parent)
                rows = rows.filter(pk__in=allowed_groups)
            else:
                rows = rows.filter(pk__in=customers.values("tally_ledger_id"), customer_id__in=customers.values("pk"))
        generation = canonical_hash([connection_id, source.get("epoch"), source.get("company_guid")])

        def serialize(query, count):
            selected = query.order_by("pk")
            if groups:
                data = list(selected.values("id", "name", "external_id", "parent_id", "parent_external_id",
                                            "path", "depth", "last_seen_at", "connection_id",
                                            connection_name=F("connection__name"), search_key=F("path"))[:count])
                if agent_id or not data:
                    return data
                ids = [row["id"] for row in data]
                usable = checkpoints.filter(component="ledgers").values_list("evidence__usable", flat=True).first() or {}
                ledgers = TallyLedger.objects.filter(company=company, connection_id=connection_id, parent_group_id__in=ids
                    ).alias(source_key=Replace(Lower("external_id"), Value("-"))).filter(source_key__in=usable.keys())
                counts = {row["parent_group_id"]: row for row in ledgers.order_by().values("parent_group_id").annotate(
                    ledger_count=Count("pk"), customer_count=Count("pk", filter=Q(is_customer=True)),
                )}
                assignments = defaultdict(list)
                for assignment in TallyAgentGroupAssignment.objects.filter(company=company, group_id__in=ids,
                        agent__user__brand=company).order_by("agent__user__username", "pk").values(
                            "group_id", "agent_id", agent_name=F("agent__user__username"),
                            agent_display_name=F("agent__user__display_name"),
                        ):
                    assignments[assignment.pop("group_id")].append(assignment)
                for row in data:
                    total = counts.get(row["id"], {})
                    people = assignments[row["id"]]
                    row.update(customer_count=total.get("customer_count", 0), ledger_count=total.get("ledger_count", 0),
                               assignment_count=len(people), assigned_agents=people)
                return data
            selected = selected.values(
                "id", "name", "external_id", "parent_group_id", "group_path", "party_type", "is_customer",
                "customer_id", "last_seen_at", "connection_id", parent_group_name=F("parent_group__name"),
                customer_name=F("customer__name"), connection_name=F("connection__name"),
            )
            output = []
            for row in selected[:count]:
                native = row["external_id"].lower()
                record = records.get(native, records.get(native.replace("-", ""), {}))
                row.update(active=True, bill_wise=record.get("bill_wise"),
                           source_revision=record.get("named_revision", record.get("revision")),
                           mapping_status="linked" if row["customer_id"] else "unlinked")
                output.append(row)
            return output

        def changes(stream):
            if agent_id:
                # Reset after a verified master change or visible assignment change. Agents never receive
                # administrator master identifiers through either the durable feed or the snapshot.
                related = visible_changes(stream.filter(entity="customer"), actor, agent_id, context)
                return stream.filter(Q(entity=topic, commercial_scope=context.event_scope, entity_id="0") |
                                     Q(pk__in=related.values("pk")))
            return visible_changes(stream.filter(entity=topic).exclude(entity_id="0", scope="company"), actor, None, context)

        def affected(events):
            ids = {pk for kind, pk in numeric_targets(events) if kind == topic}
            return ids, ids

        return projection_page(
            request, rows, company=company.pk, scope=f"{scope}:{generation}", limit=limit, serialize=serialize,
            visible=changes, affected=affected, minutes=15, salt=f"stockflow.{topic}.snapshot.v2",
            row_key="rows", removal_key="removed_ids", reset_on=(topic, "0"),
            reset_entities=("customer",) if agent_id else (),
            metadata={"workspace": context.event_scope, "connection_id": connection_id,
                      "dataset_id": context.dataset_id, "source_generation": generation,
                      "connection_name": operational_connections(company.pk, context=context)
                          .filter(pk=connection_id).values_list("name", flat=True).get()},
        )


def master_reference(request, limit, entity):
    from apps.tally.gst import INDIAN_STATES
    from apps.tally.master_sync import catalog_reference_id
    from apps.tally.views import _catalog_checkpoint

    component, model, serializer = MASTER_REFERENCES[entity]
    topic = MASTER_REFERENCE_TOPICS[component]
    with tally_workspace(request, roles=("ADMIN",)) as (actor, company, _, context, connection_id, scope):
        checkpoint = TallyMasterCheckpoint.objects.filter(
            connection_id=connection_id, workspace_revision=context.provenance, component=component,
            recovery_reason="", publication__status="COMPLETED",
        ).select_related("connection").first()
        if not checkpoint:
            raise PermissionDenied("This active company has no verified reference publication.")
        usable = checkpoint.evidence.get("usable", {})
        rows = model.objects.filter(company=company, connection_id=connection_id).select_related("connection").alias(
            source_key=normalized_guid("external_id"),
        ).filter(source_key__in=usable)
        descriptive = None
        if rows.count() != len(usable):
            fields = DESCRIPTIVE_MASTER_FIELDS.get(component)
            if not fields or _catalog_checkpoint(company, str(connection_id), component, context=context) != checkpoint:
                raise PermissionDenied("This active company has no complete verified reference publication.")
            descriptive = {}
            for identity, source in checkpoint.evidence["records"].items():
                if identity.replace("-", "") in usable:
                    pk = catalog_reference_id(identity)
                    descriptive[pk] = {
                        "id": pk, "name": source["name"], "external_id": identity, "catalog_only": True,
                        "connection": connection_id, "connection_name": checkpoint.connection.name,
                        **{field: source.get(key) for field, key in fields.items()},
                    }
            if len(descriptive) != len(usable):
                raise PermissionDenied("The active company reference identities are inconsistent.")
        options = {"catalog_only": descriptive is not None}
        if descriptive is not None:
            options["master_profile"] = checkpoint.source.get("version")
        if component == "units":
            options["indian_states"] = [{"code": code, "name": name} for code, (_, name) in sorted(INDIAN_STATES.items())]
        classified = qualified_catalog(checkpoint.connection) if component == "voucher_types" else {}
        generation = canonical_hash([connection_id, checkpoint.source.get("epoch"), checkpoint.source.get("company_guid"),
                                     options, classified.get("parents"), classified.get("categories")])

        def serialize(selected, count):
            data = serializer(selected.order_by("pk")[:count], many=True).data
            if component == "voucher_types":
                for row in data:
                    row["native_parent"] = classified.get("parents", {}).get(row["external_id"], {}).get("parent")
                    row["category"] = category(row["name"], classified.get("categories", {}))
            return data

        def affected(events):
            ids = {pk for _, pk in numeric_targets(events)}
            return ids, ids

        return projection_page(
            request, rows, company=company.pk, scope=f"{scope}:{generation}", limit=limit, serialize=serialize,
            visible=lambda stream: visible_changes(stream.filter(entity=topic), actor, None, context),
            affected=affected, minutes=15, salt=f"stockflow.{topic}.snapshot.v1",
            row_key="rows", removal_key="removed_ids", reset_on=(topic, "0"),
            initial={"reference_options": options}, metadata={"workspace": context.event_scope,
                "connection_id": connection_id, "connection_name": checkpoint.connection.name,
                "source_generation": generation},
            keyed_rows=descriptive,
        )


def supplier_finance(request, limit):
    with tally_workspace(request, roles=("ADMIN",)) as (actor, company, _, context, connection_id, scope):
        master = TallyMasterCheckpoint.objects.filter(connection_id=connection_id,
            workspace_revision=context.provenance, recovery_reason="", publication__status="COMPLETED",
            component="ledgers").values("evidence", "source").first()
        if master is None:
            raise PermissionDenied("The active company has no verified supplier directory.")
        checkpoint = TallyFinancialCheckpoint.objects.filter(connection_id=connection_id,
            workspace_revision=context.provenance).values_list("source", flat=True).first() or {}
        generation = canonical_hash([connection_id, master["source"].get("epoch"), checkpoint.get("epoch"),
                                     checkpoint.get("period_start")])
        population = _population(company.pk, connection_id)
        rows = population.alias(source_key=Replace(Lower("external_id"), Value("-"))).filter(
            source_key__in=master["evidence"].get("usable", {}).keys(),
        )

        def serialize(selected, count):
            return retained_supplier_rows(company, context, connection_id, population,
                list(selected.order_by("pk").only("id", "name", "external_id")[:count]),
                master["evidence"].get("records", {}))

        def affected(events):
            ids = {pk for kind, pk in numeric_targets(events) if kind == "supplier"}
            return ids, ids

        return projection_page(
            request, rows, company=company.pk, scope=f"{scope}:{generation}", limit=limit, serialize=serialize,
            visible=lambda stream: visible_changes(stream.filter(Q(entity="supplier") | Q(entity="financial", entity_id="0")),
                                                    actor, None, context),
            affected=affected, minutes=15, salt="stockflow.supplier-finance.snapshot.v2",
            row_key="rows", removal_key="removed_ids", reset_on=("financial", "0"), delta_limit=25,
            metadata={"workspace": context.event_scope, "connection_id": connection_id,
                      "dataset_id": context.dataset_id, "source_generation": generation},
        )


def voucher_summaries(request, limit):
    with tally_workspace(request, roles=("ADMIN",)) as (actor, company, _, context, connection_id, scope):
        checkpoint = TallyFinancialCheckpoint.objects.filter(connection_id=connection_id,
            workspace_revision=context.provenance, publication__status="COMPLETED",
            publication__snapshot__status="COMPLETE", publication__snapshot__reconciliation__movements_verified=True,
        ).select_related("connection", "publication__snapshot").first()
        if not checkpoint or not all(checkpoint.source.get(key) for key in ("epoch", "period_start", "period_end")):
            raise PermissionDenied("The active company has no verified voucher period.")
        epoch = checkpoint.source["epoch"]
        bounds = checkpoint.source["period_start"], checkpoint.source["period_end"]
        snapshots = _posted_snapshots(company).filter(connection_id=connection_id,
            reconciliation__financial_capture__source_epoch=epoch)
        versions = _movement_versions(snapshots).filter(evidence__voucher_date__range=bounds).exclude(evidence__state="RETIRED")
        vouchers = TallyVoucher.objects.filter(company=company, connection_id=connection_id, pk__in=versions.values("voucher_id"))
        generation = canonical_hash([connection_id, epoch, bounds[0]])

        def serialize(query, count):
            ids = list(query.order_by("pk").values_list("pk", flat=True)[:count])
            if not ids:
                return []
            categories = qualified_catalog(checkpoint.connection).get("categories", {})
            observed = versions.filter(voucher_id__in=ids).select_related("run__snapshot", "party_ledger").order_by("voucher_id")
            now = timezone.now()
            rows = []
            for version in observed:
                evidence = version.evidence
                party = version.party_ledger
                native = evidence.get("party_ledger_guid")
                currencies = defaultdict(list)
                if native and evidence["accounting_effect"] == "POSTED":
                    for posting in evidence["postings"]:
                        if posting["ledger_guid"] == native:
                            currencies[evidence.get("base_currency") or posting["currency"]].append(posting)
                number = evidence["voucher_number"]
                kind = evidence["voucher_type"]
                name = party.name if party else ""
                rows.append({
                    **{key: evidence[key] for key in ("voucher_number", "voucher_type", "voucher_date", "state", "accounting_effect")},
                    "id": version.voucher_id, "external_id": version.external_id, "name": number or version.external_id,
                    "search_key": f"{number} {kind} {name}", "category": category(kind, categories),
                    "version": version.pk, "source_revision": evidence.get("alter_id"),
                    "is_optional": evidence["state"] == "OPTIONAL", "is_cancelled": evidence["state"] == "CANCELLED",
                    "party_ledger_id": party.pk if party else None, "party_ledger_name": name,
                    "party_ledger_guid": native, "customer_id": version.customer_id,
                    "currency": evidence.get("base_currency") or evidence.get("currency"),
                    "movements": [{"currency": currency, **_tally_sides(postings)} for currency, postings in sorted(currencies.items())],
                    "source": provenance(version.run.snapshot, now),
                })
            return rows

        def affected(events):
            ids = {pk for _, pk in numeric_targets(events)}
            return ids, ids

        return projection_page(
            request, vouchers, company=company.pk, scope=f"{scope}:{generation}", limit=limit, serialize=serialize,
            visible=lambda stream: visible_changes(stream.filter(entity="voucher_summary"), actor, None, context),
            affected=affected, minutes=15, salt="stockflow.voucher-summary.snapshot.v2",
            row_key="rows", removal_key="removed_ids", reset_on=("voucher_summary", "0"),
            metadata={"workspace": context.event_scope, "connection_id": connection_id, "dataset_id": context.dataset_id,
                      "period": {"from": bounds[0], "to": bounds[1]}, "source_generation": generation},
        )
