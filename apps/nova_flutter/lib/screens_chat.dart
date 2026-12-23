import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';
import 'screens_features.dart';
import 'screens_misc.dart';
import 'state.dart';
import 'widgets.dart';

class ChatScreen extends ConsumerStatefulWidget {
  final String conversationId;
  const ChatScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final AudioRecorder _recorder = AudioRecorder();
  bool _recording = false;
  DateTime? _recordStartedAt;
  Timer? _recordTimer;
  Duration _recordElapsed = Duration.zero;
  Message? _replyTo;
  Message? _editing;
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    _text.addListener(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notifier = ref.read(chatProvider.notifier);
      notifier.setActiveConversation(widget.conversationId);
      notifier.loadConversationMessages(widget.conversationId);
    });
  }

  @override
  void dispose() {
    ref.read(chatProvider.notifier).setActiveConversation(null);
    _recordTimer?.cancel();
    unawaited(_recorder.dispose());
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    final s = ref.read(settingsProvider).s;
    try {
      final allowed = await _recorder.hasPermission();
      if (!allowed) {
        if (mounted) showSnack(context, s.fa ? 'دسترسی میکروفون داده نشد' : 'Microphone permission was denied');
        return;
      }
      final dir = await getTemporaryDirectory();
      final path = p.join(dir.path, 'nova_voice_${DateTime.now().millisecondsSinceEpoch}.m4a');
      await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
      _recordTimer?.cancel();
      setState(() {
        _recording = true;
        _recordStartedAt = DateTime.now();
        _recordElapsed = Duration.zero;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _recordStartedAt == null) return;
        setState(() => _recordElapsed = DateTime.now().difference(_recordStartedAt!));
      });
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _stopRecording({required bool send}) async {
    _recordTimer?.cancel();
    final startedAt = _recordStartedAt;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _recording = false;
      _recordStartedAt = null;
      _recordElapsed = Duration.zero;
    });
    if (path == null) return;
    if (!send) {
      try {
        await File(path).delete();
      } catch (_) {}
      return;
    }
    final s = ref.read(settingsProvider).s;
    try {
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) return;
      final duration = startedAt == null ? 0 : DateTime.now().difference(startedAt).inMilliseconds;
      await ref.read(chatProvider.notifier).sendVoice(widget.conversationId, bytes, duration);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  void _scrollToBottom({bool force = false}) {
    if (!_scroll.hasClients) return;
    if (force || (_scroll.position.maxScrollExtent - _scroll.position.pixels) < 300) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }
  }

  Future<void> _send() async {
    final raw = _text.text.trim();
    if (raw.isEmpty) return;
    final s = ref.read(settingsProvider).s;
    final notifier = ref.read(chatProvider.notifier);
    final editing = _editing;
    final reply = _replyTo;
    _text.clear();
    setState(() {
      _editing = null;
      _replyTo = null;
    });
    notifier.onComposerChanged(widget.conversationId, false);
    try {
      if (editing != null) {
        await notifier.editMessage(editing, raw);
      } else {
        await notifier.sendText(widget.conversationId, raw, replyToId: reply?.id);
      }
      _scrollToBottom(force: true);
    } catch (e) {
      if (mounted) {
        _text.text = raw;
        showSnack(context, errorText(e, s));
      }
    }
  }

  Future<void> _uploadAndSend(Uint8List bytes, String name, String mime) async {
    final s = ref.read(settingsProvider).s;
    final caption = _text.text.trim();
    try {
      await ref.read(chatProvider.notifier).sendFile(widget.conversationId, bytes: bytes, fileName: name, mime: mime, caption: caption.isEmpty ? null : caption);
      _text.clear();
      _scrollToBottom(force: true);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _pickImage({required bool video}) async {
    try {
      final f = await FilePicker.pickFile(type: video ? FileType.video : FileType.image);
      if (f == null) return;
      Uint8List? bytes;
      try {
        bytes = await f.readAsBytes();
      } catch (_) {
        if (f.path != null) bytes = await File(f.path!).readAsBytes();
      }
      if (bytes == null) return;
      await _uploadAndSend(bytes, f.name, guessMime(f.name));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  Future<void> _pickFile() async {
    try {
      final f = await FilePicker.pickFile();
      if (f == null) return;
      Uint8List? bytes;
      try {
        bytes = await f.readAsBytes();
      } catch (_) {
        if (f.path != null) bytes = await File(f.path!).readAsBytes();
      }
      if (bytes == null) return;
      await _uploadAndSend(bytes, f.name, guessMime(f.name));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  Future<void> _showAttachSheet() async {
    final s = ref.read(settingsProvider).s;
    final conv = ref.read(chatProvider).conversationById(widget.conversationId);
    final canMedia = conv?.canMedia ?? true;
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canMedia) ...[
              ListTile(leading: const Icon(Icons.image_outlined), title: Text(s.call('photo')), onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(video: false);
              }),
              ListTile(leading: const Icon(Icons.videocam_outlined), title: Text(s.call('video')), onTap: () {
                Navigator.pop(sheetContext);
                _pickImage(video: true);
              }),
              ListTile(leading: const Icon(Icons.attach_file_rounded), title: Text(s.call('file')), onTap: () {
                Navigator.pop(sheetContext);
                _pickFile();
              }),
            ],
            ListTile(
              leading: const Icon(Icons.poll_outlined),
              title: Text(s.fa ? 'نظرسنجی' : 'Poll'),
              onTap: () {
                Navigator.pop(sheetContext);
                showPollDialog(context, ref, widget.conversationId);
              },
            ),
            ListTile(
              leading: const Icon(Icons.emoji_emotions_outlined),
              title: Text(s.fa ? 'استیکر' : 'Sticker'),
              onTap: () {
                Navigator.pop(sheetContext);
                showStickerPicker(context, ref, widget.conversationId);
              },
            ),
            ListTile(
              leading: const Icon(Icons.gif_box_outlined),
              title: Text('GIF'),
              onTap: () {
                Navigator.pop(sheetContext);
                showGifPicker(context, ref, widget.conversationId);
              },
            ),
            ListTile(leading: const Icon(Icons.location_on_outlined), title: Text(s.call('location')), onTap: () {
              Navigator.pop(sheetContext);
              _shareLocation();
            }),
            ListTile(leading: const Icon(Icons.person_outline_rounded), title: Text(s.call('contact')), onTap: () {
              Navigator.pop(sheetContext);
              _shareContact();
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _shareLocation() async {
    final s = ref.read(settingsProvider).s;
    final lat = TextEditingController();
    final lng = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('shareLocation')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(s.fa ? 'مختصات جغرافیایی این دستگاه به‌صورت خودکار خوانده نمی‌شود. مختصات مورد تایید خود را وارد کنید.' : 'Coordinates are not read automatically. Enter the coordinates you want to share.', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            TextField(controller: lat, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Latitude')),
            const SizedBox(height: 8),
            TextField(controller: lng, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Longitude')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('send'))),
        ],
      ),
    );
    if (confirmed != true) return;
    final la = double.tryParse(lat.text.trim());
    final lo = double.tryParse(lng.text.trim());
    if (la == null || lo == null) {
      if (mounted) showSnack(context, s.fa ? 'مختصات نامعتبر است' : 'Invalid coordinates');
      return;
    }
    try {
      await ref.read(chatProvider.notifier).sendLocation(widget.conversationId, la, lo);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _shareContact() async {
    final s = ref.read(settingsProvider).s;
    final name = TextEditingController();
    final username = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('contact')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: InputDecoration(labelText: s.call('displayName'))),
            const SizedBox(height: 8),
            TextField(controller: username, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Username (optional)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('send'))),
        ],
      ),
    );
    if (confirmed != true || name.text.trim().isEmpty) return;
    try {
      await ref.read(chatProvider.notifier).sendContact(widget.conversationId, name.text.trim());
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _openCall({required bool video}) async {
    final conv = ref.read(chatProvider).conversationById(widget.conversationId);
    final peer = conv?.peer;
    if (peer == null) return;
    try {
      await ref.read(callProvider.notifier).startCall(peer, video ? 'video' : 'audio');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  Future<void> _openSearchInChat() async {
    final s = ref.read(settingsProvider).s;
    final query = TextEditingController();
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final all = ref.read(chatProvider).messages[widget.conversationId] ?? [];
          final q = query.text.trim().toLowerCase();
          final matches = q.isEmpty ? <Message>[] : all.where((m) => !m.isDeleted && (m.plaintext ?? '').toLowerCase().contains(q)).toList().reversed.take(50).toList();
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.6,
              child: Column(
                children: [
                  TextField(
                    controller: query,
                    autofocus: true,
                    onChanged: (_) => setSheetState(() {}),
                    decoration: InputDecoration(hintText: s.call('searchInChat'), prefixIcon: const Icon(Icons.search_rounded)),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: matches.isEmpty
                        ? Center(child: Text(q.isEmpty ? s.call('searchInChat') : (s.fa ? 'نتیجه‌ای پیدا نشد' : 'No results'), style: const TextStyle(color: Colors.grey)))
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, i) => ListTile(
                              title: Text(matches[i].plaintext ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                              subtitle: Text(formatDateTime(matches[i].createdAt), style: const TextStyle(fontSize: 11)),
                              onTap: () => Navigator.pop(sheetContext),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showMessageActions(Message m) {
    final s = ref.read(settingsProvider).s;
    final conv = ref.read(chatProvider).conversationById(widget.conversationId);
    if (conv == null) return;
    final isMine = m.senderId == ApiClient.instance.userId;
    final isLocal = m.id.startsWith('local_');
    final canEdit = isMine && !isLocal && !m.isDeleted;
    final canPin = !m.isDeleted && !isLocal && (conv.isPrivate || conv.isSelf || conv.isAdmin || isMine);
    final canDeleteAll = !m.isDeleted && !isLocal && (isMine || ((conv.isGroup || conv.isChannel) && conv.isAdmin));
    final isText = m.payload == null || (m.payload?['t'] == 'text');
    final notifier = ref.read(chatProvider.notifier);

    showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!m.isDeleted && !isLocal)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (final emoji in ['👍', '❤️', '😂', '😮', '😢', '🔥'])
                        InkWell(
                          borderRadius: BorderRadius.circular(30),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            notifier.toggleReaction(m, emoji);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(color: Theme.of(sheetContext).colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
                            child: Text(emoji, style: const TextStyle(fontSize: 20)),
                          ),
                        ),
                    ],
                  ),
                ),
              if (!m.isDeleted && !isLocal)
                ListTile(
                  leading: const Icon(Icons.reply_rounded),
                  title: Text(s.call('reply')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    setState(() {
                      _replyTo = m;
                      _editing = null;
                    });
                  },
                ),
              if (!m.isDeleted && (m.plaintext ?? '').isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: Text(s.call('copy')),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    await Clipboard.setData(ClipboardData(text: m.plaintext ?? ''));
                    if (mounted) showSnack(context, s.fa ? 'کپی شد' : 'Copied');
                  },
                ),
              if (canEdit && isText)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(s.call('edit')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    setState(() {
                      _editing = m;
                      _replyTo = null;
                      _text.text = m.plaintext ?? '';
                    });
                  },
                ),
              if (canPin)
                ListTile(
                  leading: Icon(m.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
                  title: Text(m.pinned ? s.call('unpin') : s.call('pin')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    notifier.togglePin(m);
                  },
                ),
              if (!m.isDeleted && !isLocal)
                ListTile(
                  leading: const Icon(Icons.forward_rounded),
                  title: Text(s.call('forward')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _forwardMessage(m);
                  },
                ),
              if (!m.isDeleted && !isLocal)
                ListTile(
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: Text(s.fa ? 'ذخیره در پیام‌های ذخیره‌شده' : 'Save to Saved Messages'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _forwardMessage(m, toSaved: true);
                  },
                ),
              if (m.localStatus == 'failed')
                ListTile(
                  leading: const Icon(Icons.refresh_rounded, color: NovaColors.danger),
                  title: Text(s.call('retry')),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    notifier.retryMessage(m);
                  },
                ),
              if (!m.isDeleted && !isLocal)
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: Text(s.call('deleteForMe')),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    try {
                      await notifier.deleteMessage(m, forEveryone: false);
                    } catch (e) {
                      if (mounted) showSnack(context, errorText(e, s));
                    }
                  },
                ),
              if (canDeleteAll)
                ListTile(
                  leading: const Icon(Icons.delete_forever_rounded, color: NovaColors.danger),
                  title: Text(s.call('deleteForAll'), style: const TextStyle(color: NovaColors.danger)),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    try {
                      await notifier.deleteMessage(m, forEveryone: true);
                    } catch (e) {
                      if (mounted) showSnack(context, errorText(e, s));
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _forwardMessage(Message m, {bool toSaved = false}) async {
    final s = ref.read(settingsProvider).s;
    final chat = ref.read(chatProvider.notifier);
    if (toSaved) {
      try {
        final conv = await chat.startSelfChat();
        await chat.forwardMessage(m, [conv.id]);
        if (mounted) showSnack(context, s.fa ? 'در پیام‌های ذخیره‌شده ذخیره شد' : 'Saved to Saved Messages');
      } catch (e) {
        if (mounted) showSnack(context, errorText(e, s));
      }
      return;
    }
    final conversations = ref.read(chatProvider).conversations.where((c) => c.id != widget.conversationId && c.canPost).toList();
    final selected = <String>{};
    await showModalBottomSheet(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: SizedBox(
            height: 460,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(s.call('forward'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
                Expanded(
                  child: conversations.isEmpty
                      ? Center(child: Text(s.call('noChats')))
                      : ListView.builder(
                          itemCount: conversations.length,
                          itemBuilder: (_, i) {
                            final c = conversations[i];
                            return CheckboxListTile(
                              value: selected.contains(c.id),
                              secondary: NovaAvatar(name: c.title, size: 40),
                              title: Text(c.isSelf ? s.call('savedMessages') : c.title),
                              onChanged: (v) {
                                setSheetState(() {
                                  if (v == true) {
                                    selected.add(c.id);
                                  } else {
                                    selected.remove(c.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: GradientButton(
                    label: '${s.call('forward')} (${selected.length})',
                    onPressed: selected.isEmpty
                        ? null
                        : () async {
                            Navigator.pop(sheetContext);
                            try {
                              await chat.forwardMessage(m, selected.toList());
                              if (mounted) showSnack(context, s.fa ? 'هدایت شد' : 'Forwarded');
                            } catch (e) {
                              if (mounted) showSnack(context, errorText(e, s));
                            }
                          },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final state = ref.watch(chatProvider);
    final conv = state.conversationById(widget.conversationId);
    if (conv == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s.call('chats'))),
        body: Center(child: Text(s.call('loading'))),
      );
    }
    final messages = state.messages[widget.conversationId] ?? [];
    if (messages.length != _lastMessageCount) {
      _lastMessageCount = messages.length;
      _scrollToBottom();
    }
    final typing = state.typing.any((k) => k.startsWith('${conv.id}:'));
    final pinned = messages.where((m) => m.pinned && !m.isDeleted).toList();
    final isPrivate = conv.isPrivate;

    String subtitle;
    if (typing) {
      subtitle = s.call('typing');
    } else if (conv.isPrivate && conv.peer != null) {
      if (conv.peer!.online) {
        subtitle = s.call('online');
      } else if (conv.peer!.lastSeenAt != null) {
        subtitle = '${s.call('offline')} ${formatDateTime(conv.peer!.lastSeenAt!)}';
      } else {
        subtitle = s.call('offline');
      }
    } else if (conv.isSelf) {
      subtitle = s.fa ? 'یادداشت‌های شخصی' : 'Personal notes';
    } else if (conv.isChannel) {
      subtitle = '${conv.memberCount} ${s.call('subscribers')}';
    } else {
      subtitle = '${conv.memberCount} ${s.call('members')}';
    }

    final replyTarget = _replyTo == null ? null : messages.where((m) => m.id == _replyTo!.id).toList();
    final editingVisible = _editing != null;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            conv.isPrivate && conv.peer != null
                ? NovaAvatar(name: conv.peer!.displayName, size: 38, online: conv.peer!.online)
                : NovaAvatar(name: conv.title, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(conv.isSelf ? s.call('savedMessages') : conv.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                      if (conv.isPrivate && conv.peer?.isVerified == true)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(Icons.verified_rounded, color: NovaColors.cyan, size: 16),
                        ),
                    ],
                  ),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: typing ? NovaColors.cyan : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55))),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (conv.isPrivate && conv.peer != null) ...[
            IconButton(icon: const Icon(Icons.call_outlined), tooltip: s.call('voiceCall'), onPressed: () => _openCall(video: false)),
            IconButton(icon: const Icon(Icons.videocam_outlined), tooltip: s.call('videoCall'), onPressed: () => _openCall(video: true)),
          ],
          if (conv.isGroup || conv.isChannel)
            IconButton(
              icon: const Icon(Icons.info_outline_rounded),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => conv.isGroup ? GroupDetailsScreen(conversationId: conv.id) : ChannelDetailsScreen(conversationId: conv.id),
              )),
            ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              final notifier = ref.read(chatProvider.notifier);
              switch (value) {
                case 'search':
                  _openSearchInChat();
                  break;
                case 'gallery':
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => MediaGalleryScreen(conversationId: conv.id)));
                  break;
                case 'clear':
                  try {
                    await notifier.clearHistory(conv.id);
                  } catch (_) {}
                  break;
                case 'pin':
                  await notifier.updateConversationPrefs(conv.id, pinned: !conv.pinned);
                  break;
                case 'mute':
                  final muted = conv.mutedUntil != null && conv.mutedUntil! > DateTime.now().millisecondsSinceEpoch;
                  await notifier.updateConversationPrefs(conv.id, mutedUntil: muted ? null : DateTime.now().add(const Duration(hours: 8)).millisecondsSinceEpoch, clearMute: muted);
                  break;
                case 'archive':
                  await notifier.updateConversationPrefs(conv.id, archived: !conv.archived);
                  break;
                case 'profile':
                  if (conv.peer != null) {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => UserProfileScreen(user: conv.peer!)));
                  }
                  break;
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'search', child: Text(s.call('searchInChat'))),
              PopupMenuItem(value: 'gallery', child: Text(s.call('gallery'))),
              if (conv.isPrivate || conv.isSelf || conv.isGroup) PopupMenuItem(value: 'profile', child: Text(s.call('profile'))),
              PopupMenuItem(value: 'pin', child: Text(conv.pinned ? s.call('unpin') : s.call('pin'))),
              PopupMenuItem(value: 'mute', child: Text(s.call('mute'))),
              PopupMenuItem(value: 'archive', child: Text(s.call('archive'))),
              if (!conv.isChannel) PopupMenuItem(value: 'clear', child: Text(s.call('clearHistory'))),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (isPrivate)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 12),
              color: NovaColors.cyan.withValues(alpha: 0.08),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.lock_rounded, size: 12, color: NovaColors.cyan),
                  const SizedBox(width: 6),
                  Flexible(child: Text(s.call('encryptedHint'), style: const TextStyle(fontSize: 11, color: NovaColors.cyan))),
                ],
              ),
            ),
          if (conv.isGroup || conv.isChannel)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 12),
              color: Colors.orange.withValues(alpha: 0.08),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.shield_outlined, size: 12, color: Colors.orange),
                  const SizedBox(width: 6),
                  Flexible(child: Text(s.call('notEncrypted'), style: const TextStyle(fontSize: 11, color: Colors.orange))),
                ],
              ),
            ),
          if (pinned.isNotEmpty)
            InkWell(
              onTap: () => showModalBottomSheet(
                context: context,
                builder: (sheetContext) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final p in pinned)
                        ListTile(
                          leading: const Icon(Icons.push_pin_rounded, color: NovaColors.violet),
                          title: Text((p.plaintext ?? '').isEmpty ? s.call('attach') : (p.plaintext ?? ''), maxLines: 3, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              ref.read(chatProvider.notifier).togglePin(p);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(14)),
                child: Row(
                  children: [
                    const Icon(Icons.push_pin_rounded, size: 16, color: NovaColors.violet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pinned.length > 1 ? '${pinned.length} ${s.call('pin')}' : ((pinned.first.plaintext ?? '').isEmpty ? s.call('pin') : (pinned.first.plaintext ?? '')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: messages.isEmpty
                ? EmptyState(icon: Icons.waving_hand_outlined, title: s.fa ? 'اولین پیام را بفرستید' : 'Send the first message')
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final m = messages[index];
                      final previous = index > 0 ? messages[index - 1] : null;
                      final showDay = previous == null || !_sameDay(previous.createdAt, m.createdAt);
                      Message? replied;
                      if (m.replyToId != null) {
                        for (final candidate in messages) {
                          if (candidate.id == m.replyToId) {
                            replied = candidate;
                            break;
                          }
                        }
                      }
                      return Column(
                        children: [
                          if (showDay)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
                                child: Text(formatDay(m.createdAt, s), style: const TextStyle(fontSize: 11)),
                              ),
                            ),
                          MessageBubble(
                            message: m,
                            conversation: conv,
                            s: s,
                            repliedMessage: replied,
                            onLongPress: () => _showMessageActions(m),
                            onRetry: () => ref.read(chatProvider.notifier).retryMessage(m),
                            onReactionTap: (emoji) => ref.read(chatProvider.notifier).toggleReaction(m, emoji),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          if (conv.isChannel && !conv.canPost)
            Container(
              padding: const EdgeInsets.all(14),
              width: double.infinity,
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
              child: Text(s.fa ? 'فقط مدیران این کانال می‌توانند پست ارسال کنند.' : 'Only channel admins can post.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
            )
          else if (conv.isGroup && !conv.canPost)
            Container(
              padding: const EdgeInsets.all(14),
              width: double.infinity,
              color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
              child: Text(s.fa ? 'ارسال پیام برای شما محدود شده است.' : 'Sending messages is restricted for you.', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
            )
          else
            _buildComposer(context, s, conv, replyTarget, editingVisible),
        ],
      ),
    );
  }

  bool _sameDay(int a, int b) {
    final da = DateTime.fromMillisecondsSinceEpoch(a);
    final db = DateTime.fromMillisecondsSinceEpoch(b);
    return da.year == db.year && da.month == db.month && da.day == db.day;
  }

  Widget _buildComposer(BuildContext context, NovaStrings s, Conversation conv, List<Message>? replyTarget, bool editingVisible) {
    final state = ref.watch(chatProvider);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark ? NovaColors.navySoft : Colors.white,
          border: Border(top: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.3))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyTo != null || editingVisible)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: NovaColors.violet.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border(left: BorderSide(color: NovaColors.violet, width: 3)),
                ),
                child: Row(
                  children: [
                    Icon(editingVisible ? Icons.edit_outlined : Icons.reply_rounded, size: 16, color: NovaColors.violet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        editingVisible ? '${s.call('edit')}: ${_editing?.plaintext ?? ''}' : '${s.call('reply')}: ${replyTarget?.isNotEmpty == true ? (replyTarget!.first.plaintext ?? '') : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => setState(() {
                        _replyTo = null;
                        _editing = null;
                        if (editingVisible) _text.clear();
                      }),
                    ),
                  ],
                ),
              ),
            if (state.uploading)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: LinearProgressIndicator(minHeight: 3, color: NovaColors.cyan),
              ),
            if (_recording)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    const Icon(Icons.fiber_manual_record_rounded, color: NovaColors.danger, size: 16),
                    const SizedBox(width: 8),
                    Text(
                      '${_recordElapsed.inMinutes}:${(_recordElapsed.inSeconds % 60).toString().padLeft(2, '0')}',
                      style: const TextStyle(fontWeight: FontWeight.w700, textDirection: TextDirection.ltr),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(s.fa ? 'در حال ضبط پیام صوتی...' : 'Recording voice message...', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.grey))),
                    IconButton(
                      tooltip: s.call('cancel'),
                      icon: const Icon(Icons.delete_outline_rounded, color: NovaColors.danger),
                      onPressed: () => _stopRecording(send: false),
                    ),
                    Container(
                      decoration: const BoxDecoration(gradient: NovaColors.brandGradient, shape: BoxShape.circle),
                      child: IconButton(
                        icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                        onPressed: () => _stopRecording(send: true),
                      ),
                    ),
                  ],
                ),
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    color: NovaColors.violet,
                    onPressed: _showAttachSheet,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      onChanged: (v) => ref.read(chatProvider.notifier).onComposerChanged(widget.conversationId, v.trim().isNotEmpty),
                      decoration: InputDecoration(hintText: s.call('sendMessage'), isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (_text.text.trim().isEmpty && !editingVisible)
                    Container(
                      decoration: const BoxDecoration(gradient: NovaColors.accentGradient, shape: BoxShape.circle),
                      child: IconButton(
                        tooltip: s.fa ? 'پیام صوتی' : 'Voice message',
                        icon: const Icon(Icons.mic_rounded, color: Colors.white, size: 20),
                        onPressed: _startRecording,
                      ),
                    )
                  else
                    Container(
                      decoration: const BoxDecoration(gradient: NovaColors.brandGradient, shape: BoxShape.circle),
                      child: IconButton(
                        icon: Icon(editingVisible ? Icons.check_rounded : Icons.send_rounded, color: Colors.white, size: 20),
                        onPressed: _send,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class MessageBubble extends ConsumerWidget {
  final Message message;
  final Conversation conversation;
  final NovaStrings s;
  final Message? repliedMessage;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;
  final void Function(String emoji) onReactionTap;

  const MessageBubble({
    super.key,
    required this.message,
    required this.conversation,
    required this.s,
    this.repliedMessage,
    required this.onLongPress,
    required this.onRetry,
    required this.onReactionTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = message;
    final isMine = m.senderId == ApiClient.instance.userId;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isMine ? Colors.white : (isDark ? Colors.white : NovaColors.lightText);
    final kind = (m.payload?['t'] ?? m.type) as String;
    final payload = m.payload;

    return Align(
      alignment: isMine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          gradient: isMine ? NovaColors.brandGradient : null,
          color: isMine ? null : (isDark ? NovaColors.surfaceDark : Colors.white),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(isMine ? 18 : 5),
            topRight: Radius.circular(isMine ? 5 : 18),
            bottomLeft: const Radius.circular(18),
            bottomRight: const Radius.circular(18),
          ),
          border: isMine ? null : Border.all(color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (repliedMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: isMine ? Colors.white.withValues(alpha: 0.16) : NovaColors.violet.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border(left: BorderSide(color: isMine ? Colors.white70 : NovaColors.violet, width: 3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          repliedMessage!.senderId == ApiClient.instance.userId ? (s.fa ? 'شما' : 'You') : (conversation.peer?.displayName ?? (s.fa ? 'پیام' : 'Message')),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isMine ? Colors.white : NovaColors.violet),
                        ),
                        Text(
                          repliedMessage!.isDeleted ? (s.fa ? 'پیام حذف شد' : 'Deleted message') : (repliedMessage!.plaintext ?? (s.fa ? 'پیوست' : 'Attachment')),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: isMine ? Colors.white70 : null),
                        ),
                      ],
                    ),
                  ),
                _BubbleContent(message: m, kind: kind, payload: payload, isMine: isMine, textColor: textColor, s: s),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (m.encrypted && !m.decryptFailed) ...[
                      Icon(Icons.lock_rounded, size: 11, color: isMine ? Colors.white70 : NovaColors.cyan),
                      const SizedBox(width: 3),
                    ],
                    Text(
                      formatTime(m.createdAt).replaceAll(RegExp(r'\s?[AP]M', caseSensitive: false), ''),
                      style: TextStyle(fontSize: 10, color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5)),
                    ),
                    if (m.editedAt != null) ...[
                      const SizedBox(width: 4),
                      Text(s.fa ? 'ویرایش' : 'edited', style: TextStyle(fontSize: 10, color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5))),
                    ],
                    if (m.pinned) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.push_pin_rounded, size: 11, color: isMine ? Colors.white70 : NovaColors.violet),
                    ],
                    if (conversation.isChannel) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.visibility_outlined, size: 11, color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5)),
                      const SizedBox(width: 2),
                      Text('${m.views}', style: TextStyle(fontSize: 10, color: isMine ? Colors.white70 : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5))),
                    ],
                    if (isMine) ...[
                      const SizedBox(width: 4),
                      _statusIcon(context, m, s, onRetry),
                    ],
                  ],
                ),
                if (m.reactions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final r in m.reactions)
                          GestureDetector(
                            onTap: () => onReactionTap(r.emoji),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: m.myReactions.contains(r.emoji)
                                    ? (isMine ? Colors.white.withValues(alpha: 0.28) : NovaColors.violet.withValues(alpha: 0.22))
                                    : (isMine ? Colors.white.withValues(alpha: 0.14) : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.7)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text('${r.emoji} ${r.count}', style: TextStyle(fontSize: 12, color: isMine ? Colors.white : textColor)),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusIcon(BuildContext context, Message m, NovaStrings s, VoidCallback onRetry) {
    switch (m.localStatus) {
      case 'pending':
        return Icon(Icons.schedule_rounded, size: 12, color: Colors.white70);
      case 'sending':
        return const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: Colors.white70));
      case 'sent':
        return const Icon(Icons.check_rounded, size: 13, color: Colors.white70);
      case 'delivered':
        return const Icon(Icons.done_all_rounded, size: 13, color: Colors.white70);
      case 'read':
        return const Icon(Icons.done_all_rounded, size: 13, color: NovaColors.cyan);
      case 'failed':
        return GestureDetector(
          onTap: onRetry,
          child: const Icon(Icons.error_outline_rounded, size: 14, color: Colors.white),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

class _BubbleContent extends StatelessWidget {
  final Message message;
  final String kind;
  final Map<String, dynamic>? payload;
  final bool isMine;
  final Color textColor;
  final NovaStrings s;

  const _BubbleContent({required this.message, required this.kind, required this.payload, required this.isMine, required this.textColor, required this.s});

  @override
  Widget build(BuildContext context) {
    final m = message;
    if (m.isDeleted) {
      return Text(s.fa ? 'پیام حذف شد' : 'Message deleted', style: TextStyle(fontStyle: FontStyle.italic, fontSize: 13, color: isMine ? Colors.white70 : Colors.grey));
    }
    if (m.decryptFailed) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_rounded, size: 16, color: NovaColors.cyan),
          const SizedBox(width: 6),
          Flexible(child: Text(s.fa ? 'این پیام برای دستگاه دیگری رمزنگاری شده است' : 'This message is encrypted for another device', style: TextStyle(fontSize: 12, color: textColor))),
        ],
      );
    }
    final caption = m.plaintext ?? '';
    switch (kind) {
      case 'image':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MediaThumb(message: m, s: s),
            if (caption.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(caption, style: TextStyle(fontSize: 14, color: textColor))),
          ],
        );
      case 'audio':
        if (payload?['voice'] == true) {
          return _VoiceBubble(message: m, isMine: isMine, textColor: textColor, s: s);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FileCard(message: m, kind: kind, payload: payload, isMine: isMine, textColor: textColor, s: s),
            if (caption.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(caption, style: TextStyle(fontSize: 14, color: textColor))),
          ],
        );
      case 'video':
      case 'file':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FileCard(message: m, kind: kind, payload: payload, isMine: isMine, textColor: textColor, s: s),
            if (caption.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(caption, style: TextStyle(fontSize: 14, color: textColor))),
          ],
        );
      case 'poll':
        return _PollView(message: m, payload: payload ?? const <String, dynamic>{}, isMine: isMine, textColor: textColor, s: s);
      case 'sticker':
        final emoji = (payload?['emoji'] ?? '').toString();
        if (emoji.isNotEmpty) return Text(emoji, style: const TextStyle(fontSize: 54, height: 1.2));
        return _MediaThumb(message: m, s: s);
      case 'gif':
        return _MediaThumb(message: m, s: s);
      case 'location':
        final lat = payload?['lat'] ?? m.location?['lat'];
        final lng = payload?['lng'] ?? m.location?['lng'];
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.location_on_rounded, size: 18, color: isMine ? Colors.white : NovaColors.cyan),
            const SizedBox(width: 6),
            Flexible(child: Text('${lat ?? ''}, ${lng ?? ''}', style: TextStyle(fontSize: 14, color: textColor), textDirection: TextDirection.ltr)),
          ],
        );
      case 'contact':
        final name = payload?['name'] ?? m.contactCard?['name'] ?? '';
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.person_rounded, size: 18, color: isMine ? Colors.white : NovaColors.violet),
            const SizedBox(width: 6),
            Flexible(child: Text('$name', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: textColor))),
          ],
        );
      default:
        return Text(caption.isEmpty ? (m.body) : caption, style: TextStyle(fontSize: 15, height: 1.45, color: textColor));
    }
  }
}

