// AssetsScreen imports the web-only audio player (dart:js_interop), so this
// runs with `flutter test --platform chrome`.
@TestOn('chrome')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/asset_server_client.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/asset_server_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/assets/assets_screen.dart';

// A19: the controller behind the "New Folder" dialog was never disposed.

void main() {
  testWidgets('the New Folder dialog controller is disposed after it closes',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        assetServerClientProvider.overrideWithValue(AssetServerClient(
          baseUrl: 'http://localhost:8080',
          client: MockClient((r) async => http.Response(jsonEncode([]), 200)),
        )),
        isServerConnectedProvider.overrideWithValue(true),
      ],
      child: const MaterialApp(home: AssetsScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New Folder'));
    await tester.pumpAndSettle();
    final controller = tester.widget<TextField>(find.byType(TextField).last)
        .controller!;

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(() => controller.addListener(() {}), throwsFlutterError,
        reason: 'a disposed controller rejects new listeners');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
