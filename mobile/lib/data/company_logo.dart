import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/api/api_client.dart';
import '../core/config/app_config.dart';

const companyLogoMaxBytes = 1024 * 1024;

Future<Uint8List?> loadCompanyLogo(Object? url) async {
  try {
    final origin = Uri.parse(AppConfig.baseUrl);
    final uri = origin.resolve(url?.toString() ?? '');
    if (uri.scheme != origin.scheme ||
        uri.origin != origin.origin ||
        uri.userInfo.isNotEmpty ||
        !uri.path.startsWith('/media/brands/')) {
      return null;
    }
    final response = await ApiClient.dio.get<List<int>>(
      uri.path,
      options: Options(responseType: ResponseType.bytes),
    );
    final data = response.data;
    if (data != null && data.isNotEmpty && data.length <= companyLogoMaxBytes) {
      return Uint8List.fromList(data);
    }
  } catch (_) {
    // The company profile and order form can still render their text.
  }
  return null;
}
