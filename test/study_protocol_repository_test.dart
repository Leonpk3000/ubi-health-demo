import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/study_protocol.dart';
import 'package:ubi_health_lt/study_protocol_repository.dart';

StudyProtocol testProtocol({
  required String version,
  required List<int> times,
  DateTime? effectiveFrom,
}) => StudyProtocol(
  requiredTimes: times,
  responseWindowMinutes: 30,
  protocolVersion: version,
  enabled: true,
  updatedAt: null,
  effectiveFrom: effectiveFrom,
);

class TestFirestoreRepository extends FirestoreStudyProtocolRepository {
  TestFirestoreRepository({required super.cache});

  StudyProtocol? remote;
  Object? failure;

  @override
  Future<StudyProtocol?> fetchRemote() async {
    if (failure != null) throw failure!;
    return remote;
  }
}

class MemoryProtocolCache implements StudyProtocolCache {
  Map<String, dynamic>? value;

  @override
  Future<Map<String, dynamic>?> read() async => value;

  @override
  Future<void> write(Map<String, dynamic> data) async => value = data;
}

void main() {
  test('Firestore map is converted into a validated protocol model', () {
    final protocol = StudyProtocol.fromMap({
      'required_times': ['08:15', '13:30', '19:45'],
      'response_window_minutes': 45,
      'protocol_version': 'EMA-2',
      'enabled': true,
      'updated_at': '2026-09-11T10:00:00Z',
      'effective_from': '2026-09-12T00:00:00Z',
    });

    expect(protocol.requiredTimes, [495, 810, 1185]);
    expect(protocol.responseWindow.inMinutes, 45);
    expect(protocol.protocolVersion, 'EMA-2');
  });

  test(
    'last remote protocol remains available after an offline sync',
    () async {
      final repository = TestFirestoreRepository(cache: MemoryProtocolCache())
        ..remote = testProtocol(version: 'V1', times: [480, 780, 1140]);
      final first = await repository.sync(
        current: null,
        now: DateTime(2026, 9, 11),
      );
      expect(first.protocol?.protocolVersion, 'V1');

      repository
        ..remote = null
        ..failure = StateError('offline');
      final offline = await repository.sync(
        current: first.protocol,
        now: DateTime(2026, 9, 11, 12),
      );

      expect(offline.fromRemote, isFalse);
      expect(offline.protocol?.requiredTimes, [480, 780, 1140]);
      expect(
        (await repository.loadCached(now: DateTime(2026, 9, 11)))
            ?.protocolVersion,
        'V1',
      );
    },
  );

  test(
    'future protocol is cached and promoted on its effective date',
    () async {
      final repository = TestFirestoreRepository(cache: MemoryProtocolCache())
        ..remote = testProtocol(version: 'V1', times: [480, 780, 1140]);
      final active = await repository.sync(
        current: null,
        now: DateTime(2026, 9, 11),
      );
      repository.remote = testProtocol(
        version: 'V2',
        times: [540, 840, 1200],
        effectiveFrom: DateTime(2026, 9, 13),
      );

      final staged = await repository.sync(
        current: active.protocol,
        now: DateTime(2026, 9, 12),
      );
      expect(staged.protocol?.protocolVersion, 'V1');
      expect(staged.pendingProtocol?.protocolVersion, 'V2');

      final promoted = await repository.loadCached(now: DateTime(2026, 9, 13));
      expect(promoted?.protocolVersion, 'V2');
      expect(promoted?.requiredTimes, [540, 840, 1200]);
    },
  );

  test('a withdrawn future protocol is removed from the cache', () async {
    final repository = TestFirestoreRepository(cache: MemoryProtocolCache())
      ..remote = testProtocol(version: 'V1', times: [480, 780, 1140]);
    final active = await repository.sync(
      current: null,
      now: DateTime(2026, 9, 11),
    );
    repository.remote = testProtocol(
      version: 'V2',
      times: [540, 840, 1200],
      effectiveFrom: DateTime(2026, 9, 13),
    );
    final staged = await repository.sync(
      current: active.protocol,
      now: DateTime(2026, 9, 12),
    );
    expect(staged.pendingProtocol?.protocolVersion, 'V2');

    repository.remote = active.protocol;
    final withdrawn = await repository.sync(
      current: active.protocol,
      now: DateTime(2026, 9, 12, 12),
    );

    expect(withdrawn.pendingProtocol, isNull);
    expect(
      (await repository.loadCached(now: DateTime(2026, 9, 14)))
          ?.protocolVersion,
      'V1',
    );
  });
}
