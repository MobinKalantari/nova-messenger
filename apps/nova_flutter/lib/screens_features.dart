import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';
import 'screens_chat.dart';
import 'security.dart';
import 'state.dart';
import 'widgets.dart';

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

final Map<String, Uint8List> _libraryImageCache = {};

Future<Uint8List?> _libraryImage(String attachmentId) async {
  if (_libraryImageCache.containsKey(attachmentId)) return _libraryImageCache[attachmentId];
  try {
    final bytes = await ApiClient.instance.downloadFile(attachmentId);
    _libraryImageCache[attachmentId] = bytes;
    return bytes;
  } catch (_) {
    return null;
  }
}

String _pickedName = 'file.gif';

Future<Uint8List?> _pickWithName(FileType? type) async {
  try {
    final f = type == null ? await FilePicker.pickFile() : await FilePicker.pickFile(type: type);
    if (f == null) return null;
    _pickedName = f.name;
    Uint8List? bytes;
    try {
      bytes = await f.readAsBytes();
    } catch (_) {
      if (f.path != null) bytes = await File(f.path!).readAsBytes();
    }
    return bytes;
  } catch (_) {
    return null;
  }
}

const Map<String, List<Color>> storyBackgrounds = {
  'violet': [Color(0xFF7C4DFF), Color(0xFF2F6BFF)],
  'electric': [Color(0xFF2F6BFF), Color(0xFF19E3D1)],
  'cyan': [Color(0xFF19E3D1), Color(0xFF0E7490)],
  'sunset': [Color(0xFFFF7A59), Color(0xFFFF5470)],
  'forest': [Color(0xFF2ED47A), Color(0xFF0F766E)],
  'midnight': [Color(0xFF0E1530), Color(0xFF4C1D95)],
};

// ---------------------------------------------------------------------------
// Stories
// ---------------------------------------------------------------------------

class StoriesStrip extends ConsumerWidget {
  const StoriesStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).s;
    final groups = ref.watch(chatProvider).storyGroups;
    final mineIdx = groups.indexWhere((g) => g.mine);
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          _StoryTile(
            label: mineIdx >= 0 ? (s.fa ? 'استوری شما' : 'Your story') : (s.fa ? 'افزودن استوری' : 'Add story'),
            hasUnviewed: mineIdx >= 0 && groups[mineIdx].hasUnviewed,
            avatar: NovaAvatar(name: mineIdx >= 0 ? groups[mineIdx].user.displayName : 'N', size: 58),
            showPlus: true,
            onTap: () async {
              if (mineIdx >= 0) {
                _openViewer(context, groups, mineIdx);
              } else {
                await showStoryComposer(context, ref);
              }
            },
            onLongPress: () => showStoryComposer(context, ref),
          ),
          for (var i = 0; i < groups.length; i++)
            if (!groups[i].mine)
              _StoryTile(
                label: groups[i].user.displayName,
                hasUnviewed: groups[i].hasUnviewed,
                avatar: NovaAvatar(name: groups[i].user.displayName, size: 58, online: groups[i].user.online),
                showPlus: false,
                onTap: () => _openViewer(context, groups, i),
              ),
        ],
      ),
    );
  }

  void _openViewer(BuildContext context, List<StoryGroup> groups, int index) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoryViewerScreen(groups: groups, initialIndex: index)));
  }
}

