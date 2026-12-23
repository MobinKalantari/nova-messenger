class User {
  final String id;
  final String username;
  final String displayName;
  final String bio;
  final String? avatarUrl;
  final String? email;
  final bool online;
  final int? lastSeenAt;
  final bool emailVerified;
  final String customStatus;
  final String customStatusEmoji;
  final bool isVerified;
  final String? novaId;

  const User({
    required this.id,
    required this.username,
    required this.displayName,
    this.bio = '',
    this.avatarUrl,
    this.email,
    this.online = false,
    this.lastSeenAt,
    this.emailVerified = false,
    this.customStatus = '',
    this.customStatusEmoji = '',
    this.isVerified = false,
    this.novaId,
  });

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'] as String,
        username: (j['username'] ?? '') as String,
        displayName: (j['displayName'] ?? j['username'] ?? '') as String,
        bio: (j['bio'] ?? '') as String,
        avatarUrl: j['avatarUrl'] as String?,
        email: j['email'] as String?,
        online: j['online'] == true,
        lastSeenAt: (j['lastSeenAt'] as num?)?.toInt(),
        emailVerified: j['emailVerified'] == true,
        customStatus: (j['customStatus'] ?? '') as String,
        customStatusEmoji: (j['customStatusEmoji'] ?? '') as String,
        isVerified: j['isVerified'] == true,
        novaId: j['novaId'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'displayName': displayName,
        'bio': bio,
        'avatarUrl': avatarUrl,
        'email': email,
        'online': online,
        'lastSeenAt': lastSeenAt,
        'emailVerified': emailVerified,
        'customStatus': customStatus,
        'customStatusEmoji': customStatusEmoji,
        'isVerified': isVerified,
        'novaId': novaId,
      };

  User copyWith({
    bool? online,
    int? lastSeenAt,
    String? displayName,
    String? bio,
    String? avatarUrl,
    bool? emailVerified,
    String? customStatus,
    String? customStatusEmoji,
    bool? isVerified,
    String? novaId,
  }) =>
      User(
        id: id,
        username: username,
        displayName: displayName ?? this.displayName,
        bio: bio ?? this.bio,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        email: email,
        online: online ?? this.online,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
        emailVerified: emailVerified ?? this.emailVerified,
        customStatus: customStatus ?? this.customStatus,
        customStatusEmoji: customStatusEmoji ?? this.customStatusEmoji,
        isVerified: isVerified ?? this.isVerified,
        novaId: novaId ?? this.novaId,
      );
}

class MessageReceipt {
  final String userId;
  final String status;
  const MessageReceipt(this.userId, this.status);
}

class Reaction {
  final String emoji;
  final int count;
  const Reaction(this.emoji, this.count);
}

class Message {
  final String id;
  final String conversationId;
  final String senderId;
  final String? clientMsgId;
  final String type;
  final String body;
  final bool encrypted;
  final String? replyToId;
  final String? attachmentId;
  final Map<String, dynamic>? location;
  final Map<String, dynamic>? contactCard;
  final Map<String, dynamic>? poll;
  final int createdAt;
  final int? editedAt;
  final int? deletedAt;
  final bool pinned;
  final int views;
  final List<Reaction> reactions;
  final List<String> myReactions;
  final List<MessageReceipt> receipts;

  // Local-only fields
  final String localStatus; // pending | sending | sent | delivered | read | failed
  final String? plaintext; // decrypted / plain body for display
  final Map<String, dynamic>? payload; // structured payload (attachment info etc.)
  final bool decryptFailed;

