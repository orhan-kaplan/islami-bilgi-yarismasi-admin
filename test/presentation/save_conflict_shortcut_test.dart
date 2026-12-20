@TestOn('chrome')
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/auto_save_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/history_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/router/app_router.dart';

import 'providers/save_conflict_server.dart';

void main() {
  testWidgets(
    'Ctrl+S in another tab saves its series edit without touching the newer content file',
    (tester) async {
      final server = SaveConflictServer();
      final a = await server.openTab();
      final b = await server.openTab();
      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: b,
            child: MaterialApp.router(routerConfig: b.read(routerProvider)),
          ),
        );
        await tester.pumpAndSettle();
        renameFirstLevel(a, 'A saved this');
        expect(
          await a.read(autoSaveControllerProvider.notifier).flushPendingSaves(),
          isTrue,
        );
        expect(server.files[firstContent], contains('A saved this'));
        server.attempts.clear();

        final series = b.read(contentStateProvider).series.single;
        b
            .read(contentStateProvider.notifier)
            .updateSeries(series.copyWith(name: 'B saved this'));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();

        expect(server.files['data/series.json'], contains('B saved this'));
        expect(server.files[firstContent], contains('A saved this'));
        expect(server.attempts, isNot(contains(firstContent)));
        expect(b.read(isDirtyProvider), isFalse);
        expect(b.read(saveStatusProvider), SaveStatus.saved);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        a.dispose();
        b.dispose();
        await tester.pump(const Duration(seconds: 5));
      }
    },
  );
}
