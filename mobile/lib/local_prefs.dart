import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 기기 로컬 저장소 추상화(테스트에서는 메모리 구현체로 교체 가능).
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// 비민감 UI 설정·최근 검색·최근 본 글·임시저장용 경량 로컬 저장소.
/// Keystore/Keychain 복호화 비용을 없애 콜드 스타트와 화면 반응을 빠르게 한다.
class SharedPrefsKeyValueStore implements KeyValueStore {
  SharedPrefsKeyValueStore(this._prefs);

  final SharedPreferences _prefs;

  @override
  Future<String?> read(String key) async {
    try {
      return _prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _prefs.setString(key, value);
    } catch (_) {
      // 무시
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _prefs.remove(key);
    } catch (_) {
      // 무시
    }
  }
}

class SecureKeyValueStore implements KeyValueStore {
  SecureKeyValueStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {
      // 테스트·플랫폼 미지원 환경에서는 조용히 무시한다.
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {
      // 무시
    }
  }
}

class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);
}

/// 홈 "최근 본 교재" 레일에 표시할 최소 요약 정보.
class RecentPost {
  const RecentPost({
    required this.id,
    required this.title,
    required this.price,
    this.thumbnailUrl,
  });

  final int id;
  final String title;
  final int price;
  final String? thumbnailUrl;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'price': price,
        if (thumbnailUrl != null) 'thumbnail_url': thumbnailUrl,
      };

  factory RecentPost.fromJson(Map<String, dynamic> json) => RecentPost(
        id: json['id'] as int,
        title: json['title'] as String,
        price: json['price'] as int,
        thumbnailUrl: json['thumbnail_url'] as String?,
      );
}

/// 최근 검색어, 최근 본 교재, 글쓰기 임시저장 초안을 관리한다.
class LocalPrefs extends ChangeNotifier {
  LocalPrefs(this._store);

  static const _searchesKey = 'campus_books.recent_searches.v1';
  static const _recentPostsKey = 'campus_books.recent_posts.v1';
  static const _draftKey = 'campus_books.post_draft.v1';
  static const _maxItems = 8;

  final KeyValueStore _store;
  List<String> _recentSearches = const [];
  List<RecentPost> _recentPosts = const [];
  bool _loaded = false;

  List<String> get recentSearches => _recentSearches;
  List<RecentPost> get recentPosts => _recentPosts;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final rawSearches = await _store.read(_searchesKey);
    if (rawSearches != null) {
      try {
        _recentSearches = (jsonDecode(rawSearches) as List).cast<String>();
      } catch (_) {}
    }
    final rawPosts = await _store.read(_recentPostsKey);
    if (rawPosts != null) {
      try {
        _recentPosts = [
          for (final item in (jsonDecode(rawPosts) as List).cast<Map<String, dynamic>>())
            RecentPost.fromJson(item),
        ];
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> addSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    await ensureLoaded();
    final next = [trimmed, ..._recentSearches.where((s) => s != trimmed)].take(_maxItems).toList();
    _recentSearches = next;
    notifyListeners();
    await _store.write(_searchesKey, jsonEncode(next));
  }

  Future<void> removeSearch(String query) async {
    await ensureLoaded();
    _recentSearches = _recentSearches.where((s) => s != query).toList();
    notifyListeners();
    await _store.write(_searchesKey, jsonEncode(_recentSearches));
  }

  Future<void> clearSearches() async {
    _recentSearches = const [];
    notifyListeners();
    await _store.delete(_searchesKey);
  }

  Future<void> recordViewedPost(RecentPost post) async {
    await ensureLoaded();
    final next = [post, ..._recentPosts.where((p) => p.id != post.id)].take(_maxItems).toList();
    _recentPosts = next;
    notifyListeners();
    await _store.write(_recentPostsKey, jsonEncode([for (final p in next) p.toJson()]));
  }

  Future<Map<String, dynamic>?> loadDraft() async {
    final raw = await _store.read(_draftKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveDraft(Map<String, dynamic> draft) async {
    await _store.write(_draftKey, jsonEncode(draft));
  }

  Future<void> clearDraft() async {
    await _store.delete(_draftKey);
  }

  static const _locationKey = 'campus_books_location_v1';
  static const _radiusKey = 'campus_books_radius_km_v1';

  Future<Map<String, dynamic>?> loadLocation() async {
    final raw = await _store.read(_locationKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLocation(Map<String, dynamic>? loc) async {
    if (loc == null) {
      await _store.delete(_locationKey);
    } else {
      await _store.write(_locationKey, jsonEncode(loc));
    }
  }

  Future<double?> loadRadiusKm() async {
    final raw = await _store.read(_radiusKey);
    if (raw == null || raw.isEmpty) return null;
    final parsed = double.tryParse(raw);
    return (parsed == 2 || parsed == 5 || parsed == 10) ? parsed : null;
  }

  Future<void> saveRadiusKm(double? radiusKm) async {
    if (radiusKm == null) {
      await _store.delete(_radiusKey);
    } else {
      await _store.write(_radiusKey, radiusKm.toStringAsFixed(0));
    }
  }
}