class _StoryTile extends StatelessWidget {
  final String label;
  final bool hasUnviewed;
  final Widget avatar;
  final bool showPlus;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _StoryTile({
    required this.label,
    required this.hasUnviewed,
    required this.avatar,
    required this.showPlus,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: 78,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: hasUnviewed
                        ? NovaColors.brandGradient
                        : LinearGradient(colors: [Theme.of(context).dividerColor, Theme.of(context).dividerColor]),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Theme.of(context).scaffoldBackgroundColor),
                    child: avatar,
                  ),
                ),
                if (showPlus)
                  Positioned(
                    bottom: -2,
                    right: -2,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: NovaColors.violet,
                        shape: BoxShape.circle,
                        border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                      ),
                      child: const Icon(Icons.add_rounded, color: Colors.white, size: 12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

Future<void> showStoryComposer(BuildContext context, WidgetRef ref) async {
  final s = ref.read(settingsProvider).s;
  final text = TextEditingController();
  var background = 'violet';
  final nav = Navigator.of(context);
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setSheetState) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(sheetContext).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.fa ? 'استوری جدید' : 'New story', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              height: 120,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: storyBackgrounds[background] ?? storyBackgrounds['violet']!, begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(18),
              ),
              alignment: Alignment.center,
              child: TextField(
                controller: text,
                maxLines: 3,
                maxLength: 300,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                decoration: InputDecoration(
                  hintText: s.fa ? 'متن استوری...' : 'Story text...',
                  hintStyle: const TextStyle(color: Colors.white70),
                  counterStyle: const TextStyle(color: Colors.white70),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in storyBackgrounds.entries)
                    GestureDetector(
                      onTap: () => setSheetState(() => background = entry.key),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: entry.value),
                          border: Border.all(
                            color: background == entry.key ? Colors.white : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.text_fields_rounded),
                    label: Text(s.fa ? 'انتشار متن' : 'Post text'),
                    onPressed: () async {
                      final value = text.text.trim();
                      if (value.isEmpty) return;
                      Navigator.pop(sheetContext);
                      try {
                        await ref.read(chatProvider.notifier).postTextStory(value, background);
                      } catch (e) {
                        if (context.mounted) showSnack(context, errorText(e, s));
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.image_outlined),
                    label: Text(s.fa ? 'تصویر' : 'Image'),
                    onPressed: () async {
                      final bytes = await _pickWithName(FileType.image);
                      if (bytes == null) return;
                      final name = _pickedName;
                      final caption = text.text.trim();
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                      try {
                        await ref.read(chatProvider.notifier).postImageStory(bytes, name, guessMime(name), caption: caption);
                      } catch (e) {
                        if (context.mounted) showSnack(context, errorText(e, s));
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () => nav.pop(),
                child: Text(s.call('cancel')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  text.dispose();
}

class StoryViewerScreen extends ConsumerStatefulWidget {
  final List<StoryGroup> groups;
  final int initialIndex;
  const StoryViewerScreen({super.key, required this.groups, required this.initialIndex});

  @override
  ConsumerState<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends ConsumerState<StoryViewerScreen> {
  late List<StoryGroup> _groups;
  late int _groupIndex;
  int _storyIndex = 0;
  Timer? _timer;
  Future<Uint8List?>? _imageFuture;

  @override
  void initState() {
    super.initState();
    _groups = List<StoryGroup>.from(widget.groups);
    _groupIndex = widget.initialIndex.clamp(0, _groups.length - 1);
    _startCurrent();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Story? get _currentStory {
    if (_groups.isEmpty) return null;
    final stories = _groups[_groupIndex].stories;
    if (_storyIndex < 0 || _storyIndex >= stories.length) return null;
    return stories[_storyIndex];
  }

  void _startCurrent() {
    _timer?.cancel();
    _imageFuture = null;
    final story = _currentStory;
    if (story == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return;
    }
    final group = _groups[_groupIndex];
    if (!story.viewed) {
      unawaited(ref.read(chatProvider.notifier).viewStory(story.id));
      _groups[_groupIndex] = _replaceStoryViewed(group, _storyIndex);
    }
    if (story.type == 'image' && story.attachmentId != null) {
      _imageFuture = _loadImageStory(story);
    }
    final seconds = story.type == 'image' ? 8 : 5;
    _timer = Timer(Duration(seconds: seconds), _next);
    setState(() {});
  }

  StoryGroup _replaceStoryViewed(StoryGroup group, int index) {
    final list = [...group.stories];
    final s = list[index];
    list[index] = Story(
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
    );
    return StoryGroup(user: group.user, mine: group.mine, hasUnviewed: false, stories: list);
  }

  Future<Uint8List?> _loadImageStory(Story story) async {
    try {
      String key = '';
      String nonce = '';
      try {
        final meta = jsonDecode(story.content);
        if (meta is Map<String, dynamic>) {
          key = (meta['k'] ?? '') as String;
          nonce = (meta['n'] ?? '') as String;
        }
      } catch (_) {}
      final raw = await ApiClient.instance.downloadFile(story.attachmentId!);
      if (key.isNotEmpty && nonce.isNotEmpty) {
        final clear = await CryptoService.instance.decryptBytes(raw, key, nonce);
        return clear ?? raw;
      }
      return raw;
    } catch (_) {
      return null;
    }
  }

  void _next() {
    final group = _groups[_groupIndex];
    if (_storyIndex + 1 < group.stories.length) {
      _storyIndex += 1;
      _startCurrent();
    } else if (_groupIndex + 1 < _groups.length) {
      _groupIndex += 1;
      _storyIndex = 0;
      _startCurrent();
    } else {
      _timer?.cancel();
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  void _previous() {
    if (_storyIndex > 0) {
      _storyIndex -= 1;
      _startCurrent();
    } else if (_groupIndex > 0) {
      _groupIndex -= 1;
      final prev = _groups[_groupIndex];
      _storyIndex = prev.stories.isEmpty ? 0 : prev.stories.length - 1;
      _startCurrent();
    }
  }

  Future<void> _deleteCurrent() async {
    final story = _currentStory;
    if (story == null) return;
    final s = ref.read(settingsProvider).s;
    try {
      await ref.read(chatProvider.notifier).deleteStory(story.id);
      final group = _groups[_groupIndex];
      final list = [...group.stories]..removeAt(_storyIndex);
      if (list.isEmpty) {
        _groups.removeAt(_groupIndex);
        if (_groups.isEmpty) {
          if (mounted) Navigator.of(context).maybePop();
          return;
        }
        _groupIndex = _groupIndex.clamp(0, _groups.length - 1);
        _storyIndex = 0;
      } else {
        _groups[_groupIndex] = StoryGroup(user: group.user, mine: group.mine, hasUnviewed: group.hasUnviewed, stories: list);
        _storyIndex = _storyIndex.clamp(0, list.length - 1);
      }
      _startCurrent();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    if (_groups.isEmpty) return const Scaffold(backgroundColor: Colors.black);
    final group = _groups[_groupIndex];
    final story = _currentStory;
    final colors = storyBackgrounds[story?.background ?? 'violet'] ?? storyBackgrounds['violet']!;
    String caption = '';
    if (story != null && story.type == 'image') {
      try {
        final meta = jsonDecode(story.content);
        if (meta is Map<String, dynamic>) caption = (meta['c'] ?? '') as String;
      } catch (_) {}
    } else if (story != null) {
      caption = story.content;
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (details) {
          final width = MediaQuery.of(context).size.width;
          if (details.localPosition.dx < width * 0.3) {
            _previous();
          } else {
            _next();
          }
        },
        onLongPressStart: (_) => _timer?.cancel(),
        onLongPressEnd: (_) {
          final seconds = story?.type == 'image' ? 8 : 5;
          _timer = Timer(Duration(seconds: seconds), _next);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: story?.type == 'image'
                    ? const LinearGradient(colors: [Colors.black, Color(0xFF0E1530)])
                    : LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight),
              ),
              child: Center(
                child: story == null
                    ? const SizedBox.shrink()
                    : story.type == 'image'
                        ? FutureBuilder<Uint8List?>(
                            future: _imageFuture,
                            builder: (context, snapshot) {
                              if (snapshot.connectionState != ConnectionState.done) {
                                return const CircularProgressIndicator(color: Colors.white);
                              }
                              final bytes = snapshot.data;
                              if (bytes == null) {
                                return Text(s.fa ? 'تصویر در دسترس نیست' : 'Image unavailable', style: const TextStyle(color: Colors.white70));
                              }
                              return InteractiveViewer(
                                child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
                              );
                            },
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Text(
                              story.content,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700, height: 1.5),
                            ),
                          ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      children: [
                        for (var i = 0; i < group.stories.length; i++)
                          Expanded(
                            child: Container(
                              height: 3,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              decoration: BoxDecoration(
                                color: i <= _storyIndex ? Colors.white : Colors.white30,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Row(
                      children: [
                        NovaAvatar(name: group.user.displayName, size: 36),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      group.user.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
                                    ),
                                  ),
                                  if (group.user.isVerified)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4),
                                      child: Icon(Icons.verified_rounded, color: NovaColors.cyan, size: 15),
                                    ),
                                ],
                              ),
                              Text(
                                story == null ? '' : formatDateTime(story.createdAt),
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        if (group.mine)
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: Colors.white),
                            onPressed: _deleteCurrent,
                          ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, color: Colors.white),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (caption.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      color: Colors.black.withValues(alpha: 0.35),
                      child: Text(caption, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// NOVA ID + QR
// ---------------------------------------------------------------------------

class NovaIdScreen extends ConsumerStatefulWidget {
  const NovaIdScreen({super.key});

  @override
  ConsumerState<NovaIdScreen> createState() => _NovaIdScreenState();
}

class _NovaIdScreenState extends ConsumerState<NovaIdScreen> {
  String? _novaId;
  String? _qr;
  bool _loading = true;
  final _lookup = TextEditingController();
  User? _found;
  String? _lookupError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _lookup.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/me/nova-id');
      if (!mounted) return;
      setState(() {
        _novaId = res['novaId'] as String?;
        _qr = res['qr'] as String?;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _find() async {
    final s = ref.read(settingsProvider).s;
    final q = _lookup.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _lookupError = null;
      _found = null;
    });
    try {
      final res = await ApiClient.instance.request('GET', '/nova-id/${Uri.encodeComponent(q)}');
      if (!mounted) return;
      setState(() => _found = User.fromJson(res['user'] as Map<String, dynamic>));
    } catch (e) {
      if (!mounted) return;
      setState(() => _lookupError = e is ApiException ? e.message : s.call('error'));
    }
  }

  Future<void> _openChat(User user) async {
    final s = ref.read(settingsProvider).s;
    try {
      final conv = await ref.read(chatProvider.notifier).startPrivateChat(user.id);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.fa ? 'آیدی نوا و QR' : 'NOVA ID & QR')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            child: Column(
              children: [
                Text(s.fa ? 'آیدی نوا شما' : 'Your NOVA ID', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                if (_loading)
                  const CircularProgressIndicator()
                else if (_novaId == null)
                  Text(s.call('error'))
                else ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                    child: QrImageView(
                      data: _qr ?? 'nova://u/$_novaId',
                      size: 210,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: NovaColors.navy),
                      dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: NovaColors.navy),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SelectableText(_novaId!, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 2), textDirection: TextDirection.ltr),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: Text(s.call('copy')),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _novaId!));
                      if (context.mounted) showSnack(context, s.fa ? 'کپی شد' : 'Copied');
                    },
                  ),
                  Text(
                    s.fa ? 'این QR را دیگران با آیدی نوا پیدا می‌کنند و می‌توانند به شما پیام بدهند.' : 'Others can find you by this ID and start a chat.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.fa ? 'جست‌وجو با آیدی نوا' : 'Find by NOVA ID', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _lookup,
                        textDirection: TextDirection.ltr,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(hintText: '123456789'),
                        onSubmitted: (_) => _find(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _find, child: Text(s.call('search'))),
                  ],
                ),
                if (_lookupError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_lookupError!, style: const TextStyle(color: NovaColors.danger, fontSize: 12))),
                if (_found != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: UserTile(
                      user: _found!,
                      subtitle: '${_found!.customStatusEmoji} ${_found!.customStatus}'.trim().isEmpty ? '@${_found!.username}' : '${_found!.customStatusEmoji} ${_found!.customStatus}'.trim(),
                      trailing: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                      onTap: () => _openChat(_found!),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat folders
// ---------------------------------------------------------------------------

class FoldersScreen extends ConsumerStatefulWidget {
  const FoldersScreen({super.key});

  @override
  ConsumerState<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends ConsumerState<FoldersScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(chatProvider.notifier).refreshFolders());
  }

  Future<void> _promptName({String initial = ''}) async {
    final s = ref.read(settingsProvider).s;
    final controller = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.fa ? 'نام پوشه' : 'Folder name'),
        content: TextField(controller: controller, autofocus: true, maxLength: 40, decoration: InputDecoration(labelText: s.call('title'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(s.call('save'))),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    try {
      if (initial.isEmpty) {
        await ref.read(chatProvider.notifier).createFolder(name);
      } else {
        final folder = ref.read(chatProvider).folders.firstWhere((f) => f.name == initial);
        await ref.read(chatProvider.notifier).renameFolder(folder.id, name);
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final state = ref.watch(chatProvider);
    final notifier = ref.read(chatProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(s.fa ? 'پوشه‌های چت' : 'Chat folders')),
      floatingActionButton: FloatingActionButton(
        backgroundColor: NovaColors.violet,
        foregroundColor: Colors.white,
        onPressed: () => _promptName(),
        child: const Icon(Icons.create_new_folder_outlined),
      ),
      body: state.folders.isEmpty
          ? EmptyState(icon: Icons.folder_open_rounded, title: s.fa ? 'هنوز پوشه‌ای نساخته‌اید' : 'No folders yet')
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 90),
              children: [
                for (final f in state.folders)
                  SectionCard(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                    child: ListTile(
                      leading: const Icon(Icons.folder_rounded, color: NovaColors.violet),
                      title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${f.conversationIds.length} ${s.call('chats')}', style: const TextStyle(fontSize: 12)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _promptName(initial: f.name)),
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, size: 20),
                            onPressed: () async {
                              try {
                                await notifier.deleteFolder(f.id);
                              } catch (e) {
                                if (context.mounted) showSnack(context, errorText(e, s));
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    s.fa ? 'برای افزودن چت به پوشه، روی گفتگو در لیست چت‌ها نگه دارید و «افزودن به پوشه» را انتخاب کنید.' : 'Long-press a chat in the chat list and choose "Add to folder" to fill a folder.',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// App lock (PIN)
// ---------------------------------------------------------------------------

Future<String?> _askPin(BuildContext context, NovaStrings s, String title, {String? label}) async {
  final pin = TextEditingController();
  final confirm = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: pin,
            autofocus: true,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 8,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: label ?? (s.fa ? 'رمز عددی ۴ تا ۸ رقمی' : '4-8 digit PIN')),
          ),
          if (label == null)
            TextField(
              controller: confirm,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 8,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: s.fa ? 'تکرار رمز' : 'Repeat PIN'),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
        FilledButton(
          onPressed: () {
            final a = pin.text.trim();
            final b = confirm.text.trim();
            if (a.length < 4) return;
            if (label == null && a != b) return;
            Navigator.pop(ctx, a);
          },
          child: Text(s.call('save')),
        ),
      ],
    ),
  );
  pin.dispose();
  confirm.dispose();
  return result;
}

class AppLockSection extends ConsumerWidget {
  const AppLockSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).s;
    final lock = ref.watch(appLockProvider);
    final notifier = ref.read(appLockProvider.notifier);
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.lock_person_rounded, color: NovaColors.violet),
            title: Text(s.fa ? 'قفل برنامه' : 'App lock'),
            subtitle: Text(
              lock.enabled ? (s.fa ? 'روشن؛ هر بار ورود رمز عددی می‌خواهد' : 'On; asks for a PIN on every start') : (s.fa ? 'خاموش' : 'Off'),
              style: const TextStyle(fontSize: 11),
            ),
            trailing: Switch(
              value: lock.enabled,
              onChanged: (value) async {
                if (value) {
                  final pin = await _askPin(context, s, s.fa ? 'ساخت رمز قفل برنامه' : 'Create app lock PIN');
                  if (pin == null) return;
                  await notifier.setPin(pin);
                  if (context.mounted) showSnack(context, s.fa ? 'قفل برنامه روشن شد' : 'App lock enabled');
                } else {
                  final pin = await _askPin(context, s, s.fa ? 'رمز فعلی قفل' : 'Current PIN', label: s.fa ? 'رمز فعلی' : 'Current PIN');
                  if (pin == null) return;
                  final ok = await notifier.disable(pin);
                  if (!context.mounted) return;
                  showSnack(context, ok ? (s.fa ? 'قفل برنامه خاموش شد' : 'App lock disabled') : (s.fa ? 'رمز نادرست است' : 'Wrong PIN'));
                }
              },
            ),
          ),
          if (lock.enabled)
            ListTile(
              leading: const Icon(Icons.password_rounded),
              title: Text(s.fa ? 'تغییر رمز قفل' : 'Change lock PIN'),
              onTap: () async {
                final pin = await _askPin(context, s, s.fa ? 'رمز جدید' : 'New PIN');
                if (pin == null) return;
                await notifier.setPin(pin);
                if (context.mounted) showSnack(context, s.fa ? 'رمز قفل تغییر کرد' : 'PIN changed');
              },
            ),
        ],
      ),
    );
  }
}

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final s = ref.read(settingsProvider).s;
    final pin = _pin.text.trim();
    if (pin.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(appLockProvider.notifier).unlock(pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) {
        _error = s.fa ? 'رمز نادرست است' : 'Wrong PIN';
        _pin.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [Color(0xFF050817), NovaColors.navySoft, Color(0xFF1A1650)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const NovaLogo(size: 74),
                  const SizedBox(height: 18),
                  Text(s.fa ? 'برنامه قفل است' : 'NOVA is locked', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(s.fa ? 'رمز عددی خود را وارد کنید' : 'Enter your PIN to continue', style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _pin,
                    autofocus: true,
                    obscureText: true,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onSubmitted: (_) => _unlock(),
                    style: const TextStyle(color: Colors.white, fontSize: 22, letterSpacing: 6),
                    decoration: InputDecoration(
                      hintText: '••••',
                      hintStyle: const TextStyle(color: Colors.white30),
                      counterText: '',
                      errorText: _error,
                    ),
                  ),
                  const SizedBox(height: 16),
                  GradientButton(label: s.fa ? 'باز کردن' : 'Unlock', busy: _busy, onPressed: _unlock),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat pickers: poll, stickers, GIFs
// ---------------------------------------------------------------------------

Future<void> showPollDialog(BuildContext context, WidgetRef ref, String conversationId) async {
  final s = ref.read(settingsProvider).s;
  final question = TextEditingController();
  final options = <TextEditingController>[TextEditingController(), TextEditingController()];
  var multiple = false;
  final submitted = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(s.fa ? 'نظرسنجی جدید' : 'New poll'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: question, autofocus: true, maxLength: 200, decoration: InputDecoration(labelText: s.fa ? 'سؤال' : 'Question')),
                for (var i = 0; i < options.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TextField(
                      controller: options[i],
                      maxLength: 100,
                      decoration: InputDecoration(
                        labelText: '${s.fa ? 'گزینه' : 'Option'} ${i + 1}',
                        counterText: '',
                        suffixIcon: options.length > 2
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () => setDialogState(() => options.removeAt(i)),
                              )
                            : null,
                      ),
                    ),
                  ),
                if (options.length < 10)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(s.fa ? 'افزودن گزینه' : 'Add option'),
                      onPressed: () => setDialogState(() => options.add(TextEditingController())),
                    ),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.fa ? 'چند گزینه‌ای' : 'Multiple answers'),
                  value: multiple,
                  onChanged: (v) => setDialogState(() => multiple = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('create'))),
        ],
      ),
    ),
  );
  if (submitted == true) {
    final q = question.text.trim();
    final opts = options.map((c) => c.text.trim()).where((t) => t.isNotEmpty).toList();
    if (q.isNotEmpty && opts.length >= 2) {
      try {
        await ref.read(chatProvider.notifier).sendPoll(conversationId, q, opts, multiple: multiple);
      } catch (e) {
        if (context.mounted) showSnack(context, errorText(e, s));
      }
    } else if (context.mounted) {
      showSnack(context, s.fa ? 'سؤال و حداقل دو گزینه لازم است' : 'A question and at least two options are required');
    }
  }
  question.dispose();
  for (final c in options) {
    c.dispose();
  }
}

Future<void> showStickerPicker(BuildContext context, WidgetRef ref, String conversationId) async {
  final s = ref.read(settingsProvider).s;
  unawaited(ref.read(chatProvider.notifier).refreshStickers());
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SizedBox(
      height: 420,
      child: Consumer(
        builder: (sheetContext, sheetRef, _) {
          final state = sheetRef.watch(chatProvider);
          final packs = state.stickerPacks;
          if (packs.isEmpty) return Center(child: Text(s.call('loading')));
          return StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              var selected = 0;
              return StatefulBuilder(
                builder: (sheetContext, setInner) => Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (var i = 0; i < packs.length; i++)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: InputChip(
                                        label: Text(packs[i].name),
                                        selected: selected == i,
                                        onSelected: (_) => setInner(() => selected = i),
                                        onDeleted: packs.length > 1
                                            ? () async {
                                                await sheetRef.read(chatProvider.notifier).deleteStickerPack(packs[i].id);
                                                setInner(() => selected = 0);
                                              }
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: s.fa ? 'پک جدید' : 'New pack',
                            icon: const Icon(Icons.create_new_folder_outlined),
                            onPressed: () async {
                              final name = TextEditingController();
                              final result = await showDialog<String>(
                                context: sheetContext,
                                builder: (ctx) => AlertDialog(
                                  title: Text(s.fa ? 'پک استیکر جدید' : 'New sticker pack'),
                                  content: TextField(controller: name, autofocus: true, maxLength: 40, decoration: InputDecoration(labelText: s.call('title'))),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
                                    FilledButton(onPressed: () => Navigator.pop(ctx, name.text.trim()), child: Text(s.call('create'))),
                                  ],
                                ),
                              );
                              name.dispose();
                              if (result == null || result.isEmpty) return;
                              await sheetRef.read(chatProvider.notifier).createStickerPack(result);
                            },
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          TextButton.icon(
                            icon: const Icon(Icons.emoji_emotions_outlined, size: 18),
                            label: Text(s.fa ? 'افزودن ایموجی' : 'Add emoji'),
                            onPressed: () async {
                              final emoji = TextEditingController();
                              final result = await showDialog<String>(
                                context: sheetContext,
                                builder: (ctx) => AlertDialog(
                                  title: Text(s.fa ? 'ایموجی استیکر' : 'Sticker emoji'),
                                  content: TextField(controller: emoji, autofocus: true, maxLength: 8, decoration: const InputDecoration(hintText: '😀')),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('cancel'))),
                                    FilledButton(onPressed: () => Navigator.pop(ctx, emoji.text.trim()), child: Text(s.call('save'))),
                                  ],
                                ),
                              );
                              emoji.dispose();
                              if (result == null || result.isEmpty) return;
                              try {
                                await sheetRef.read(chatProvider.notifier).addEmojiSticker(packs[selected].id, result);
                              } catch (e) {
                                if (sheetContext.mounted) showSnack(sheetContext, errorText(e, s));
                              }
                            },
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.image_outlined, size: 18),
                            label: Text(s.fa ? 'افزودن تصویر' : 'Add image'),
                            onPressed: () async {
                              final bytes = await _pickWithName(FileType.image);
                              if (bytes == null) return;
                              final name = _pickedName;
                              try {
                                await sheetRef.read(chatProvider.notifier).addImageSticker(packs[selected].id, bytes, name, guessMime(name));
                              } catch (e) {
                                if (sheetContext.mounted) showSnack(sheetContext, errorText(e, s));
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: packs[selected].stickers.isEmpty
                          ? Center(child: Text(s.fa ? 'استیکری در این پک نیست' : 'No stickers in this pack yet', style: const TextStyle(color: Colors.grey)))
                          : GridView.builder(
                              padding: const EdgeInsets.all(12),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8),
                              itemCount: packs[selected].stickers.length,
                              itemBuilder: (context, i) {
                                final st = packs[selected].stickers[i];
                                return GestureDetector(
                                  onTap: () {
                                    Navigator.pop(sheetContext);
                                    unawaited(sheetRef.read(chatProvider.notifier).sendSticker(conversationId, st));
                                  },
                                  onLongPress: () async {
                                    await sheetRef.read(chatProvider.notifier).deleteSticker(st.id);
                                    setInner(() {});
                                  },
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Theme.of(sheetContext).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    alignment: Alignment.center,
                                    child: st.emoji.isNotEmpty
                                        ? Text(st.emoji, style: const TextStyle(fontSize: 34))
                                        : st.attachmentId == null
                                            ? const Icon(Icons.broken_image_outlined)
                                            : FutureBuilder<Uint8List?>(
                                                future: _libraryImage(st.attachmentId!),
                                                builder: (context, snapshot) {
                                                  final bytes = snapshot.data;
                                                  if (bytes == null) return const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2));
                                                  return Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true);
                                                },
                                              ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

Future<void> showGifPicker(BuildContext context, WidgetRef ref, String conversationId) async {
  final s = ref.read(settingsProvider).s;
  unawaited(ref.read(chatProvider.notifier).refreshGifs());
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SizedBox(
      height: 420,
      child: Consumer(
        builder: (sheetContext, sheetRef, _) {
          final state = sheetRef.watch(chatProvider);
          final gifs = state.gifs;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
                child: Row(
                  children: [
                    const Icon(Icons.gif_box_outlined, color: NovaColors.violet),
                    const SizedBox(width: 8),
                    Expanded(child: Text(s.fa ? 'GIFهای من' : 'My GIFs', style: const TextStyle(fontWeight: FontWeight.w700))),
                    TextButton.icon(
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: Text(s.fa ? 'افزودن GIF' : 'Add GIF'),
                      onPressed: () async {
                        final bytes = await _pickWithName(null);
                        if (bytes == null) return;
                        final name = _pickedName;
                        if (!name.toLowerCase().endsWith('.gif')) {
                          if (sheetContext.mounted) showSnack(sheetContext, s.fa ? 'فقط فایل GIF مجاز است' : 'Only GIF files are allowed');
                          return;
                        }
                        try {
                          await sheetRef.read(chatProvider.notifier).addGif(bytes, name, title: name.replaceAll(RegExp(r'\.gif$', caseSensitive: false), ''));
                        } catch (e) {
                          if (sheetContext.mounted) showSnack(sheetContext, errorText(e, s));
                        }
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: gifs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            s.fa ? 'هنوز GIFی ذخیره نکرده‌اید. با «افزودن GIF» فایل‌های GIF خود را اضافه کنید.' : 'No GIFs saved yet. Use "Add GIF" to add GIF files from this device.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 1.1),
                        itemCount: gifs.length,
                        itemBuilder: (context, i) {
                          final gif = gifs[i];
                          return GestureDetector(
                            onTap: () {
                              Navigator.pop(sheetContext);
                              unawaited(sheetRef.read(chatProvider.notifier).sendGif(conversationId, gif));
                            },
                            onLongPress: () => sheetRef.read(chatProvider.notifier).deleteGif(gif.id),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                color: Theme.of(sheetContext).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                                child: FutureBuilder<Uint8List?>(
                                  future: _libraryImage(gif.attachmentId),
                                  builder: (context, snapshot) {
                                    final bytes = snapshot.data;
                                    if (bytes == null) return const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)));
                                    return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
