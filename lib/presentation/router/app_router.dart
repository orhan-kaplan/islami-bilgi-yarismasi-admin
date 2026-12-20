import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auto_load_providers.dart';
import '../providers/auto_save_providers.dart';
import '../providers/connectivity_providers.dart';
import '../providers/content_providers.dart';
import '../providers/feedback_content_providers.dart';
import '../providers/game_config_providers.dart';
import '../providers/history_providers.dart';
import '../providers/reconnect_gate_provider.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/explorer/content_explorer_screen.dart';
import '../screens/assets/assets_screen.dart';
import '../screens/feedback/feedback_screen.dart';
import '../screens/game_config/game_config_screen.dart';
import '../screens/hadiths/hadiths_screen.dart';
import '../screens/rewards/rewards_screen.dart';
import '../screens/validation/validation_report_screen.dart';
import '../providers/save_failure_providers.dart';
import '../widgets/shared/beforeunload_guard.dart';
import '../widgets/shared/save_export_actions.dart';
import '../widgets/shortcuts/app_shortcuts.dart';
import '../widgets/shortcuts/shortcuts_help_dialog.dart';

// ---------------------------------------------------------------------------
// App Shell — wraps all screens with a NavigationRail on the left.
// ---------------------------------------------------------------------------

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

enum _ReconnectChoice { save, reload }

class _AppShellState extends ConsumerState<AppShell> {
  Future<void> _showReconnectionDialog() async {
    final gate = ref.read(reconnectGateProvider.notifier);
    if (gate.state == ReconnectGate.deciding ||
        gate.state == ReconnectGate.reloading) {
      return;
    }
    gate.state = ReconnectGate.deciding;
    final choice = await showDialog<_ReconnectChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => AlertDialog(
        title: const Text('Server Reconnected'),
        content: const Text(
          'You have unsaved changes. Dismiss keeps auto-save paused '
          'until you save manually.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Dismiss'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, _ReconnectChoice.reload),
            child: const Text('Reload from Server'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, _ReconnectChoice.save),
            child: const Text('Save to Server'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == null) {
      gate.state = ReconnectGate.dismissed;
      return;
    }
    if (choice == _ReconnectChoice.save) {
      gate.state = ReconnectGate.open;
      await saveAllToServerWithFeedback(
        context,
        ref,
        startMessage: 'Saving changes to server...',
      );
      return;
    }

    gate.state = ReconnectGate.reloading;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Reloading content from server...'),
        duration: Duration(seconds: 2),
      ),
    );
    await Future.wait([
      ref.read(autoLoadProvider.notifier).performAutoLoad(force: true),
      ref.read(feedbackLoadProvider.notifier).performLoad(force: true),
      ref.read(gameConfigLoadProvider.notifier).performLoad(force: true),
    ]);
    if (!mounted) return;
    final failed = ref.read(autoLoadProvider) != AutoLoadStatus.loaded ||
        ref.read(feedbackLoadProvider) == FeedbackLoadStatus.failed ||
        ref.read(gameConfigLoadProvider) == GameConfigLoadStatus.failed;
    gate.state = failed ? ReconnectGate.dismissed : ReconnectGate.open;
    if (failed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Reload incomplete. Auto-save remains paused.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDirty = ref.watch(hasUnsavedWorkProvider);
    final connectivity = ref.watch(serverConnectivityProvider);
    final isConnected = connectivity == ServerConnectivity.connected;
    // Kayıt hatası hiçbir yerde görünmüyordu: validasyon nedeniyle bloklanan
    // ya da sunucunun reddettiği bir yazım sessizce kayboluyordu.
    final hasSaveError = ref.watch(hasSaveErrorProvider);
    final saveFailures = ref.watch(saveFailuresProvider);

    // Listen for connectivity state changes and show snackbar notifications.
    ref.listen<ServerConnectivity>(serverConnectivityProvider, (previous, next) {
      if (previous == null) return;
      if (previous == next) return;

      if (next == ServerConnectivity.connected &&
          previous == ServerConnectivity.disconnected) {
        // Reconnected — check for unsaved changes
        final hasLocalWork = ref.read(hasUnsavedWorkProvider) ||
            ref.read(hasUnsyncedLocalSessionProvider);
        if (hasLocalWork) {
          _showReconnectionDialog();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Asset server connected'),
              duration: Duration(seconds: 3),
            ),
          );
        }
      } else {
        // Disconnected
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Asset server disconnected'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    });

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: widget.navigationShell.currentIndex,
            onDestinationSelected: (index) {
              widget.navigationShell.goBranch(
                index,
                initialLocation: index == widget.navigationShell.currentIndex,
              );
            },
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: _ConnectivityIndicator(isConnected: isConnected),
            ),
            trailing: (isDirty || hasSaveError)
                ? Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Tooltip(
                          message: !hasSaveError
                              ? 'Unsaved changes'
                              : saveFailures.isNotEmpty
                                  ? 'Save failed — changes are still only in '
                                      'this browser:\n'
                                      '${describeSaveFailures(saveFailures)}'
                                  : 'Save failed — changes are still only in '
                                      'this browser. Check the Validation '
                                      'screen for content errors; if none '
                                      'are listed, it is a connection or '
                                      'server problem.',
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color:
                                  hasSaveError ? Colors.red : Colors.orange,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : null,
            destinations: const [
              NavigationRailDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home),
                label: Text('Dashboard'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.account_tree_outlined),
                selectedIcon: Icon(Icons.account_tree),
                label: Text('Explorer'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.emoji_events_outlined),
                selectedIcon: Icon(Icons.emoji_events),
                label: Text('Rewards'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.menu_book_outlined),
                selectedIcon: Icon(Icons.menu_book),
                label: Text('Hadiths'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.image_outlined),
                selectedIcon: Icon(Icons.image),
                label: Text('Assets'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.feedback_outlined),
                selectedIcon: Icon(Icons.feedback),
                label: Text('Feedback'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.sports_esports_outlined),
                selectedIcon: Icon(Icons.sports_esports),
                label: Text('Game'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.verified_outlined),
                selectedIcon: Icon(Icons.verified),
                label: Text('Validation'),
              ),
            ],
          ),
          const VerticalDivider(thickness: 1, width: 1),
          Expanded(child: widget.navigationShell),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Connectivity Indicator — green/red dot showing server status.
