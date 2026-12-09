from datetime import timedelta
from secrets import compare_digest, token_urlsafe

from django.utils import timezone
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response

from apps.business.datasets import VerifiedTallyCompanyIdentity, commercial_operation, prepare_tally_dataset
from apps.business.models import CommercialDataset

from . import fleet
from .company_observations import consume_challenge, issue_challenge, verified_observation
from .connection_lifecycle import matches_identifier
from .dataset_identity import bind_verified_connection
from .models import CompanyIdentityEvidence, TallyAgent, TallyCompanyConnection, TallyManagementAudit
from .observation_views import IdentityChallengeResponse
from .operating_scope import operational_connections
from .scheduling import active_request_administrator


ISSUED = "SETUP_PAIRING_ISSUED"
REDEEMED = "SETUP_PAIRING_REDEEMED"
LIFETIME = timedelta(minutes=5)
PRIVATE = {"Cache-Control": "private, no-store"}


def issue_setup_code(brand, actor, device, context):
    secret = token_urlsafe(32)
    invitation = TallyManagementAudit.objects.create(company=brand, actor=actor, action=ISSUED,
        details={"device": str(device), "digest": fleet.digest(secret), "workspace": context.event_scope})
    return Response({"code": f"sfp2.{invitation.pk}.{secret}", "invitation": str(invitation.pk),
                     "expires_at": invitation.created_at + LIFETIME}, status=201, headers=PRIVATE)


def redeem_setup_code(data, device, denied):
    code = data["code"]
    parts = code.split(".") if len(code) <= 120 else []
    if (len(parts) != 3 or not parts[1].isascii() or not parts[1].isdigit()
            or len(parts[1]) > 18 or len(parts[2]) != 43 or not device or not device.int):
        raise PermissionDenied(denied)
    invitation = TallyManagementAudit.objects.select_related("company", "actor").filter(
        pk=int(parts[1]), action=ISSUED,
    ).first()
    if (not invitation or invitation.details.get("device") != str(device)
            or not compare_digest(invitation.details.get("digest", ""), fleet.digest(parts[2]))):
        raise PermissionDenied(denied)

    brand = invitation.company
    with commercial_operation(brand.pk) as context:
        audit = TallyManagementAudit.objects.filter(company=brand)
        if (timezone.now() >= invitation.created_at + LIFETIME
                or invitation.details["workspace"] != context.event_scope or not context.available
                or not active_request_administrator(invitation.actor_id, brand.pk)
                or operational_connections(brand.pk).exists()
                or audit.filter(action=REDEEMED, details__invitation=invitation.pk).exists()
                or audit.filter(action=ISSUED, details__device=str(device), pk__gt=invitation.pk).exists()):
            raise PermissionDenied(denied)

        serializer = IdentityChallengeResponse(data=data)
        serializer.is_valid(raise_exception=True)
        observation = serializer.validated_data
        company_guid = observation["observed_guid"]
        name = observation["observed_company"]
        if not company_guid.int:
            raise PermissionDenied("Tally did not return a valid company GUID.")

        # Only the same device can retry its own unfinished company setup.
        identity = str(company_guid)
        existing = [row for row in TallyCompanyConnection.objects.filter(company=brand, retired_at__isnull=True)
                    if matches_identifier(row, identity)]
        if existing:
            if (len(existing) != 1 or existing[0].name.casefold() != name.casefold()
                    or not existing[0].dataset_id or existing[0].dataset.status != CommercialDataset.Status.PREPARING
                    or not audit.filter(action=REDEEMED, connection=existing[0], details__device=str(device)).exists()):
                raise PermissionDenied("This Tally company already has a registration. Use its existing setup.")
            technical = existing[0]
            agent = TallyAgent.objects.filter(connection=technical, is_preparation_only=True, is_active=True,
                                            revoked_at__isnull=True).first()
            if not agent:
                raise PermissionDenied("This Tally company needs connector recovery.")
        else:
            technical = TallyCompanyConnection.objects.create(company=brand, external_id=identity, name=name)
            agent = TallyAgent.objects.create(connection=technical, is_preparation_only=True)

        token = agent.issue_token()
        agent.save()
        challenge = issue_challenge(company=brand, connection_id=technical.pk, actor=invitation.actor)
        result = consume_challenge(agent, challenge.pk, **observation)
        if result.decision != CompanyIdentityEvidence.Decision.VERIFIED:
            raise PermissionDenied("Tally returned a different company identity.")
        verified = verified_observation(company=brand, connection_id=technical.pk, challenge_id=challenge.pk)
        dataset, _ = prepare_tally_dataset(tenant=brand,
            identity=VerifiedTallyCompanyIdentity(brand.pk, verified.guid, verified.observed_at), name=name[:200])
        if dataset.status != CommercialDataset.Status.PREPARING:
            raise PermissionDenied("This company requires the existing activation or restoration workflow.")
        bind_verified_connection(tenant=brand, connection_id=technical.pk, dataset_id=dataset.pk, observation=verified)
        TallyManagementAudit.objects.create(company=brand, actor=invitation.actor, connection=technical,
            action=REDEEMED, details={"invitation": invitation.pk, "device": str(device), "challenge": str(challenge.pk)})
        return Response({"company_guid": identity, "company": name, "business": brand.name,
                         "token": token, "preparation_only": True}, status=201, headers=PRIVATE)
