import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/utils/customer_gst.dart';

void main() {
  for (final registration in ['UNREGISTERED', 'CONSUMER', 'COMPOSITION_UNREGISTERED']) {
    test('$registration permits a blank customer GSTIN', () {
      expect(validateCustomerGstin('', registrationType: registration), isNull);
      expect(validateCustomerGstin('  ', registrationType: registration), isNull);
      expect(validateCustomerGstin(null, registrationType: registration), isNull);
    });
    test('$registration still validates GSTIN when supplied', () {
      expect(validateCustomerGstin('invalid', registrationType: registration), isNotNull);
      expect(validateCustomerGstin(' 32aaaaa0000a1z5 ', registrationType: registration), isNull);
    });
  }
  for (final registration in ['REGULAR', 'COMPOSITION', 'OTHER', '']) {
    test('$registration does not silently become unregistered', () {
      expect(validateCustomerGstin('', registrationType: registration), isNotNull);
    });
  }
  test('blank state stays unknown rather than being fabricated as 00', () {
    expect(customerStateCode('  '), '');
    expect(customerStateCode('7'), '07');
    expect(customerStateCode('32'), '32');
  });
}
