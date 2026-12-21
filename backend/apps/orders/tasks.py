from celery import shared_task


@shared_task
def notify_restocked_demand(company_id=None, variant_id=None):
    """Discard restock jobs already queued by an earlier release."""
