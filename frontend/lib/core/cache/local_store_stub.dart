final Map<String, String> _memStore = {};

String? readLocalStore(String key) => _memStore[key];

void writeLocalStore(String key, String value) {
  _memStore[key] = value;
}

void removeLocalStore(String key) {
  _memStore.remove(key);
}