  const Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.clientMsgId,
    this.type = 'text',
    this.body = '',
    this.encrypted = false,
    this.replyToId,
    this.attachmentId,
    this.location,
    this.contactCard,
    this.poll,
    required this.createdAt,
    this.editedAt,
    this.deletedAt,
    this.pinned = false,
    this.views = 0,
    this.reactions = const [],
    this.myReactions = const [],
    this.receipts = const [],
    this.localStatus = 'sent',
    this.plaintext,
    this.payload,
    this.decryptFailed = false,
  });

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: j['id'] as String,
        conversationId: j['conversationId'] as String,
        senderId: j['senderId'] as String,
        clientMsgId: j['clientMsgId'] as String?,
        type: (j['type'] ?? 'text') as String,
        body: (j['body'] ?? '') as String,
        encrypted: j['encrypted'] == true,
        replyToId: j['replyToId'] as String?,
        attachmentId: j['attachmentId'] as String?,
        location: j['location'] as Map<String, dynamic>?,
        contactCard: j['contactCard'] as Map<String, dynamic>?,
        poll: j['poll'] as Map<String, dynamic>?,
        createdAt: (j['createdAt'] as num).toInt(),
        editedAt: (j['editedAt'] as num?)?.toInt(),
        deletedAt: (j['deletedAt'] as num?)?.toInt(),
        pinned: j['pinned'] == true,
        views: (j['views'] as num?)?.toInt() ?? 0,
        reactions: ((j['reactions'] as List?) ?? [])
            .map((r) => Reaction((r as Map)['emoji'] as String, (r['count'] as num).toInt()))
            .toList(),
        myReactions: ((j['myReactions'] as List?) ?? []).map((e) => e as String).toList(),
        receipts: ((j['receipts'] as List?) ?? [])
            .map((r) => MessageReceipt((r as Map)['userId'] as String, r['status'] as String))
            .toList(),
        localStatus: (j['localStatus'] ?? 'sent') as String,
        plaintext: j['plaintext'] as String?,
        payload: j['payload'] as Map<String, dynamic>?,
        decryptFailed: j['decryptFailed'] == true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'conversationId': conversationId,
        'senderId': senderId,
        'clientMsgId': clientMsgId,
        'type': type,
        'body': body,
        'encrypted': encrypted,
        'replyToId': replyToId,
        'attachmentId': attachmentId,
        'location': location,
        'contactCard': contactCard,
        'poll': poll,
        'createdAt': createdAt,
        'editedAt': editedAt,
        'deletedAt': deletedAt,
        'pinned': pinned,
        'views': views,
        'reactions': reactions.map((r) => {'emoji': r.emoji, 'count': r.count}).toList(),
        'myReactions': myReactions,
        'receipts': receipts.map((r) => {'userId': r.userId, 'status': r.status}).toList(),
        'localStatus': localStatus,
        'plaintext': plaintext,
        'payload': payload,
        'decryptFailed': decryptFailed,
      };

  bool get isDeleted => deletedAt != null;

  Message copyWith({
    String? body,
    String? plaintext,
    String? localStatus,
    String? type,
    String? attachmentId,
    Map<String, dynamic>? payload,
    Map<String, dynamic>? poll,
    int? editedAt,
    int? deletedAt,
    bool? pinned,
    int? views,
    List<Reaction>? reactions,
    List<String>? myReactions,
    List<MessageReceipt>? receipts,
    bool? decryptFailed,
  }) =>
      Message(
        id: id,
        conversationId: conversationId,
        senderId: senderId,
        clientMsgId: clientMsgId,
        type: type ?? this.type,
        body: body ?? this.body,
        encrypted: encrypted,
        replyToId: replyToId,
        attachmentId: attachmentId ?? this.attachmentId,
        location: location,
        contactCard: contactCard,
        poll: poll ?? this.poll,
        createdAt: createdAt,
        editedAt: editedAt ?? this.editedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        pinned: pinned ?? this.pinned,
        views: views ?? this.views,
        reactions: reactions ?? this.reactions,
        myReactions: myReactions ?? this.myReactions,
        receipts: receipts ?? this.receipts,
        localStatus: localStatus ?? this.localStatus,
        plaintext: plaintext ?? this.plaintext,
        payload: payload ?? this.payload,
        decryptFailed: decryptFailed ?? this.decryptFailed,
      );
}

class Conversation {
  final String id;
  final String type; // private | group | channel | self
  final String title;
  final String description;
  final String? avatarUrl;
  final String? username;
  final bool isPublic;
  final String? ownerId;
  final User? peer;
  final int memberCount;
  final String myRole;
  final bool canPost;
  final bool canMedia;
  final bool pinned;
  final bool archived;
  final int? mutedUntil;
  Message? lastMessage;
  int unreadCount;
  final int createdAt;