class _MediaThumb extends ConsumerStatefulWidget {
  final Message message;
  final NovaStrings s;
  const _MediaThumb({required this.message, required this.s});

  @override
  ConsumerState<_MediaThumb> createState() => _MediaThumbState();
}

class _MediaThumbState extends ConsumerState<_MediaThumb> {
  bool _requested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (_requested) return;
      _requested = true;
      await ref.read(chatProvider.notifier).loadMedia(widget.message);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    final a = widget.message.payload?['a'] as Map<String, dynamic>?;
    final id = a?['id'] as String?;
    if (id == null) return const SizedBox.shrink();
    final bytes = state.mediaCache[id];
    if (bytes == null) {
      return InkWell(
        onTap: () => ref.read(chatProvider.notifier).loadMedia(widget.message),
        child: Container(
          width: 220,
          height: 150,
          decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(12)),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.image_outlined, size: 32, color: Colors.white70),
                const SizedBox(height: 6),
                Text(widget.s.fa ? 'دریافت تصویر' : 'Load image', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MediaViewerScreen(message: widget.message, bytes: bytes, title: (a?['fileName'] ?? 'image') as String),
      )),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(bytes, width: 230, height: 170, fit: BoxFit.cover, gaplessPlayback: true),
      ),
    );
  }
}

