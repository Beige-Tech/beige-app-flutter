import 'package:beige/core/providers/auth_state_provider.dart';
import 'package:beige/features/messages/presentation/providers/chat_drafts_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fake_messages_repository.dart';

class _Auth extends AuthStateNotifier {
  @override
  bool build() => true;

  void signOut() => state = false;
}

void main() {
  test('keeps text and reply per room', () {
    final drafts = ChatDrafts()
      ..write('a', 'hello')
      ..writeReply('a', textMessage('m1'));
    expect(drafts.read('a'), 'hello');
    expect(drafts.readReply('a')?.id, 'm1');
    expect(drafts.read('b'), isEmpty);

    drafts.clear('a');
    expect(drafts.read('a'), isEmpty);
    expect(drafts.readReply('a'), isNull);
  });

  test('empty text removes the draft', () {
    final drafts = ChatDrafts()
      ..write('a', 'hello')
      ..write('a', '');
    expect(drafts.read('a'), isEmpty);
  });

  test('signing out discards every draft', () {
    final container = ProviderContainer(
      overrides: [authStateProvider.overrideWith(_Auth.new)],
    );
    addTearDown(container.dispose);
    container.listen(chatDraftsProvider, (_, _) {});
    container.read(chatDraftsProvider).write('a', 'hello');
    (container.read(authStateProvider.notifier) as _Auth).signOut();

    expect(container.read(chatDraftsProvider).read('a'), isEmpty);
  });
}
