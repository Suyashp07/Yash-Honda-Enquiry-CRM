import 'dart:convert';
import 'package:dio/dio.dart';
import 'local_store.dart';

/// Shared in-memory + browser localStorage cache for heavy vehicle/accessory/master data.
/// Uses stale-while-revalidate so switching between Build My Honda & Enquiry Form is instant.
class CatalogCache {
  CatalogCache._();
  static final CatalogCache instance = CatalogCache._();

  static const _bootstrapKey = 'yh_crm_bootstrap_v1';
  static const _enquiryBundleKey = 'yh_crm_enquiry_bundle_v1';
  static const Duration _ttl = Duration(minutes: 15);

  Map<String, dynamic>? _bootstrapMem;
  DateTime? _bootstrapAt;

  Map<String, dynamic>? _enquiryBundleMem;
  DateTime? _enquiryBundleAt;

  bool _isFresh(DateTime? at) =>
      at != null && DateTime.now().difference(at) < _ttl;

  /// Returns cached bootstrap immediately if available, or fetches from network.
  /// If [onBackgroundRefresh] is provided and cached data was returned, refreshes silently.
  Future<Map<String, dynamic>> getConfiguratorBootstrap(
    Dio dio, {
    void Function(Map<String, dynamic> fresh)? onBackgroundRefresh,
  }) async {
    final cached = _readBootstrapCache();
    if (cached != null) {
      if (!_isFresh(_bootstrapAt) || onBackgroundRefresh != null) {
        _fetchAndStoreBootstrap(dio).then((fresh) {
          if (fresh != null && onBackgroundRefresh != null) {
            onBackgroundRefresh(fresh);
          }
        }).catchError((_) {});
      }
      return cached;
    }
    final fresh = await _fetchAndStoreBootstrap(dio);
    return fresh ?? {};
  }

  Map<String, dynamic>? _readBootstrapCache() {
    if (_bootstrapMem != null) return _bootstrapMem;
    final raw = readLocalStore(_bootstrapKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final ts = decoded['ts'] as int?;
      final data = decoded['data'] as Map<String, dynamic>?;
      if (data == null) return null;
      _bootstrapMem = data;
      _bootstrapAt = ts != null
          ? DateTime.fromMillisecondsSinceEpoch(ts)
          : DateTime.fromMillisecondsSinceEpoch(0);
      return data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchAndStoreBootstrap(Dio dio) async {
    final results = await Future.wait([
      dio.get('/vehicles/configurator-bootstrap').catchError((_) => Response(
          requestOptions: RequestOptions(path: ''), statusCode: 500)),
      dio.get('/accessories').catchError((_) => Response(
          requestOptions: RequestOptions(path: ''), statusCode: 500)),
    ]);

    Map<String, dynamic> data;
    if (results[0].statusCode == 200 && results[0].data is Map) {
      data = Map<String, dynamic>.from(results[0].data as Map);
      if ((data['accessories'] as List? ?? []).isEmpty &&
          results[1].statusCode == 200 &&
          results[1].data is List) {
        data['accessories'] = results[1].data;
      }
    } else {
      final fallbackResults = await Future.wait([
        dio.get('/vehicles').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
        dio.get('/accessories').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
        dio.get('/financiers').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
        dio.get('/branches').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
        dio.get('/vehicles/colours').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
        dio.get('/lead-sources').catchError((_) => Response(
            requestOptions: RequestOptions(path: ''), data: [])),
      ]);
      data = {
        'vehicles': fallbackResults[0].data is List ? fallbackResults[0].data : [],
        'accessories':
            fallbackResults[1].data is List ? fallbackResults[1].data : [],
        'financiers':
            fallbackResults[2].data is List ? fallbackResults[2].data : [],
        'branches': fallbackResults[3].data is List ? fallbackResults[3].data : [],
        'colours': fallbackResults[4].data is List ? fallbackResults[4].data : [],
        'leadSources':
            fallbackResults[5].data is List ? fallbackResults[5].data : [],
      };
    }

    _bootstrapMem = data;
    _bootstrapAt = DateTime.now();
    try {
      writeLocalStore(
        _bootstrapKey,
        jsonEncode({'ts': _bootstrapAt!.millisecondsSinceEpoch, 'data': data}),
      );
    } catch (_) {}
    return data;
  }

  /// Cached master bundle for Enquiry Form (CustomizeScreen).
  Future<Map<String, dynamic>> getEnquiryMasterBundle(
    Dio dio, {
    void Function(Map<String, dynamic> fresh)? onBackgroundRefresh,
  }) async {
    final cached = _readEnquiryBundleCache();
    if (cached != null) {
      if (!_isFresh(_enquiryBundleAt) || onBackgroundRefresh != null) {
        _fetchAndStoreEnquiryBundle(dio).then((fresh) {
          if (fresh != null && onBackgroundRefresh != null) {
            onBackgroundRefresh(fresh);
          }
        }).catchError((_) {});
      }
      return cached;
    }
    return await _fetchAndStoreEnquiryBundle(dio) ?? {};
  }

  Map<String, dynamic>? _readEnquiryBundleCache() {
    if (_enquiryBundleMem != null) return _enquiryBundleMem;
    final raw = readLocalStore(_enquiryBundleKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final ts = decoded['ts'] as int?;
      final data = decoded['data'] as Map<String, dynamic>?;
      if (data == null) return null;
      _enquiryBundleMem = data;
      _enquiryBundleAt = ts != null
          ? DateTime.fromMillisecondsSinceEpoch(ts)
          : DateTime.fromMillisecondsSinceEpoch(0);
      return data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchAndStoreEnquiryBundle(Dio dio) async {
    final results = await Future.wait<dynamic>([
      dio.get('/vehicles'),
      dio.get('/branches'),
      dio.get('/settings'),
      dio.get('/accessories'),
      dio.get('/financiers'),
      dio.get('/areas'),
      dio.get('/lead-sources'),
      dio.get('/users').catchError((_) => Response(
          requestOptions: RequestOptions(path: ''), data: [])),
    ]);

    final data = <String, dynamic>{
      'vehicles': results[0].data is List ? results[0].data : [],
      'branches': results[1].data is List ? results[1].data : [],
      'settings': results[2].data is Map ? results[2].data : <String, dynamic>{},
      'accessories': results[3].data is List ? results[3].data : [],
      'financiers': results[4].data is List ? results[4].data : [],
      'areas': results[5].data is List ? results[5].data : [],
      'leadSources': results[6].data is List ? results[6].data : [],
      'users': results[7].data is List ? results[7].data : [],
    };

    _enquiryBundleMem = data;
    _enquiryBundleAt = DateTime.now();
    try {
      writeLocalStore(
        _enquiryBundleKey,
        jsonEncode({'ts': _enquiryBundleAt!.millisecondsSinceEpoch, 'data': data}),
      );
    } catch (_) {}
    return data;
  }

  /// Call whenever Admin modifies vehicles, accessories, colours, branches, etc.
  void invalidate() {
    _bootstrapMem = null;
    _bootstrapAt = null;
    _enquiryBundleMem = null;
    _enquiryBundleAt = null;
    removeLocalStore(_bootstrapKey);
    removeLocalStore(_enquiryBundleKey);
  }
}