class _FileCard extends ConsumerStatefulWidget {
  final Message message;
  final String kind;
  final Map<String, dynamic>? payload;
  final bool isMine;
  final Color textColor;
  final NovaStrings s;
  const _FileCard({required this.message, required this.kind, required this.payload, required this.isMine, required this.textColor, required this.s});

  @override
  ConsumerState<_FileCard> createState() => _FileCardState();
}

class _FileCardState extends ConsumerState<_FileCard> {
  bool _busy = false;

  Future<void> _save() async {
    final s = widget.s;
    setState(() => _busy = true);
    final path = await ref.read(chatProvider.notifier).saveMediaToDisk(widget.message);
    if (!mounted) return;
    setState(() => _busy = false);
    if (path != null) {
      showSnack(context, s.fa ? 'ذخیره شد: $path' : 'Saved to: $path');
    } else {
      showSnack(context, s.fa ? 'دریافت فایل ناموفق بود' : 'Download failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.payload?['a'] as Map<String, dynamic>?;
    final fileName = (a?['fileName'] ?? (widget.s.fa ? 'فایل' : 'File')) as String;
    final mime = (a?['mime'] ?? '') as String;
    final size = (a?['size'] as num?)?.toInt() ?? 0;
    final icon = widget.kind == 'video'
        ? Icons.videocam_rounded
        : (widget.kind == 'audio' ? Icons.mic_rounded : Icons.insert_drive_file_rounded);
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: widget.isMine ? Colors.white.withValues(alpha: 0.14) : Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: widget.isMine ? Colors.white : NovaColors.violet, size: 26),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: widget.textColor)),
                Text('${formatBytes(size)}${mime.isNotEmpty ? ' • $mime' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: widget.isMine ? Colors.white70 : Colors.grey)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : IconButton(
                  tooltip: widget.s.fa ? 'ذخیره فایل' : 'Save file',
                  icon: Icon(Icons.download_rounded, color: widget.isMine ? Colors.white : NovaColors.violet, size: 22),
                  onPressed: _save,
                ),
        ],
      ),
    );
  }
}

