import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';
import 'screens_chat.dart';
import 'screens_features.dart';
import 'screens_misc.dart';
import 'state.dart';
import 'widgets.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final chat = ref.watch(chatProvider);
    final auth = ref.watch(authProvider);
    final titles = [s.call('chats'), s.call('contacts'), s.call('calls'), s.call('settings')];
    final unreadNotifications = chat.notifications.where((n) => !n.read).length;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            if (_tab != 3) const NovaLogo(size: 30),
            if (_tab != 3) const SizedBox(width: 10),
            Text(titles[_tab], style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            if (!chat.connected && auth.signedIn) ...[
              const SizedBox(width: 8),
              Tooltip(
                message: s.call('networkError'),
                child: const Icon(Icons.cloud_off_rounded, size: 18, color: NovaColors.danger),
              ),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: s.call('search'),
            icon: const Icon(Icons.search_rounded),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
          ),
          IconButton(
            tooltip: s.call('notifications'),
            icon: Badge(
              isLabelVisible: unreadNotifications > 0,
              label: Text('$unreadNotifications'),
              child: const Icon(Icons.notifications_none_rounded),
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          ),
          if (auth.user != null)
            Padding(
              padding: const EdgeInsets.only(right: 8, left: 8),
              child: GestureDetector(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileEditScreen())),
                child: NovaAvatar(name: auth.user!.displayName, size: 36),
              ),
            ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: const [ChatsTab(), ContactsTab(), CallsTab(), SettingsTab()],
      ),
      floatingActionButton: _tab == 0
          ? FloatingActionButton(
              backgroundColor: NovaColors.violet,
              foregroundColor: Colors.white,
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
              child: const Icon(Icons.edit_rounded),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.chat_bubble_outline_rounded), selectedIcon: const Icon(Icons.chat_bubble_rounded), label: s.call('chats')),
          NavigationDestination(icon: const Icon(Icons.people_outline_rounded), selectedIcon: const Icon(Icons.people_rounded), label: s.call('contacts')),
          NavigationDestination(icon: const Icon(Icons.call_outlined), selectedIcon: const Icon(Icons.call_rounded), label: s.call('calls')),
          NavigationDestination(icon: const Icon(Icons.settings_outlined), selectedIcon: const Icon(Icons.settings_rounded), label: s.call('settings')),
        ],
      ),
    );
  }
}

class ChatsTab extends ConsumerStatefulWidget {
  const ChatsTab({super.key});

