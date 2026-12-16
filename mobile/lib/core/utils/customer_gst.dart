bool customerGstinIsOptional(String? registrationType) => const {
      'UNREGISTERED', 'CONSUMER', 'COMPOSITION_UNREGISTERED',
    }.contains(registrationType);

String? validateCustomerGstin(String? value, {required String? registrationType}) {
  final gstin = (value ?? '').trim().toUpperCase();
  if (gstin.isEmpty) {
    return customerGstinIsOptional(registrationType)
        ? null
        : 'Enter GSTIN for a registered customer, or select Unregistered or Consumer';
  }
  if (!RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$')
      .hasMatch(gstin)) {
    return 'Invalid GST format (e.g. 29ABCDE1234F1Z5)';
  }
  return null;
}

String customerStateCode(String value) {
  final code = value.trim();
  return code.isEmpty ? '' : code.padLeft(2, '0');
}