class _VoiceBubble extends ConsumerStatefulWidget {
  final Message message;
  final bool isMine;
  final Color textColor;
  final NovaStrings s;
  const _VoiceBubble({required this.message, required this.isMine, required this.textColor, required this.s});

  @override
  ConsumerState<_VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends ConsumerState<_VoiceBubble> {
  final AudioPlayer _player = AudioPlayer();
  bool _ready = false;
  bool _playing = false;
  bool _loading = false;
  double _speed = 1.0;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    final s = widget.s;
    if (_playing) {
      await _player.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    try {
      if (!_ready) {
        setState(() => _loading = true);
        final bytes = await ref.read(chatProvider.notifier).loadMedia(widget.message);
        if (bytes == null) {
          if (mounted) {
            setState(() => _loading = false);
            showSnack(context, s.fa ? 'فایل صوتی در دسترس نیست' : 'Voice file is not available');
          }
          return;
        }
        final dir = await getTemporaryDirectory();
        final file = File(p.join(dir.path, 'nova_voice_${widget.message.id}.m4a'));
        await file.writeAsBytes(bytes);
        await _player.setSource(DeviceFileSource(file.path));
        _ready = true;
      }
      await _player.setPlaybackRate(_speed);
      await _player.resume();
      if (mounted) {
        setState(() {
          _playing = true;
          _loading = false;
        });
      }
      unawaited(_player.onPlayerComplete.first.then((_) {
        if (mounted) setState(() => _playing = false);
      }));
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _playing = false;
        });
        showSnack(context, widget.s.fa ? 'پخش صدا ناموفق بود' : 'Playback failed');
      }
    }
  }

  void _cycleSpeed() {
    setState(() => _speed = _speed == 1.0 ? 1.5 : (_speed == 1.5 ? 2.0 : 1.0));
    if (_playing) unawaited(_player.setPlaybackRate(_speed));
  }

  @override
  Widget build(BuildContext context) {
    final dur = (widget.message.payload?['dur'] as num?)?.toInt() ?? 0;
    final seconds = (dur / 1000).round();
    final label = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          icon: _loading
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Icon(
                  _playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                  size: 36,
                  color: widget.isMine ? Colors.white : NovaColors.violet,
                ),
          onPressed: _loading ? null : _toggle,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 20, color: widget.isMine ? Colors.white : NovaColors.violet),
            Text(label, style: TextStyle(fontSize: 10, color: widget.textColor), textDirection: TextDirection.ltr),
          ],
        ),
        const SizedBox(width: 6),
        GestureDetector(
          onTap: _cycleSpeed,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: widget.isMine ? Colors.white24 : NovaColors.violet.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('${_speed}x', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: widget.textColor)),
          ),
        ),
      ],
    );
  }
}

