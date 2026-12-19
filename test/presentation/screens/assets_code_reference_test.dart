@TestOn('chrome')
library;

// Icons, sounds and some images are used by the app's code, never by content
// JSON, so the content reference check could not see them: the Icons and
// Audio tabs deleted them after a generic "are you sure?", and the Images tab
// only knew about books/levels/rewards. The asset server now reports where
// the app's code uses a file, and such files cannot be deleted.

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

Map<String, Object?> _file(String path) => {
      'name': path.split('/').last,
      'path': path,
      'size': 1024,
      'type': 'file',
      'modified': null,
    };

void main() {
  /// Code references the fake server reports, by API path.
  const codeRefs = {
    'icons/camel_icon.png': [
      {'file': 'lib/presentation/screens/home/home_screen.dart', 'line': 42},
    ],
    // Not a sound named in game_config.json: the audio tab checks the config
    // first, so only an unlisted file reaches the code-reference check.
    'audio/ambient.mp3': [
      {'file': 'lib/core/services/audio_service.dart', 'line': 45},
    ],
    'images/seed/profile_icon_seed.webp': [
      {'file': 'lib/presentation/providers/dashboard_provider.dart', 'line': 9},
    ],
  };

  MockClient server(List<String> deleteLog, {bool codeRefsFail = false}) {
    return MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'DELETE') {
        deleteLog.add(path);
        return http.Response(jsonEncode({'success': true}), 200);
      }
      if (path.startsWith('/api/code-references/')) {
        if (codeRefsFail) return http.Response('{"error": "boom"}', 500);
        final apiPath = Uri.decodeFull(
            path.substring('/api/code-references/'.length));
        return http.Response(
          jsonEncode({'references': codeRefs[apiPath] ?? []}),
          200,
        );
      }
      final listings = {
        '/api/list/icons': [
          _file('icons/camel_icon.png'),
          _file('icons/unused.png'),
        ],
        '/api/list/audio': [
          _file('audio/correct.mp3'),
          _file('audio/ambient.mp3'),
        ],
        '/api/list/images': [
          {'name': 'seed', 'path': 'images/seed', 'size': 0, 'type': 'directory'},
        ],
        '/api/list/images/seed': [_file('images/seed/profile_icon_seed.webp')],
      };
      if (listings.containsKey(path)) {
        return http.Response(jsonEncode(listings[path]), 200);
      }
      if (path.startsWith('/api/list/')) {
        return http.Response(jsonEncode([]), 200);
      }
      return http.Response(jsonEncode({'error': 'Not found'}), 404);
    });
  }

  Future<void> pump(WidgetTester tester, MockClient client) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          assetServerClientProvider.overrideWithValue(
            AssetServerClient(baseUrl: 'http://localhost:8080', client: client),
          ),
          isServerConnectedProvider.overrideWithValue(true),
        ],
        child: const MaterialApp(home: AssetsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester tester, String tab) async {
    await tester.tap(find.text(tab));
    await tester.pumpAndSettle();
  }

  Future<void> tapDelete(WidgetTester tester, String fileName) async {
    final card = find.ancestor(
      of: find.text(fileName),
      matching: find.byWidgetPredicate(
        (w) => w is Card || w is ListTile,
      ),
    ).first;
    await tester.tap(find.descendant(
      of: card,
      matching: find.byTooltip('Delete'),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('an icon the app code uses cannot be deleted', (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes));
    await openTab(tester, 'Icons');

    await tapDelete(tester, 'camel_icon.png');

    expect(find.text('Cannot Delete'), findsOneWidget);
    expect(find.textContaining('home_screen.dart:42'), findsOneWidget);
    expect(deletes, isEmpty);
  });

  testWidgets('an unused icon is deleted after confirming', (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes));
    await openTab(tester, 'Icons');

    await tapDelete(tester, 'unused.png');
    expect(find.text('Cannot Delete'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(deletes, ['/api/files/icons/unused.png']);
  });

  testWidgets('a sound the app code uses cannot be deleted', (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes));
    await openTab(tester, 'Audio');

    await tapDelete(tester, 'ambient.mp3');

    expect(find.text('Cannot Delete'), findsOneWidget);
    // Match the file, not a line number that moves with the code.
    expect(find.textContaining('audio_service.dart'), findsOneWidget);
    expect(deletes, isEmpty);
  });

  testWidgets('a sound named in game_config.json cannot be deleted either',
      (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes));
    await openTab(tester, 'Audio');

    await tapDelete(tester, 'correct.mp3');

    expect(find.text('Cannot Delete'), findsOneWidget);
    expect(find.textContaining('game_config.json'), findsOneWidget);
    expect(deletes, isEmpty);
  });

  testWidgets('an image only the app code uses cannot be deleted',
      (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes));
    await tester.tap(find.text('seed'));
    await tester.pumpAndSettle();

    await tapDelete(tester, 'profile_icon_seed.webp');

    expect(find.text('Cannot Delete'), findsOneWidget);
    expect(find.textContaining('dashboard_provider.dart:9'), findsOneWidget);
    expect(deletes, isEmpty);
  });

  testWidgets('a failed code check still asks, and says it could not check',
      (tester) async {
    final deletes = <String>[];
    await pump(tester, server(deletes, codeRefsFail: true));
    await openTab(tester, 'Icons');

    await tapDelete(tester, 'unused.png');

    expect(find.textContaining('Could not check'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(deletes, isEmpty);
  });
}