  @override
  ConsumerState<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends ConsumerState<ChatsTab> {
  String? _folderId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notifier = ref.read(chatProvider.notifier);
      notifier.refreshStories();
      notifier.refreshFolders();
    });
  }

  Future<void> _addFolder() async {
    final s = ref.read(settingsProvider).s;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.fa ? 'پوشه جدید' : 'New folder'),
        content: TextField(controller: controller, autofocus: true, maxLength: 40, decoration: InputDecoration(labelText: s.call('title'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(s.call('create'))),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await ref.read(chatProvider.notifier).createFolder(name);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  String _preview(Message? m, NovaStrings s, String myId) {
    if (m == null) return '';
    if (m.isDeleted) return s.fa ? 'پیام حذف شد' : 'Message deleted';
    if (m.decryptFailed) return '🔒';
    final kind = (m.payload?['t'] ?? m.type) as String;
    if (kind != 'text' && m.payload != null) {
      final icon = switch (kind) {
        'image' => '📷',
        'video' => '🎬',
        'audio' => '🎤',
        'file' => '📎',
        'location' => '📍',
        'contact' => '👤',
        _ => '',
      };
      final caption = m.plaintext ?? '';
      return caption.isEmpty ? icon : '$icon $caption';
    }
    return m.plaintext ?? m.body;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final state = ref.watch(chatProvider);
    final myId = ApiClient.instance.userId ?? '';
    if (state.loading && state.conversations.isEmpty) {
      return Center(child: Text(s.call('loading')));
    }
    ChatFolder? folder;
    for (final f in state.folders) {
      if (f.id == _folderId) folder = f;
    }
    final activeAll = state.conversations.where((c) => !c.archived).toList();
    final active = folder == null ? activeAll : activeAll.where((c) => folder!.conversationIds.contains(c.id)).toList();
    final archived = folder == null ? state.conversations.where((c) => c.archived).toList() : const <Conversation>[];
    final controller = ref.read(chatProvider.notifier);

    return RefreshIndicator(
      onRefresh: () async {
        await controller.refreshConversations();
        await controller.refreshStories();
        await controller.refreshFolders();
      },
      child: ListView(
        children: [
          const StoriesStrip(),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(s.fa ? 'همه' : 'All'),
                    selected: _folderId == null,
                    onSelected: (_) => setState(() => _folderId = null),
                  ),
                ),
                for (final f in state.folders)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text(f.name),
                      selected: _folderId == f.id,
                      onSelected: (_) => setState(() => _folderId = f.id),
                      onDeleted: () async {
                        try {
                          await controller.deleteFolder(f.id);
                          if (_folderId == f.id) setState(() => _folderId = null);
                        } catch (e) {
                          if (context.mounted) showSnack(context, errorText(e, s));
                        }
                      },
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 16),
                  label: Text(s.fa ? 'پوشه' : 'Folder'),
                  onPressed: _addFolder,
                ),
              ],
            ),
          ),
          if (!state.connected)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: NovaColors.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off_rounded, size: 18, color: NovaColors.danger),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.call('networkError'), style: const TextStyle(fontSize: 12))),
                ],
              ),
            ),
          for (final c in active)
            _ConversationTile(
              conversation: c,
              preview: _preview(c.lastMessage, s, myId),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: c.id))),
            ),
          if (active.isEmpty && archived.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 60),
              child: EmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: folder == null ? s.call('noChats') : (s.fa ? 'این پوشه خالی است' : 'This folder is empty'),
              ),
            ),
          if (archived.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(s.call('archive'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5))),
            ),
            for (final c in archived)
              _ConversationTile(
                conversation: c,
                preview: _preview(c.lastMessage, s, myId),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: c.id))),
              ),
          ],
          const SizedBox(height: 90),
        ],
      ),
    );
  }
}

