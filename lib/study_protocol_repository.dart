import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ema_data.dart';
import 'firebase_config.dart';
import 'study_protocol.dart';

class ProtocolSyncResult {
  const ProtocolSyncResult({
    required this.protocol,
    required this.changed,
    required this.fromRemote,
    this.pendingProtocol,
    this.error,
  });

  final StudyProtocol? protocol;
  final bool changed;
  final bool fromRemote;
  final StudyProtocol? pendingProtocol;
  final Object? error;
}

/// Read/write boundary for the single `study_protocol/current` document.
///
/// The participant controller only calls [loadCached] and [sync]. The admin
/// dashboard calls [saveCurrent], whose authorization is enforced by Firestore
/// Security Rules and researcher/admin custom claims.
abstract class StudyProtocolRepository {
  Future<StudyProtocol?> loadCached({required DateTime now});

  Future<ProtocolSyncResult> sync({
    required StudyProtocol? current,
    required DateTime now,
  });

  Future<StudyProtocol?> fetchRemote();

  Future<void> saveCurrent(StudyProtocol protocol);
}

abstract class StudyProtocolCache {
  Future<Map<String, dynamic>?> read();
  Future<void> write(Map<String, dynamic> data);
}

class SharedPreferencesStudyProtocolCache implements StudyProtocolCache {
  SharedPreferencesStudyProtocolCache({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  static const key = 'ubi_study_protocol_cache_v1';
  final SharedPreferencesAsync _preferences;

  @override
  Future<Map<String, dynamic>?> read() async {
    final encoded = await _preferences.getString(key);
    return encoded == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(encoded) as Map);
  }

  @override
  Future<void> write(Map<String, dynamic> data) =>
      _preferences.setString(key, jsonEncode(data));
}

class FirestoreStudyProtocolRepository implements StudyProtocolRepository {
  FirestoreStudyProtocolRepository({StudyProtocolCache? cache})
    : _cache = cache ?? SharedPreferencesStudyProtocolCache();

  static const collection = 'study_protocol';
  static const document = 'current';

  final StudyProtocolCache _cache;
  FirebaseFirestore? _firestore;
  FirebaseAuth? _auth;

  Future<void> _initializeFirebase({required bool participant}) async {
    await FirebaseConfig.ensureInitialized();
    _firestore ??= FirebaseFirestore.instance;
    _auth ??= FirebaseAuth.instance;
    if (participant && _auth!.currentUser == null) {
      await _auth!.signInAnonymously();
    }
  }

  Future<_ProtocolCacheState> _readState() async {
    final data = await _cache.read();
    if (data == null) return const _ProtocolCacheState();
    try {
      return _ProtocolCacheState(
        active: data['active'] == null
            ? null
            : StudyProtocol.fromMap(
                Map<String, dynamic>.from(data['active'] as Map),
              ),
        pending: data['pending'] == null
            ? null
            : StudyProtocol.fromMap(
                Map<String, dynamic>.from(data['pending'] as Map),
              ),
      );
    } catch (_) {
      return const _ProtocolCacheState();
    }
  }

  Future<void> _writeState(_ProtocolCacheState state) => _cache.write({
    'active': state.active?.toCacheJson(),
    'pending': state.pending?.toCacheJson(),
  });

  Future<_ProtocolCacheState> _promoteIfEffective(
    _ProtocolCacheState state,
    DateTime now,
  ) async {
    final pending = state.pending;
    if (pending == null || !pending.isEffectiveAt(now)) return state;
    final promoted = _ProtocolCacheState(active: pending);
    await _writeState(promoted);
    return promoted;
  }

  @override
  Future<StudyProtocol?> loadCached({required DateTime now}) async {
    final state = await _promoteIfEffective(await _readState(), now);
    return state.active;
  }

  @override
  Future<ProtocolSyncResult> sync({
    required StudyProtocol? current,
    required DateTime now,
  }) async {
    var state = await _promoteIfEffective(await _readState(), now);
    var fallback = state.active ?? current;
    try {
      final remote = await fetchRemote();
      if (remote == null) {
        throw StateError('The study_protocol/current document does not exist.');
      }

      if (remote.protocolVersion == fallback?.protocolVersion) {
        // The server has returned to the active version, so any previously
        // staged future protocol has been withdrawn by the study team.
        if (state.pending != null) {
          state = _ProtocolCacheState(active: fallback);
          await _writeState(state);
        }
        return ProtocolSyncResult(
          protocol: fallback,
          changed: current?.protocolVersion != fallback?.protocolVersion,
          fromRemote: true,
        );
      }

      if (!remote.isEffectiveAt(now)) {
        state = _ProtocolCacheState(active: fallback, pending: remote);
        await _writeState(state);
        return ProtocolSyncResult(
          protocol: fallback,
          changed: current?.protocolVersion != fallback?.protocolVersion,
          fromRemote: true,
          pendingProtocol: remote,
        );
      }

      state = _ProtocolCacheState(active: remote);
      await _writeState(state);
      fallback = remote;
      return ProtocolSyncResult(
        protocol: remote,
        changed: current?.protocolVersion != remote.protocolVersion,
        fromRemote: true,
      );
    } catch (error) {
      return ProtocolSyncResult(
        protocol: fallback,
        changed: current?.protocolVersion != fallback?.protocolVersion,
        fromRemote: false,
        pendingProtocol: state.pending,
        error: error,
      );
    }
  }

  @override
  Future<StudyProtocol?> fetchRemote() async {
    await _initializeFirebase(participant: true);
    final snapshot = await _firestore!
        .collection(collection)
        .doc(document)
        .get(const GetOptions(source: Source.server));
    final data = snapshot.data();
    return data == null ? null : StudyProtocol.fromMap(data);
  }

  @override
  Future<void> saveCurrent(StudyProtocol protocol) async {
    await _initializeFirebase(participant: false);
    if (_auth!.currentUser == null || _auth!.currentUser!.isAnonymous) {
      throw StateError('A researcher account is required to save a protocol.');
    }
    await _firestore!.collection(collection).doc(document).set({
      'required_times': protocol.requiredTimes.map(minuteLabel).toList(),
      'response_window_minutes': protocol.responseWindowMinutes,
      'protocol_version': protocol.protocolVersion,
      'enabled': protocol.enabled,
      'updated_at': FieldValue.serverTimestamp(),
      'effective_from': protocol.effectiveFrom == null
          ? null
          : Timestamp.fromDate(protocol.effectiveFrom!),
    });
  }
}

class _ProtocolCacheState {
  const _ProtocolCacheState({this.active, this.pending});
  final StudyProtocol? active;
  final StudyProtocol? pending;
}
