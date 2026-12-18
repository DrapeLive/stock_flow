import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/config/app_config.dart';

void main() {
  tearDown(() {
    ApiClient.setToken(null);
    ApiClient.renewSession = null;
  });

  test('catalogue downloads authenticate only to the configured backend',
      () async {
    final backend = Uri.parse(AppConfig.baseUrl);
    final image = backend.resolve('/media/items/42/image.jpg');
    ApiClient.setToken('test-access');

    expect(await ApiClient.catalogueImageHeaders(image.toString()),
        {'Authorization': 'Bearer test-access'});
    for (final other in [
      image.replace(host: 'media.example.invalid'),
      image.replace(port: 18081),
      image.replace(userInfo: 'someone'),
      image.replace(path: '/api/auth/profile/'),
      image.replace(path: '/media/another-area/image.jpg'),
    ]) {
      expect(await ApiClient.catalogueImageHeaders(other.toString()), isEmpty);
    }
  });

  test('signed-out catalogue requests contain no credential', () async {
    final image = Uri.parse(AppConfig.baseUrl).resolve('/media/items/42/a.jpg');
    expect(await ApiClient.catalogueImageHeaders(image.toString()), isEmpty);
  });

  test('an account change during renewal cancels use of the new token',
      () async {
    final image = Uri.parse(AppConfig.baseUrl).resolve('/media/items/42/a.jpg');
    ApiClient.setToken('original');
    ApiClient.renewSession = () async => ApiClient.setToken('other-account');
    expect(
      await ApiClient.catalogueImageHeaders(image.toString()),
      isEmpty,
    );
  }, skip: !AppConfig.rotatingSessions);
}