  Conversation({
    required this.id,
    required this.type,
    required this.title,
    this.description = '',
    this.avatarUrl,
    this.username,
    this.isPublic = false,
    this.ownerId,
    this.peer,
    this.memberCount = 0,
    this.myRole = 'member',
    this.canPost = true,
    this.canMedia = true,
    this.pinned = false,
    this.archived = false,
    this.mutedUntil,
    this.lastMessage,
    this.unreadCount = 0,
    required this.createdAt,
  });

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
        id: j['id'] as String,
        type: (j['type'] ?? 'private') as String,
        title: (j['title'] ?? '') as String,
        description: (j['description'] ?? '') as String,
        avatarUrl: j['avatarUrl'] as String?,
        username: j['username'] as String?,
        isPublic: j['isPublic'] == true,
        ownerId: j['ownerId'] as String?,
        peer: j['peer'] is Map<String, dynamic> ? User.fromJson(j['peer'] as Map<String, dynamic>) : null,
        memberCount: (j['memberCount'] as num?)?.toInt() ?? 0,
        myRole: (j['myRole'] ?? 'member') as String,
        canPost: j['canPost'] != false,
        canMedia: j['canMedia'] != false,
        pinned: j['pinned'] == true,
        archived: j['archived'] == true,
        mutedUntil: (j['mutedUntil'] as num?)?.toInt(),
        lastMessage: j['lastMessage'] is Map<String, dynamic> ? Message.fromJson(j['lastMessage'] as Map<String, dynamic>) : null,
        unreadCount: (j['unreadCount'] as num?)?.toInt() ?? 0,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'description': description,
        'avatarUrl': avatarUrl,
        'username': username,
        'isPublic': isPublic,
        'ownerId': ownerId,
        'peer': peer?.toJson(),
        'memberCount': memberCount,
        'myRole': myRole,
        'canPost': canPost,
        'canMedia': canMedia,
        'pinned': pinned,
        'archived': archived,
        'mutedUntil': mutedUntil,
        'lastMessage': lastMessage?.toJson(),
        'unreadCount': unreadCount,
        'createdAt': createdAt,
      };

  bool get isPrivate => type == 'private';
  bool get isGroup => type == 'group';
  bool get isChannel => type == 'channel';
  bool get isSelf => type == 'self';
  bool get isAdmin => myRole == 'owner' || myRole == 'admin';

  Conversation copyWith({
    String? title,
    String? description,
    User? peer,
    int? memberCount,
    String? myRole,
    bool? canPost,
    bool? canMedia,
    bool? pinned,
    bool? archived,
    int? mutedUntil,
    Message? lastMessage,
    int? unreadCount,
  }) =>
      Conversation(
        id: id,
        type: type,
        title: title ?? this.title,
        description: description ?? this.description,
        avatarUrl: avatarUrl,
        username: username,
        isPublic: isPublic,
        ownerId: ownerId,
        peer: peer ?? this.peer,
        memberCount: memberCount ?? this.memberCount,
        myRole: myRole ?? this.myRole,
        canPost: canPost ?? this.canPost,
        canMedia: canMedia ?? this.canMedia,
        pinned: pinned ?? this.pinned,
        archived: archived ?? this.archived,
        mutedUntil: mutedUntil ?? this.mutedUntil,
        lastMessage: lastMessage ?? this.lastMessage,
        unreadCount: unreadCount ?? this.unreadCount,
        createdAt: createdAt,
      );
}

class AttachmentInfo {
  final String id;
  final String fileName;
  final String mime;
  final int size;
  final bool encrypted;
  const AttachmentInfo({
    required this.id,
    required this.fileName,
    required this.mime,
    required this.size,
    required this.encrypted,
  });
  factory AttachmentInfo.fromJson(Map<String, dynamic> j) => AttachmentInfo(
        id: j['id'] as String,
        fileName: (j['fileName'] ?? 'file') as String,
        mime: (j['mime'] ?? 'application/octet-stream') as String,
        size: (j['size'] as num?)?.toInt() ?? 0,
        encrypted: j['encrypted'] == true,
      );
}

class CallRecord {
  final String id;
  final String callerId;
  final String calleeId;
  final String type;
  final String status;
  final int createdAt;
  final int? answeredAt;
  final int? endedAt;
  final String? direction;
  final User? peer;
  const CallRecord({
    required this.id,
    required this.callerId,
    required this.calleeId,
    required this.type,
    required this.status,
    required this.createdAt,
    this.answeredAt,
    this.endedAt,
    this.direction,
    this.peer,
  });
  factory CallRecord.fromJson(Map<String, dynamic> j) => CallRecord(
        id: j['id'] as String,
        callerId: (j['callerId'] ?? '') as String,
        calleeId: (j['calleeId'] ?? '') as String,
        type: (j['type'] ?? 'audio') as String,
        status: (j['status'] ?? 'ended') as String,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        answeredAt: (j['answeredAt'] as num?)?.toInt(),
        endedAt: (j['endedAt'] as num?)?.toInt(),
        direction: j['direction'] as String?,
        peer: j['peer'] is Map<String, dynamic> ? User.fromJson(j['peer'] as Map<String, dynamic>) : null,
      );
}

