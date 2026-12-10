bool tallyInvoiceSendingHeld(Map? mapping) =>
    mapping?['prepared'] == true &&
    mapping?['can_send_optional'] != true &&
    mapping?['optional_execution_approved'] != true &&
    const ['NOT_QUEUED', 'VALIDATION_ONLY'].contains(mapping?['status']);

String tallyInvoiceStatus(String? status,
    {String? reconciliation, String? review}) {
  if (status == 'SYNCED')
    return reconciliation == 'VERIFIED'
        ? 'Synced and Verified'
        : 'Reconciliation Required';
  return const {
        'MAPPING_REQUIRED': 'Mapping Required',
        'READY': 'Ready for Tally',
        'WAITING_COMPANY_SETUP': 'Waiting for company setup',
        'NEEDS_ATTENTION': 'Action required',
        'CHECKING_INVOICE': 'Checking invoice details',
        'QUEUED': 'Sync Queued',
        'CLAIMED': 'Sync Processing',
        'PROCESSING': 'Sync Processing',
        'VALIDATION_ONLY': 'Validation Only',
        'OPTIONAL_PENDING': 'Optional Voucher Pending Finalization',
        'FAILED': 'Sync Failed',
        'NEEDS_REVIEW': 'Reconciliation Required',
      }[status] ??
      (review == 'APPROVED' ? 'Ready for Tally' : 'Awaiting Approval');
}

String tallyInvoiceNumberLabel(Object? value) {
  final number = value?.toString().trim() ?? '';
  return number.isEmpty ? 'Pending' : number;
}

String? tallyVoucherObservationLabel(Object? value) {
  if (value is! Map) return null;
  switch (value['outcome']) {
    case 'OPTIONAL_VERIFIED':
      return 'Optional voucher verified. The accountant regularizes it in Tally.';
    case 'REGULAR_VERIFIED':
      return value['number_verified'] == true
          ? 'Regularized and verified.'
          : 'Regularized and verified. Tally voucher number is unconfirmed.';
    case 'ACCOUNTING_DISCREPANCY':
      return value['observed_optional'] == false
          ? 'Regularized with accounting discrepancy. Accounting review is required.'
          : 'Optional voucher has an accounting discrepancy. Accounting review is required.';
    case 'VOUCHER_MISSING':
      return 'Voucher missing from the completed capture. Accounting review is required.';
    case 'VOUCHER_CANCELLED':
    case 'VOUCHER_DELETED':
      return 'Voucher cancelled or deleted in Tally. Accounting review is required.';
    case 'DUPLICATE_VOUCHER':
      return 'Multiple voucher candidates. Accounting review is required.';
    case 'UNEXPECTED_OPTIONAL':
      return 'Previously regularized voucher is Optional again. Accounting review is required.';
    case 'VOUCHER_IDENTITY_UNVERIFIED':
    case 'MASTER_ID_UNVERIFIED':
    case 'INCOMPLETE_VOUCHER_EVIDENCE':
    case 'CONFLICTING_OBSERVATION':
      return 'Voucher observation could not be verified. Accounting review is required.';
  }
  return null;
}

String gstRegistrationLabel(Object? value) {
  return const {
        'REGULAR': 'Regular',
        'COMPOSITION': 'Composition',
        'UNREGISTERED': 'Unregistered',
        'CONSUMER': 'Consumer',
        'OTHER': 'Other',
      }[value?.toString()] ??
      'Not set';
}
