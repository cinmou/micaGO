import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';

class _FakeStore implements SecureStore {
  bool matching = false;
  final Map<String, String> values = {};

  @override
  Future<bool> contactsMatchingEnabled() async => matching;

  @override
  Future<void> setContactsMatchingEnabled(bool enabled) async {
    matching = enabled;
  }

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> writeValue(String key, String value) async {
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'Mac contacts sync resolves names and lazily fetches thumbnails on demand',
    () async {
      final tmpDir = await Directory.systemTemp.createTemp('micago-srv-test-');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final store = _FakeStore();
      final service = ContactsService(
        store: store,
        supportDirProvider: () async => tmpDir,
      );
      addTearDown(service.dispose);

      const aliceHash =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const hiddenHash =
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final fetchedHashes = <String>[];

      service.serverContactsFetcher = ({int? since}) async {
        if (since == 1) {
          return const ServerContactsSnapshot(
            syncEnabled: true,
            revision: 1,
            unchanged: true,
          );
        }
        return const ServerContactsSnapshot(
          syncEnabled: true,
          revision: 1,
          contacts: [
            ServerContactRecord(
              id: 'mac:alice',
              name: 'Alice',
              addresses: ['+1 (555) 111-2222', 'alice@icloud.com'],
              avatarHash: aliceHash,
            ),
            ServerContactRecord(
              id: 'mac:hidden',
              name: 'Hidden Person',
              addresses: ['+15559990000'],
              avatarHash: hiddenHash,
            ),
          ],
        );
      };
      service.avatarFetcher = (hash) async {
        fetchedHashes.add(hash);
        return Uint8List.fromList([1, 2, 3, 4]);
      };

      await service.syncFromServer();

      expect(service.isReady, isTrue);
      expect(service.syncedContactCount, 2);
      expect(service.displayNameFor('+15551112222'), 'Alice');
      expect(service.displayNameFor('ALICE@iCloud.com'), 'Alice');
      expect(service.contactIdFor('+15551112222'), 'mac:alice');
      // No thumbnails pre-fetched before UI asks for a visible handle.
      expect(fetchedHashes, isEmpty);

      // Asking for Alice fetches only Alice's thumbnail and caches on disk.
      final bytes = await service.thumbnailForHandle('+15551112222');
      expect(bytes, isNotNull);
      expect(fetchedHashes, [aliceHash]);

      // Subsequent lookup hits cache with 0 additional fetches.
      final cached = await service.thumbnailForHandle('alice@icloud.com');
      expect(cached, isNotNull);
      expect(fetchedHashes, [aliceHash]);

      // Hidden contact's avatar was never requested.
      expect(fetchedHashes, isNot(contains(hiddenHash)));

      // Disabling Mac sync clears server contacts & cached avatar files.
      await service.setServerSyncEnabled(false);
      expect(service.syncedContactCount, 0);
      expect(service.displayNameFor('+15551112222'), isNull);
      expect(
        await File('${tmpDir.path}/server-contact-avatars/$aliceHash.img')
            .exists(),
        isFalse,
      );
    },
  );
}
