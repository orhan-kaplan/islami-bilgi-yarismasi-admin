import 'package:web/web.dart' as web;

const _key = 'iby.admin.recent.v1';

String? readRecentIds() {
  try {
    return web.window.localStorage.getItem(_key);
  } catch (_) {
    // Browsers can deny storage access. Session history still works.
    return null;
  }
}

void writeRecentIds(String ids) {
  try {
    web.window.localStorage.setItem(_key, ids);
  } catch (_) {
    // Storage quotas and private browsing must never block editing.
  }
}