class _ConversationTile extends ConsumerWidget {
  final Conversation conversation;
  final String preview;
  final VoidCallback onTap;
  const _ConversationTile({required this.conversation, required this.preview, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).s;
    final c = conversation;
    final muted = c.mutedUntil != null && c.mutedUntil! > DateTime.now().millisecondsSinceEpoch;
    final title = c.isSelf ? s.call('savedMessages') : c.title;
    final subtitle = c.isSelf ? (s.fa ? 'یادداشت‌های شخصی شما' : 'Your personal notes') : preview;
    final time = c.lastMessage?.createdAt ?? c.createdAt;
    final typeIcon = c.isChannel ? Icons.campaign_rounded : (c.isGroup ? Icons.group_rounded : (c.isSelf ? Icons.bookmark_rounded : null));

    return ListTile(
      onTap: onTap,
      onLongPress: () => _showActions(context, ref, c),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: Stack(
        children: [
          c.isPrivate && c.peer != null
              ? NovaAvatar(name: c.peer!.displayName, size: 52, online: c.peer!.online)
              : NovaAvatar(name: title, size: 52),
          if (typeIcon != null)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: NovaColors.violet, shape: BoxShape.circle, border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2)),
                child: Icon(typeIcon, size: 11, color: Colors.white),
              ),
            ),
        ],
      ),
      title: Row(
        children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          const SizedBox(width: 6),
          Text(
            c.createdAt == time ? '' : formatTime(time).replaceAll(RegExp(r'\s?[AP]M', caseSensitive: false), ''),
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5)),
          ),
        ],
      ),
      subtitle: Row(
        children: [
          if (c.isPrivate && c.lastMessage != null && c.lastMessage!.encrypted) ...[
            const Icon(Icons.lock_rounded, size: 12, color: NovaColors.cyan),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              subtitle.isEmpty ? (s.fa ? 'گفتگو را شروع کنید' : 'Start the conversation') : subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62)),
            ),
          ),
          if (c.pinned) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.push_pin_rounded, size: 14)),
          if (muted) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.notifications_off_rounded, size: 14)),
          if (c.unreadCount > 0)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(gradient: NovaColors.brandGradient, borderRadius: BorderRadius.circular(12)),
              child: Text('${c.unreadCount}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }

  void _showActions(BuildContext context, WidgetRef ref, Conversation c) {
    final s = ref.read(settingsProvider).s;
    final notifier = ref.read(chatProvider.notifier);
    final muted = c.mutedUntil != null && c.mutedUntil! > DateTime.now().millisecondsSinceEpoch;
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(c.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
              title: Text(c.pinned ? s.call('unpin') : s.call('pin')),
              onTap: () async {
                Navigator.pop(sheetContext);
                await notifier.updateConversationPrefs(c.id, pinned: !c.pinned);
              },
            ),
            ListTile(
              leading: Icon(c.archived ? Icons.unarchive_rounded : Icons.archive_outlined),
              title: Text(c.archived ? s.call('unarchive') : s.call('archive')),
              onTap: () async {
                Navigator.pop(sheetContext);
                await notifier.updateConversationPrefs(c.id, archived: !c.archived);
              },
            ),
            ListTile(
              leading: Icon(muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
              title: Text(muted ? s.call('unmute') : s.call('mute')),
              onTap: () async {
                Navigator.pop(sheetContext);
                if (muted) {
                  await notifier.updateConversationPrefs(c.id, clearMute: true);
                } else {
                  await notifier.updateConversationPrefs(c.id, mutedUntil: DateTime.now().add(const Duration(hours: 8)).millisecondsSinceEpoch);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: Text(s.fa ? 'افزودن به پوشه' : 'Add to folder'),
              onTap: () {
                Navigator.pop(sheetContext);
                _addToFolder(context, ref, c);
              },
            ),
            if (!c.isChannel && !c.isSelf)
              ListTile(
                leading: const Icon(Icons.delete_sweep_outlined),
                title: Text(s.call('clearHistory')),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  try {
                    await notifier.clearHistory(c.id);
                  } catch (_) {}
                },
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _addToFolder(BuildContext context, WidgetRef ref, Conversation c) async {
  final s = ref.read(settingsProvider).s;
  final notifier = ref.read(chatProvider.notifier);
  final folders = ref.read(chatProvider).folders;
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in folders)
            ListTile(
              leading: const Icon(Icons.folder_rounded, color: NovaColors.violet),
              title: Text(f.name),
              trailing: f.conversationIds.contains(c.id) ? const Icon(Icons.check_rounded, color: NovaColors.success) : null,
              onTap: () => Navigator.pop(sheetContext, f.id),
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: Text(s.fa ? 'پوشه جدید' : 'New folder'),
            onTap: () => Navigator.pop(sheetContext, '__new__'),
          ),
        ],
      ),
    ),
  );
  if (choice == null) return;
  try {
    if (choice == '__new__') {
      final controller = TextEditingController();
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.fa ? 'پوشه جدید' : 'New folder'),
          content: TextField(controller: controller, autofocus: true, maxLength: 40, decoration: InputDecoration(labelText: s.call('title'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(s.call('create'))),
          ],
        ),
      );
      controller.dispose();
      if (name == null || name.isEmpty) return;
      final folder = await notifier.createFolder(name, conversationIds: [c.id]);
      if (context.mounted) {
        showSnack(context, s.fa ? 'به پوشه «${folder.name}» اضافه شد' : 'Added to "${folder.name}"');
      }
    } else {
      ChatFolder? folder;
      for (final f in folders) {
        if (f.id == choice) folder = f;
      }
      if (folder == null) return;
      if (folder.conversationIds.contains(c.id)) {
        await notifier.removeConversationFromFolder(folder.id, c.id);
        if (context.mounted) showSnack(context, s.fa ? 'از پوشه حذف شد' : 'Removed from folder');
      } else {
        await notifier.addConversationToFolder(folder.id, c.id);
        if (context.mounted) {
          showSnack(context, s.fa ? 'به پوشه «${folder.name}» اضافه شد' : 'Added to "${folder.name}"');
        }
      }
    }
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e, s));
  }
}

class ContactsTab extends ConsumerStatefulWidget {
  const ContactsTab({super.key});