class _PollView extends ConsumerWidget {
  final Message message;
  final Map<String, dynamic> payload;
  final bool isMine;
  final Color textColor;
  final NovaStrings s;
  const _PollView({required this.message, required this.payload, required this.isMine, required this.textColor, required this.s});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final question = (payload['question'] ?? payload['text'] ?? '').toString();
    final options = ((payload['options'] as List?) ?? const []).map((e) => e.toString()).toList();
    final counts = ((payload['counts'] as List?) ?? const []).map((e) => (e as num).toInt()).toList();
    final myVotes = ((payload['myVotes'] as List?) ?? const []).map((e) => (e as num).toInt()).toSet();
    final total = (payload['totalVotes'] as num?)?.toInt() ?? 0;
    final multiple = payload['multiple'] == true;
    final locked = message.id.startsWith('local_');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.poll_rounded, size: 16, color: isMine ? Colors.white : NovaColors.violet),
            const SizedBox(width: 6),
            Text(s.fa ? 'نظرسنجی' : 'Poll', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isMine ? Colors.white70 : NovaColors.violet)),
            if (multiple)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(s.fa ? 'چند گزینه‌ای' : 'multiple', style: TextStyle(fontSize: 10, color: isMine ? Colors.white70 : Colors.grey)),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(question, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: textColor)),
        const SizedBox(height: 8),
        for (var i = 0; i < options.length; i++) _option(context, ref, i, options[i], counts, myVotes, total, locked),
        Text('$total ${s.fa ? 'رأی' : 'votes'}', style: TextStyle(fontSize: 11, color: isMine ? Colors.white70 : Colors.grey)),
      ],
    );
  }

  Widget _option(BuildContext context, WidgetRef ref, int index, String label, List<int> counts, Set<int> myVotes, int total, bool locked) {
    final count = index < counts.length ? counts[index] : 0;
    final fraction = total > 0 ? (count / total).clamp(0.0, 1.0) : 0.0;
    final selected = myVotes.contains(index);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: locked ? null : () => ref.read(chatProvider.notifier).votePoll(message, index),
        child: Container(
          width: 220,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isMine ? Colors.white.withValues(alpha: selected ? 0.30 : 0.14) : NovaColors.violet.withValues(alpha: selected ? 0.20 : 0.07),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? (isMine ? Colors.white : NovaColors.violet) : Colors.transparent),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    heightFactor: 1,
                    widthFactor: fraction,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isMine ? Colors.white.withValues(alpha: 0.18) : NovaColors.violet.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 16, color: isMine ? Colors.white : NovaColors.violet),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(label, style: TextStyle(fontSize: 13, color: textColor, fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
                  ),
                  Text('$count', style: TextStyle(fontSize: 11, color: isMine ? Colors.white70 : Colors.grey)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MediaViewerScreen extends ConsumerStatefulWidget {
  final Message message;
  final Uint8List bytes;
  final String title;
  const MediaViewerScreen({super.key, required this.message, required this.bytes, required this.title});

  @override
  ConsumerState<MediaViewerScreen> createState() => _MediaViewerScreenState();
}

class _MediaViewerScreenState extends ConsumerState<MediaViewerScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, style: const TextStyle(fontSize: 14)),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded),
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    final path = await ref.read(chatProvider.notifier).saveMediaToDisk(widget.message);
                    if (!mounted) return;
                    setState(() => _busy = false);
                    final s = ref.read(settingsProvider).s;
                    showSnack(context, path != null ? (s.fa ? 'ذخیره شد: $path' : 'Saved to: $path') : (s.fa ? 'ذخیره ناموفق بود' : 'Save failed'));
                  },
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4,
          child: Image.memory(widget.bytes, fit: BoxFit.contain),
        ),
      ),
    );
  }
}

