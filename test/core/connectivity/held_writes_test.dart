import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart' hide StorageException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/offline_queue_harness.dart';

/// A write done now, or kept and done later: once, in its order, with its
/// file. Test data is tagged `[AI-TEST]`.
void main() {
  final h = OfflineQueueHarness();
  late HeldWrites writes;
  late List<(String, String)> server; // (id, note) as the server stored them
  late List<Uint8List?> files;
  Object? trouble; // thrown instead of storing
  var losesTheAnswer = false;

  Future<bool> send(PendingOperation op) async {
    if (trouble case final t?) throw t;
    final id = op.clientRequestId!;
    if (!server.any((r) => r.$1 == id)) {
      server.add((id, op.data['note'] as String));
      files.add(await HeldWrites.fileOf(op));
    }
    if (losesTheAnswer) throw const SocketException('lost on the way back');
    await HeldWrites.dropFile(op);
    return true;
  }

  setUp(() async {
    server = [];
    files = [];
    trouble = null;
    losesTheAnswer = false;
    await h.setUp(
      as: const QueueOwner('me', 't1'),
      handlers: (s) => s.registerHandler('note', send),
    );
    writes = HeldWrites(queue: h.sync, isOffline: () => h.connectivity.isOffline);
  });
  tearDown(h.tearDown);

  Future<bool> note(String text, {String chain = 'c', Uint8List? file}) =>
      writes.sendOrHold(
        kind: 'note',
        chain: chain,
        entityId: 'rec',
        data: {'note': text},
        typed: text,
        label: 'T-1',
        file: file,
        send: send,
      );
  List<String> notes() => [for (final r in server) r.$2];

  test('with a connection it is done now, nothing is kept', () async {
    h.online = true;
    expect(await note('a'), isFalse);
    expect(notes(), ['a']);
    expect(await h.sync.pendingCount, 0);
  });

  test('without one it is kept, and sent once when it is back', () async {
    expect(await note('a'), isTrue);
    expect(server, isEmpty);
    final op = (await h.sync.getPendingOperations()).single;
    expect((op.typed, op.data['label'], op.entityId), ('a', 'T-1', 'rec'));
    await h.reconnect();
    await h.reconnect();
    expect(notes(), ['a']);
  });

  test('the answer was lost: kept, and found there by its id', () async {
    h.online = true;
    losesTheAnswer = true;
    expect(await note('a'), isTrue);
    losesTheAnswer = false;
    await h.sync.syncPendingOperations();
    expect(notes(), ['a'], reason: 'one row, not two');
    expect(await h.sync.pendingCount, 0);
  });

  test('a write never overtakes an earlier one of its record', () async {
    await note('first');
    // The connection is back, the queue has not run yet.
    h.online = true;
    expect(await note('second'), isTrue);
    expect(await note('elsewhere', chain: 'other'), isFalse);
    await h.drained();
    expect(notes()..remove('elsewhere'), ['first', 'second']);
    expect(server, hasLength(3));
  });

  test('a refusal is said at once; nothing is kept', () async {
    h.online = true;
    trouble = const PostgrestException(message: 'no', code: '42501');
    await expectLater(note('a'), throwsA(isA<PostgrestException>()));
    expect(await h.sync.pendingCount, 0);
  });

  test('refused later: told once, with the text, without three attempts',
      () async {
    await note('a');
    trouble = const PostgrestException(message: 'wrong', code: '23514');
    await h.reconnect();
    final told = h.sync.takeUnseenRejections().single;
    expect((told.typed, told.reason), ('a', OperationRejection.invalid));
    expect(await h.sync.pendingCount, 0);
  });

  test('which answers are the last word', () {
    PostgrestException pg(String code) =>
        PostgrestException(message: 'x', code: code);
    for (final e in [
      pg('42501'),
      pg('23514'),
      pg('23503'),
      pg('22P02'),
      pg('55000'),
      pg('P0001'),
      const StorageException('too big', statusCode: '413'),
      const OfflineWriteRejected(OperationRejection.conflict),
    ]) {
      expect(isFinalRefusal(e), isTrue, reason: '$e');
    }
    for (final e in [
      const SocketException('x'),
      pg('57014'), // the statement took too long
      pg('40001'),
      pg('55P03'), // a lock was not free
      pg('PGRST301'), // the session has expired
      const StorageException('busy', statusCode: '429'),
      StateError('x'),
    ]) {
      expect(isFinalRefusal(e), isFalse, reason: '$e');
    }
  });

  group('files', () {
    final photo = Uint8List.fromList(List.generate(2000, (i) => i % 251));

    test('a photo waits with its write, over a restart, then it is dropped',
        () async {
      expect(await note('photo', file: photo), isTrue);
      await h.restart();
      final op = (await h.sync.getPendingOperations()).single;
      expect(op.data.containsValue(photo), isFalse,
          reason: 'the queue holds no bytes');
      await h.reconnect();
      expect(files.single, photo);
      expect(await HeldFiles.read(op.idempotencyKey!), isNull);
    });

    test('sent directly it never touches the disk', () async {
      h.online = true;
      await note('photo', file: photo);
      expect(files.single, photo);
      expect(await h.sync.pendingCount, 0);
    });

    test('a discarded write leaves no photo behind; the others keep theirs',
        () async {
      await note('one', file: photo);
      await note('two', file: photo);
      final [one, two] = await h.sync.getPendingOperations();
      await h.sync.removeOperation(one.id);
      await Future.wait([
        note('three', file: photo),
        note('four', file: photo),
      ]);
      expect(await HeldFiles.read(one.idempotencyKey!), isNull);
      expect(await HeldFiles.read(two.idempotencyKey!), photo);
      await h.reconnect();
      expect(files, [photo, photo, photo]);
    });

    test('the phone is full: said, not dropped silently', () async {
      await h.sync.addOperation(
        type: PendingOperationType.create,
        entityType: 'note',
        data: {'note': 'big', 'bytes': HeldFiles.maxBytes},
      );
      await expectLater(
          note('photo', file: photo), throwsA(isA<HeldFilesFull>()));
      expect(await h.sync.pendingCount, 1);
    });
  });
}