class AppNotification {
  final String id;
  final String kind;
  final String title;
  final String body;
  final String? conversationId;
  final int createdAt;
  final bool read;
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    this.conversationId,
    required this.createdAt,
    this.read = false,
  });
  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: j['id'] as String,
        kind: (j['kind'] ?? 'message') as String,
        title: (j['title'] ?? '') as String,
        body: (j['body'] ?? '') as String,
        conversationId: j['conversationId'] as String?,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        read: j['read'] == true,
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'body': body,
        'conversationId': conversationId,
        'createdAt': createdAt,
        'read': read,
      };
}

class Story {
  final String id;
  final String userId;
  final String type; // text | image
  final String content;
  final String background;
  final String? attachmentId;
  final int createdAt;
  final int expiresAt;
  final bool viewed;
  final int viewCount;

  const Story({
    required this.id,
    required this.userId,
    required this.type,
    required this.content,
    required this.background,
    this.attachmentId,
    required this.createdAt,
    required this.expiresAt,
    this.viewed = false,
    this.viewCount = 0,
  });

  factory Story.fromJson(Map<String, dynamic> j) => Story(
        id: j['id'] as String,
        userId: (j['userId'] ?? '') as String,
        type: (j['type'] ?? 'text') as String,
        content: (j['content'] ?? '') as String,
        background: (j['background'] ?? 'violet') as String,
        attachmentId: j['attachmentId'] as String?,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        expiresAt: (j['expiresAt'] as num?)?.toInt() ?? 0,
        viewed: j['viewed'] == true,
        viewCount: (j['viewCount'] as num?)?.toInt() ?? 0,
      );
}

class StoryGroup {
  final User user;
  final bool mine;
  final bool hasUnviewed;
  final List<Story> stories;

  const StoryGroup({required this.user, required this.mine, required this.hasUnviewed, required this.stories});

  factory StoryGroup.fromJson(Map<String, dynamic> j) => StoryGroup(
        user: User.fromJson(j['user'] as Map<String, dynamic>),
        mine: j['mine'] == true,
        hasUnviewed: j['hasUnviewed'] == true,
        stories: ((j['stories'] as List?) ?? []).map((s) => Story.fromJson(s as Map<String, dynamic>)).toList(),
      );

  StoryGroup markViewed() => StoryGroup(
        user: user,
        mine: mine,
        hasUnviewed: false,
        stories: [
          for (final s in stories)
            Story(
              id: s.id,
              userId: s.userId,
              type: s.type,
              content: s.content,
              background: s.background,
              attachmentId: s.attachmentId,
              createdAt: s.createdAt,
              expiresAt: s.expiresAt,
              viewed: true,
              viewCount: s.viewCount,
            ),
        ],
      );
}

class ChatFolder {
  final String id;
  final String name;
  final int position;
  final int createdAt;
  final List<String> conversationIds;

  const ChatFolder({required this.id, required this.name, required this.position, required this.createdAt, required this.conversationIds});

  factory ChatFolder.fromJson(Map<String, dynamic> j) => ChatFolder(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        position: (j['position'] as num?)?.toInt() ?? 0,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        conversationIds: ((j['conversationIds'] as List?) ?? []).map((e) => e.toString()).toList(),
      );
}

class StickerItem {
  final String id;
  final String emoji;
  final String? attachmentId;
  final int createdAt;

  const StickerItem({required this.id, this.emoji = '', this.attachmentId, this.createdAt = 0});

  factory StickerItem.fromJson(Map<String, dynamic> j) => StickerItem(
        id: j['id'] as String,
        emoji: (j['emoji'] ?? '') as String,
        attachmentId: j['attachmentId'] as String?,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

class StickerPack {
  final String id;
  final String name;
  final int createdAt;
  final List<StickerItem> stickers;

  const StickerPack({required this.id, required this.name, this.createdAt = 0, this.stickers = const []});

  factory StickerPack.fromJson(Map<String, dynamic> j) => StickerPack(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
        stickers: ((j['stickers'] as List?) ?? []).map((s) => StickerItem.fromJson(s as Map<String, dynamic>)).toList(),
      );
}

class GifItem {
  final String id;
  final String title;
  final String attachmentId;
  final int createdAt;

  const GifItem({required this.id, required this.title, required this.attachmentId, required this.createdAt});

  factory GifItem.fromJson(Map<String, dynamic> j) => GifItem(
        id: j['id'] as String,
        title: (j['title'] ?? '') as String,
        attachmentId: (j['attachmentId'] ?? '') as String,
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}