class CallOverlay extends ConsumerStatefulWidget {
  const CallOverlay({super.key});

  @override
  ConsumerState<CallOverlay> createState() => _CallOverlayState();
}

class _CallOverlayState extends ConsumerState<CallOverlay> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _statusText(CallViewState call, NovaStrings s) {
    switch (call.status) {
      case 'ringing':
        return call.outgoing ? (s.fa ? 'در حال زنگ زدن...' : 'Ringing...') : s.call('incomingCall');
      case 'incoming':
        return s.call('incomingCall');
      case 'connecting':
        return s.fa ? 'در حال اتصال...' : 'Connecting...';
      case 'reconnecting':
        return s.fa ? 'اتصال مجدد...' : 'Reconnecting...';
      case 'ended':
        return call.error ?? (s.fa ? 'تماس پایان یافت' : 'Call ended');
      case 'connected':
        if (call.startedAt == null) return s.fa ? 'متصل شد' : 'Connected';
        final secs = ((DateTime.now().millisecondsSinceEpoch - call.startedAt!) / 1000).floor();
        final m = (secs ~/ 60).toString().padLeft(2, '0');
        final sec = (secs % 60).toString().padLeft(2, '0');
        return '$m:$sec';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(callProvider);
    if (!call.active) return const SizedBox.shrink();
    final s = ref.watch(settingsProvider).s;
    final notifier = ref.read(callProvider.notifier);
    final isVideo = call.type == 'video';
    final connected = call.status == 'connected';

    return Material(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF050817), NovaColors.navySoft, Color(0xFF1A1650)], begin: Alignment.topCenter, end: Alignment.bottomCenter),
        ),
        child: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 24),
              NovaAvatar(name: call.peerName ?? 'NOVA', size: 96),
              const SizedBox(height: 14),
              Text(call.peerName ?? '', style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(_statusText(call, s), style: const TextStyle(color: Colors.white70, fontSize: 14)),
              if (call.error != null) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(call.error!, textAlign: TextAlign.center, style: const TextStyle(color: NovaColors.danger, fontSize: 12)),
                ),
              ],
              const SizedBox(height: 20),
              Expanded(
                child: isVideo && call.status != 'ended'
                    ? Stack(
                        children: [
                          Positioned.fill(
                            child: connected
                                ? RTCVideoView(
                                    CallMedia.remoteRenderer,
                                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                                    mirror: false,
                                  )
                                : Container(
                                    color: Colors.black54,
                                    alignment: Alignment.center,
                                    child: Text(s.fa ? 'در انتظار تصویر طرف مقابل...' : 'Waiting for the other camera...', style: const TextStyle(color: Colors.white38, fontSize: 13)),
                                  ),
                          ),
                          if (!call.cameraOff)
                            Positioned(
                              top: 12,
                              right: 12,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: SizedBox(
                                  width: 110,
                                  height: 150,
                                  child: RTCVideoView(CallMedia.localRenderer, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
                                ),
                              ),
                            ),
                        ],
                      )
                    : Center(child: Text(isVideo ? (s.fa ? 'دوربین پس از اتصال نمایش داده می‌شود' : 'Video appears after connection') : (s.fa ? 'تماس صوتی امن' : 'Secure voice call'), style: const TextStyle(color: Colors.white38, fontSize: 13))),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
                child: call.status == 'ended'
                    ? const SizedBox(height: 56)
                    : call.status == 'incoming'
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _CallButton(icon: Icons.call_end_rounded, color: NovaColors.danger, label: s.call('decline'), onTap: () => notifier.decline()),
                          _CallButton(icon: isVideo ? Icons.videocam_rounded : Icons.call_rounded, color: NovaColors.success, label: s.call('accept'), onTap: () => notifier.accept()),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _CallButton(
                            icon: call.muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                            color: call.muted ? Colors.white24 : Colors.white12,
                            label: s.call('muteMic'),
                            onTap: notifier.toggleMute,
                          ),
                          if (isVideo)
                            _CallButton(
                              icon: call.cameraOff ? Icons.videocam_off_rounded : Icons.videocam_rounded,
                              color: call.cameraOff ? Colors.white24 : Colors.white12,
                              label: s.call('cameraOff'),
                              onTap: notifier.toggleCamera,
                            ),
                          if (isVideo && connected)
                            _CallButton(
                              icon: Icons.cameraswitch_rounded,
                              color: Colors.white12,
                              label: s.fa ? 'تعویض دوربین' : 'Switch camera',
                              onTap: () => notifier.switchCamera(),
                            ),
                          _CallButton(icon: Icons.call_end_rounded, color: NovaColors.danger, label: s.call('endCall'), onTap: () => notifier.endCall()),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
  const _CallButton({required this.icon, required this.color, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: IconButton(
            iconSize: 30,
            padding: const EdgeInsets.all(16),
            icon: Icon(icon, color: Colors.white),
            onPressed: onTap,
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ],
    );
  }
}