  @override
  ConsumerState<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends ConsumerState<ContactsTab> {
  List<User>? _contacts;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/contacts');
      if (!mounted) return;
      setState(() {
        _contacts = ((res['contacts'] as List?) ?? []).map((u) => User.fromJson(u as Map<String, dynamic>)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openChat(User user) async {
    try {
      final conv = await ref.read(chatProvider.notifier).startPrivateChat(user.id);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_contacts == null || _contacts!.isEmpty)
              ? ListView(
                  children: [
                    SizedBox(height: MediaQuery.of(context).size.height * 0.25),
                    EmptyState(icon: Icons.people_outline_rounded, title: s.call('noContacts')),
                  ],
                )
              : ListView.builder(
                  itemCount: _contacts!.length,
                  itemBuilder: (context, i) {
                    final u = _contacts![i];
                    return UserTile(
                      user: u,
                      subtitle: u.bio.isNotEmpty ? u.bio : '@${u.username}',
                      onTap: () => _openChat(u),
                      trailing: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                    );
                  },
                ),
    );
  }
}

class CallsTab extends ConsumerStatefulWidget {
  const CallsTab({super.key});

  @override
  ConsumerState<CallsTab> createState() => _CallsTabState();
}

class _CallsTabState extends ConsumerState<CallsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(chatProvider.notifier).refreshCalls();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final calls = ref.watch(chatProvider).calls;
    if (calls.isEmpty) return EmptyState(icon: Icons.call_outlined, title: s.call('noCalls'));
    return RefreshIndicator(
      onRefresh: () => ref.read(chatProvider.notifier).refreshCalls(),
      child: ListView.builder(
        itemCount: calls.length,
        itemBuilder: (context, i) {
          final call = calls[i];
          final outgoing = call.direction == 'outgoing';
          final peer = call.peer;
          return ListTile(
            leading: NovaAvatar(name: peer?.displayName ?? 'NOVA', size: 44),
            title: Text(peer?.displayName ?? '@${peer?.username ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${call.type == 'video' ? s.call('videoCall') : s.call('voiceCall')} • ${call.status}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(formatDateTime(call.createdAt), style: const TextStyle(fontSize: 11)),
                const SizedBox(width: 6),
                Icon(outgoing ? Icons.call_made_rounded : Icons.call_received_rounded, size: 16, color: outgoing ? NovaColors.success : NovaColors.danger),
                IconButton(
                  icon: const Icon(Icons.call_rounded, color: NovaColors.violet),
                  onPressed: peer == null
                      ? null
                      : () async {
                          try {
                            await ref.read(callProvider.notifier).startCall(peer, 'audio');
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e, s));
                          }
                        },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class SettingsTab extends ConsumerWidget {
  const SettingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = settings.s;
    final user = ref.watch(authProvider).user;
    final auth = ref.watch(authProvider);
    final chatConnected = ref.watch(chatProvider).connected;
    final settingsNotifier = ref.read(settingsProvider.notifier);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
      children: [
        if (user != null)
          SectionCard(
            child: Row(
              children: [
                NovaAvatar(name: user.displayName, size: 62),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(user.displayName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text('@${user.username}', style: const TextStyle(color: NovaColors.cyan, fontSize: 13)),
                      if (user.bio.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(user.bio, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                      ],
                      if (user.customStatus.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text('${user.customStatusEmoji} ${user.customStatus}'.trim(), style: const TextStyle(fontSize: 12, color: NovaColors.cyan, fontWeight: FontWeight.w600)),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfileEditScreen())),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        if (auth.offline || !chatConnected)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: NovaColors.danger.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
            child: Row(
              children: [
                const Icon(Icons.wifi_off_rounded, color: NovaColors.danger, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(s.call('networkError'), style: const TextStyle(fontSize: 12))),
              ],
            ),
          ),
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.bookmark_rounded),
                title: Text(s.call('savedMessages')),
                onTap: () async {
                  try {
                    final conv = await ref.read(chatProvider.notifier).startSelfChat();
                    if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
                  } catch (e) {
                    if (context.mounted) showSnack(context, errorText(e, s));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.qr_code_2_rounded),
                title: Text(s.fa ? 'آیدی نوا و QR' : 'NOVA ID & QR'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NovaIdScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(s.fa ? 'پوشه‌های چت' : 'Chat folders'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FoldersScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.smart_toy_outlined),
                title: const Text('NOVA Bot'),
                subtitle: Text(s.fa ? 'ربات رسمی با تیک آبی' : 'Official verified bot', style: const TextStyle(fontSize: 11)),
                trailing: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_rounded, color: NovaColors.cyan, size: 18),
                    SizedBox(width: 2),
                    Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () async {
                  try {
                    final res = await ApiClient.instance.request('GET', '/bot');
                    final bot = User.fromJson(res['user'] as Map<String, dynamic>);
                    final conv = await ref.read(chatProvider.notifier).startPrivateChat(bot.id);
                    if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
                  } catch (e) {
                    if (context.mounted) showSnack(context, errorText(e, s));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: Text(s.call('privacy')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacySecurityScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.devices_rounded),
                title: Text(s.call('devices')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DevicesScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(s.call('notifications')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationSettingsScreen())),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.palette_outlined, size: 20),
                  const SizedBox(width: 8),
                  Text(s.call('appearance'), style: const TextStyle(fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 14),
              Text(s.call('theme'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'system', label: Text(s.call('system'))),
                  ButtonSegment(value: 'dark', label: Text(s.call('dark'))),
                  ButtonSegment(value: 'light', label: Text(s.call('light'))),
                ],
                selected: {settings.systemTheme ? 'system' : (settings.dark ? 'dark' : 'light')},
                onSelectionChanged: (v) {
                  final value = v.first;
                  settingsNotifier.update((st) => st.copyWith(
                        systemTheme: value == 'system',
                        dark: value == 'dark' ? true : (value == 'light' ? false : st.dark),
                      ));
                },
              ),
              const SizedBox(height: 16),
              Text(s.call('language'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: true, label: Text(s.call('persian'))),
                  ButtonSegment(value: false, label: Text(s.call('english'))),
                ],
                selected: {settings.fa},
                onSelectionChanged: (v) => settingsNotifier.update((st) => st.copyWith(fa: v.first)),
              ),
              const SizedBox(height: 16),
              Text('${s.call('fontSize')} (${(settings.fontScale * 100).round()}%)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              Slider(
                value: settings.fontScale.clamp(0.8, 1.5),
                min: 0.8,
                max: 1.5,
                divisions: 7,
                activeColor: NovaColors.violet,
                onChanged: (v) => settingsNotifier.update((st) => st.copyWith(fontScale: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            foregroundColor: NovaColors.danger,
            side: BorderSide(color: NovaColors.danger.withValues(alpha: 0.4)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          icon: const Icon(Icons.logout_rounded),
          label: Text(s.call('logout')),
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(s.call('logout')),
                content: Text(s.fa ? 'از حساب خارج می‌شوید و داده‌های محلی این دستگاه پاک می‌شوند.' : 'You will sign out and local data on this device will be cleared.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.call('cancel'))),
                  TextButton(onPressed: () => Navigator.pop(context, true), child: Text(s.call('logout'))),
                ],
              ),
            );
            if (ok == true) await ref.read(authProvider.notifier).logout();
          },
        ),
      ],
    );
  }
}

class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key});

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _query = TextEditingController();
  List<User> _users = [];
  List<Map<String, dynamic>> _channels = [];
  bool _loading = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) {
      setState(() {
        _users = [];
        _channels = [];
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final userRes = await ApiClient.instance.request('GET', '/users/search?q=${Uri.encodeQueryComponent(q.trim())}');
      final channelRes = await ApiClient.instance.request('GET', '/channels/search?q=${Uri.encodeQueryComponent(q.trim())}').catchError((_) => <String, dynamic>{});
      if (!mounted) return;
      setState(() {
        _users = ((userRes['users'] as List?) ?? []).map((u) => User.fromJson(u as Map<String, dynamic>)).toList();
        _channels = ((channelRes['channels'] as List?) ?? []).map((c) => Map<String, dynamic>.from(c as Map)).toList();
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openUser(User user) async {
    try {
      final conv = await ref.read(chatProvider.notifier).startPrivateChat(user.id);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  Future<void> _openChannel(Map<String, dynamic> channel) async {
    final s = ref.read(settingsProvider).s;
    try {
      if (channel['isMember'] == true) {
        final conv = await ref.read(chatProvider.notifier).startChannelJoin(channel['id'] as String);
        if (!mounted) return;
        Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv)));
      } else {
        await ref.read(chatProvider.notifier).joinChannelByUsername(channel['username'] as String);
        final state = ref.read(chatProvider);
        final conv = state.conversations.where((c) => c.id == channel['id']).toList();
        if (!mounted) return;
        if (conv.isNotEmpty) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.first.id)));
        } else {
          showSnack(context, s.fa ? 'عضویت انجام شد' : 'Joined');
        }
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final hasQuery = _query.text.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('newChat'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _query,
              autofocus: false,
              onChanged: (v) {
                setState(() {});
                _search(v);
              },
              decoration: InputDecoration(
                hintText: s.call('searchUsers'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _query.clear();
                          _search('');
                          setState(() {});
                        },
                      ),
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: !hasQuery
                ? ListView(
                    children: [
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(gradient: NovaColors.brandGradient, borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.bookmark_rounded, color: Colors.white, size: 20),
                        ),
                        title: Text(s.call('savedMessages'), style: const TextStyle(fontWeight: FontWeight.w600)),
                        onTap: () async {
                          try {
                            final conv = await ref.read(chatProvider.notifier).startSelfChat();
                            if (!context.mounted) return;
                            Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e, s));
                          }
                        },
                      ),
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(gradient: NovaColors.accentGradient, borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.smart_toy_outlined, color: Colors.white, size: 20),
                        ),
                        title: const Row(
                          children: [
                            Text('NOVA Bot', style: TextStyle(fontWeight: FontWeight.w600)),
                            SizedBox(width: 4),
                            Icon(Icons.verified_rounded, color: NovaColors.cyan, size: 16),
                          ],
                        ),
                        subtitle: Text(s.fa ? 'ربات رسمی نوا' : 'Official NOVA bot', style: const TextStyle(fontSize: 11)),
                        onTap: () async {
                          try {
                            final res = await ApiClient.instance.request('GET', '/bot');
                            final bot = User.fromJson(res['user'] as Map<String, dynamic>);
                            final conv = await ref.read(chatProvider.notifier).startPrivateChat(bot.id);
                            if (!context.mounted) return;
                            Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e, s));
                          }
                        },
                      ),
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(gradient: NovaColors.accentGradient, borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.group_add_rounded, color: Colors.white, size: 20),
                        ),
                        title: Text(s.call('newGroup'), style: const TextStyle(fontWeight: FontWeight.w600)),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreateGroupScreen())),
                      ),
                      ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(gradient: NovaColors.brandGradient, borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.campaign_rounded, color: Colors.white, size: 20),
                        ),
                        title: Text(s.call('newChannel'), style: const TextStyle(fontWeight: FontWeight.w600)),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreateChannelScreen())),
                      ),
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          s.fa ? 'برای شروع گفتگو، نام کاربری یا نام کانال را جست‌وجو کنید.' : 'Search a username or channel name to start.',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    ],
                  )
                : ListView(
                    children: [
                      for (final u in _users) UserTile(user: u, onTap: () => _openUser(u), trailing: const Icon(Icons.add_comment_outlined, size: 20)),
                      if (_channels.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(s.fa ? 'کانال‌ها' : 'Channels', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                        ),
                      for (final c in _channels)
                        ListTile(
                          leading: NovaAvatar(name: (c['title'] ?? 'C') as String, size: 44),
                          title: Text((c['title'] ?? '') as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text('@${c['username'] ?? ''} • ${c['subscriberCount'] ?? 0} ${s.call('subscribers')}'),
                          trailing: Icon(c['isMember'] == true ? Icons.arrow_forward_rounded : Icons.add_rounded),
                          onTap: () => _openChannel(c),
                        ),
                      if (_users.isEmpty && _channels.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(child: Text(s.fa ? 'نتیجه‌ای پیدا نشد' : 'No results found', style: const TextStyle(color: Colors.grey))),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
