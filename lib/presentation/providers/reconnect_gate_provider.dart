import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ReconnectGate { open, deciding, dismissed, reloading }

final reconnectGateProvider = StateProvider((ref) => ReconnectGate.open);