// ---------------------------------------------------------------------------

class _ConnectivityIndicator extends StatelessWidget {
  const _ConnectivityIndicator({required this.isConnected});

  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    if (isConnected) {
      return Tooltip(
        message: 'Asset server connected',
        child: Container(
          width: 10,
          height: 10,
          decoration: const BoxDecoration(
            color: Colors.green,
            shape: BoxShape.circle,
          ),
        ),
      );
    }

    return Tooltip(
      message: 'Server disconnected. ZIP import/export available as fallback.',
      child: Container(
        width: 10,
        height: 10,
        decoration: const BoxDecoration(
          color: Colors.red,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Router Provider
// ---------------------------------------------------------------------------

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return Consumer(
            builder: (context, ref, _) {
              // Ctrl/Cmd+E must always produce a ZIP, regardless of server
              // connectivity — Ctrl/Cmd+S is the connectivity-aware shortcut.
              void exportZip() => exportZipDownload(context, ref);

              return BeforeUnloadGuard(
                child: AppShortcuts(
                  isSearchScreenActive: navigationShell.currentIndex == 1,
                  onUndo: () {
                    final current = ref.read(contentStateProvider);
                    final restored =
                        ref.read(historyProvider.notifier).undo(current);
                    if (restored != null) {
                      ref
                          .read(contentStateProvider.notifier)
                          .importContent(restored);
                    }
                  },
                  onRedo: () {
                    final current = ref.read(contentStateProvider);
                    final restored =
                        ref.read(historyProvider.notifier).redo(current);
                    if (restored != null) {
                      ref
                          .read(contentStateProvider.notifier)
                          .importContent(restored);
                    }
                  },
                  onExport: () {
                    final isConnected =
                        ref.read(isServerConnectedProvider);

                    if (isConnected) {
                      // Connected: write everything to the server; the
                      // session counts as synced only once that succeeded.
                      saveAllToServerWithFeedback(context, ref);
                    } else {
                      // Disconnected: ZIP export (existing behavior)
                      exportZip();
                    }
                  },
                  onExportZip: exportZip,
                  onFocusSearch: () => focusExplorerSearch(ref),
                  onPreviewJson: () => toggleExplorerJson(ref),
                  onShowHelp: () => showShortcutsHelpDialog(context),
                  child: AppShell(navigationShell: navigationShell),
                ),
              );
            },
          );
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/explorer',
                builder: (context, state) => const ContentExplorerScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/rewards',
                builder: (context, state) => const RewardsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/hadiths',
                builder: (context, state) => const HadithsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/assets',
                builder: (context, state) => const AssetsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/feedback',
                builder: (context, state) => const FeedbackScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/game-config',
                builder: (context, state) => const GameConfigScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/validation',
                builder: (context, state) => const ValidationReportScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
