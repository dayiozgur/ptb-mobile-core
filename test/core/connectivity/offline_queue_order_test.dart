import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/offline_queue_harness.dart';

/// A technician works on one record without a connection for hours: the writes
/// go out in their order, a weak connection never uses up their attempts, and
/// what the server refuses is told with what was typed. Test data is tagged
/// `[AI-TEST]`.
void main() {
  final h = OfflineQueueHarness();
  late List<String> sent;
  // What the server does with a write, by its name. Default: it is stored.
  late Map<String, Object> answer;

  setUp(() {
    sent = [];
    answer = {};
    return h.setUp(
      as: const QueueOwner('me', 't1'),
      handlers: (s) => s.registerHandler('w', (op) async {
        final name = op.data['name'] as String;
        final a = answer[name];
        if (a is Future<void>) await a;
        if (a is Exception) throw a;
        sent.add(name);
        return true;
      }),
    );
  });
  tearDown(h.tearDown);

  Future<PendingOperation> add(String name, {String? chain, String? typed}) =>
      h.sync.addOperation(
        type: PendingOperationType.create,
        entityType: 'w',
        entityId: 'rec',
        data: {'name': name},
        chain: chain,
        typed: typed,
      );

  test('a write typed while another is being sent is sent right after it',
      () async {
    final gate = Completer<void>();
    answer['slow'] = gate.future;
    h.online = true;
    await add('slow');
    await add('next');
    final both = h.sync.operationCompletedStream.take(2).drain<void>();
    gate.complete();
    await both.timeout(const Duration(seconds: 5));
    expect(sent, ['slow', 'next']);
  });

  test('no answer of the server is not a failed attempt: it never gives up',
      () async {
    answer['a'] = const SocketException('captive portal');
    await add('a');
    for (var i = 0; i < 6; i++) {
      await h.reconnect();
    }
    expect(await h.sync.getDeadLetteredOperations(), isEmpty);
    answer.clear();
    await h.reconnect();
    expect(sent, ['a']);
  });

  group('one record after the other', () {
    test('a write that does not go through holds what comes after it',
        () async {
      await add('a1', chain: 'A');
      await add('a2', chain: 'A');
      await add('b1', chain: 'B');
      await add('free');
      answer['a1'] = Exception('500');
      await h.reconnect();
      expect(sent, ['b1', 'free']);
      expect([
        for (final op in await h.sync.pendingInChain('A'))
          (op.data['name'], op.retryCount),
      ], [('a1', 1), ('a2', 0)], reason: 'waiting costs no attempt');

      // Before its next attempt is due nothing of the chain is sent, not even
      // by the pass a new write starts.
      final free2 = h.sync.operationCompletedStream.first;
      await add('a3', chain: 'A');
      await add('free 2');
      await free2.timeout(const Duration(seconds: 5));
      await pumpEventQueue();
      expect(sent, ['b1', 'free', 'free 2']);

      answer.clear();
      h.now = h.now.add(const Duration(minutes: 1));
      await h.sync.syncPendingOperations(dueOnly: true);
      expect(sent.sublist(3), ['a1', 'a2', 'a3']);
    });

    test('one that has given up still holds them; discarding it lets them go',
        () async {
      final a1 = await add('a1', chain: 'A');
      await add('a2', chain: 'A');
      answer['a1'] = Exception('500');
      for (var i = 0; i < 4; i++) {
        await h.reconnect();
      }
      expect((await h.sync.getDeadLetteredOperations()).single.id, a1.id);
      expect(sent, isEmpty);
      final next = h.sync.operationCompletedStream.first;
      await h.sync.removeOperation(a1.id);
      await next.timeout(const Duration(seconds: 5));
      expect(sent, ['a2']);
    });

    test('a refused one leaves the chain; the next is judged by itself',
        () async {
      await add('a1', chain: 'A');
      await add('a2', chain: 'A');
      answer['a1'] = const OfflineWriteRejected(OperationRejection.conflict);
      await h.reconnect();
      expect(sent, ['a2']);
      expect(h.sync.takeUnseenRejections().single.operation.data['name'], 'a1');
    });

    test('the order of entry, also when the clock was set back', () async {
      await add('first', chain: 'A');
      await add('same tick', chain: 'A');
      h.now = h.now.subtract(const Duration(hours: 3));
      await add('clock back', chain: 'A');
      await h.restart();
      await h.reconnect();
      expect(sent, ['first', 'same tick', 'clock back']);
    });

    test('the write that is being sent still counts as part of its chain',
        () async {
      final gate = Completer<void>();
      answer['a1'] = gate.future;
      h.online = true;
      await add('a1', chain: 'A');
      await pumpEventQueue();
      expect(await h.sync.getPendingOperations(), isEmpty);
      expect(await h.sync.pendingInChain('A'), hasLength(1));
      gate.complete();
      await h.sync.operationCompletedStream.first;
    });
  });

  group('what was typed', () {
    Future<void> refuse(String name, {String? typed}) async {
      await add(name, typed: typed);
      answer[name] = const OfflineWriteRejected(OperationRejection.denied,
          messageKey: 'x.y', fallback: 'Refused {{code}}', params: {'code': 7});
      await h.reconnect();
      h.online = false;
    }

    test('stays on the phone until it was read, over a restart', () async {
      await refuse('n', typed: '[AI-TEST] belt replaced');
      await h.restart(); // closed before anybody saw the notice
      expect(await h.sync.pendingCount, 0);
      await h.reconnect();
      expect(sent, isEmpty, reason: 'refused = never sent again');
      final told = h.sync.takeUnseenRejections().single;
      expect(told.typed, '[AI-TEST] belt replaced');
      expect(told.message, 'Refused 7');
      expect(told.reason, OperationRejection.denied);
      expect(h.sync.takeUnseenRejections(), isEmpty, reason: 'told once');

      await h.sync.dismissRejection(told.operation.id);
      await h.restart();
      expect(h.sync.takeUnseenRejections(), isEmpty);
    });

    test('a write without a text of its own is not kept', () async {
      await refuse('n');
      expect(h.sync.takeUnseenRejections(), hasLength(1));
      await h.restart();
      expect(h.sync.takeUnseenRejections(), isEmpty);
    });

    test('is never shown to the next person on this phone', () async {
      await refuse('n', typed: '[AI-TEST] private');
      h.owner = const QueueOwner('you', 't1');
      expect(h.sync.takeUnseenRejections(), isEmpty);
      await h.restart();
      expect(h.sync.takeUnseenRejections(), isEmpty);
      h.owner = const QueueOwner('me', 't1');
      expect(h.sync.takeUnseenRejections(), hasLength(1));
    });

    test('goes with the queue when that is cleared', () async {
      await refuse('n', typed: '[AI-TEST] cleared');
      await h.sync.clearAllOperations();
      expect(h.sync.takeUnseenRejections(), isEmpty);
      await h.restart();
      expect(h.sync.takeUnseenRejections(), isEmpty);
    });

    test('is dropped after thirty days', () async {
      await refuse('n', typed: '[AI-TEST] old');
      h.now = h.now.add(const Duration(days: 31));
      await h.restart();
      expect(h.sync.takeUnseenRejections(), isEmpty);
    });
  });
}
