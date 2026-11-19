/// v3.64 chat rules shared by the chat screens (pure Dart). Kinds: 'dm' (friend), 'crew' (community), 'trip'
/// (a planned trip's group chat, gateway src/chat.js).
library;

enum ChatMsgAction { copy, delete, report }

/// Report reasons a rider may pick (the gateway accepts these ids).
const Map<String, String> chatReportReasons = {
  'SPAM': 'Spam or ads',
  'ABUSE': 'Abuse or harassment',
  'UNSAFE': 'Unsafe or dangerous',
  'OTHER': 'Something else',
};

class ChatRules {
  ChatRules._();

  /// A group chat shows the writer's name and picture beside the bubbles.
  static bool isGroup(String kind) => kind == 'crew' || kind == 'trip';

  /// What a long press on a message offers. Delete: my own message, or any message for a trip's host / co-hosts
  /// ([canModerate]). Report: someone else's sent message in a group chat. Copy: any sent message.
  static Set<ChatMsgAction> actionsFor({required bool mine, required String kind, bool canModerate = false, bool pending = false, bool failed = false}) {
    if (pending || failed) return const {};
    return {
      ChatMsgAction.copy,
      if (mine || (kind == 'trip' && canModerate)) ChatMsgAction.delete,
      if (!mine && isGroup(kind)) ChatMsgAction.report,
    };
  }

  /// Why I cannot write in this chat, in plain words (null when I can).
  static String? closedLine({required bool canSend, String? reason, int? membersMax}) {
    if (canSend) return null;
    return switch (reason) {
      'NOT_FRIENDS' => 'You can chat with friends only.',
      'BLOCKED' => 'You cannot message this rider.',
      'TOO_BIG' => 'Community chat is for communities of up to ${membersMax ?? 50} members.',
      'PLAN' => 'Chat is not included in this plan.',
      'NOT_GOING' => 'Say you are going (or maybe) to write in the trip chat.',
      'TRIP_OVER' => 'This trip is over. The chat is read only.',
      _ => 'Chat is turned off for now.',
    };
  }
}
