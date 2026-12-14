// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

final Map<String, String> _memFallback = {};

String? readLocalStore(String key) {
  if (_memFallback.containsKey(key)) return _memFallback[key];
  try {
    return html.window.localStorage[key];
  } catch (_) {
    return null;
  }
}

void writeLocalStore(String key, String value) {
  _memFallback[key] = value;
  try {
    html.window.localStorage[key] = value;
  } catch (_) {
    // Ignore storage quota errors (e.g. if Base64 images exceed 5MB localStorage)
  }
}

void removeLocalStore(String key) {
  _memFallback.remove(key);
  try {
    html.window.localStorage.remove(key);
  } catch (_) {}
}
