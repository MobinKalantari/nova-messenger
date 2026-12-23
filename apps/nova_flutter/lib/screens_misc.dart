import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core.dart';
import 'data.dart';
import 'models.dart';
import 'screens_chat.dart';
import 'screens_features.dart';
import 'state.dart';
import 'widgets.dart';

// ---------------------------------------------------------------------------
// Profile
// ---------------------------------------------------------------------------

class ProfileEditScreen extends ConsumerStatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  ConsumerState<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends ConsumerState<ProfileEditScreen> {
  late final TextEditingController _name;
  late final TextEditingController _username;
  late final TextEditingController _bio;
  late final TextEditingController _status;
  late final TextEditingController _statusEmoji;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final user = ref.read(authProvider).user;
    _name = TextEditingController(text: user?.displayName ?? '');
    _username = TextEditingController(text: user?.username ?? '');
    _bio = TextEditingController(text: user?.bio ?? '');
    _status = TextEditingController(text: user?.customStatus ?? '');
    _statusEmoji = TextEditingController(text: user?.customStatusEmoji ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _bio.dispose();
    _status.dispose();
    _statusEmoji.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      await ref.read(authProvider.notifier).updateStatus(_status.text.trim(), _statusEmoji.text.trim());
      await ref.read(authProvider.notifier).updateProfile(
            displayName: _name.text.trim(),
            bio: _bio.text.trim(),
            username: _username.text.trim().toLowerCase() == ref.read(authProvider).user?.username ? null : _username.text.trim().toLowerCase(),
          );
      if (mounted) {
        showSnack(context, s.fa ? 'پروفایل ذخیره شد' : 'Profile saved');
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final user = ref.watch(authProvider).user;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('profile'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: NovaAvatar(name: _name.text.isEmpty ? 'N' : _name.text, size: 92)),
          const SizedBox(height: 8),
          Center(child: Text(user?.email ?? '', style: const TextStyle(fontSize: 12, color: Colors.grey), textDirection: TextDirection.ltr)),
          const SizedBox(height: 20),
          TextField(controller: _name, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: s.call('displayName'))),
          const SizedBox(height: 12),
          TextField(controller: _username, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: s.call('username'), prefixText: '@')),
          const SizedBox(height: 12),
          TextField(controller: _bio, maxLines: 3, maxLength: 280, decoration: InputDecoration(labelText: s.call('bio'))),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 70,
                child: TextField(controller: _statusEmoji, textAlign: TextAlign.center, maxLength: 8, decoration: InputDecoration(labelText: s.fa ? 'ایموجی' : 'Emoji', counterText: '')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(controller: _status, maxLength: 80, decoration: InputDecoration(labelText: s.fa ? 'وضعیت دلخواه' : 'Custom status', counterText: '')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
            child: ListTile(
              leading: const Icon(Icons.qr_code_2_rounded, color: NovaColors.violet),
              title: Text(s.fa ? 'آیدی نوا و QR' : 'NOVA ID & QR'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NovaIdScreen())),
            ),
          ),
          const SizedBox(height: 16),
          GradientButton(label: s.call('save'), busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

class UserProfileScreen extends ConsumerStatefulWidget {
  final User user;
  const UserProfileScreen({super.key, required this.user});

  @override
  ConsumerState<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends ConsumerState<UserProfileScreen> {
  User? _user;
  bool _blockedByMe = false;
  bool _isContact = false;
  int? _lastSeenAt;
  bool _online = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _user = widget.user;
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/users/${widget.user.id}');
      if (!mounted) return;
      setState(() {
        _user = User.fromJson(res['user'] as Map<String, dynamic>);
        _blockedByMe = res['blockedByMe'] == true;
        _isContact = res['isContact'] == true;
        _online = res['online'] == true;
        _lastSeenAt = (res['lastSeenAt'] as num?)?.toInt();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startChat() async {
    final s = ref.read(settingsProvider).s;
    try {
      final conv = await ref.read(chatProvider.notifier).startPrivateChat(widget.user.id);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _toggleBlock() async {
    final s = ref.read(settingsProvider).s;
    try {
      if (_blockedByMe) {
        await ApiClient.instance.request('DELETE', '/blocks/${widget.user.id}');
      } else {
        await ApiClient.instance.request('POST', '/blocks', body: {'userId': widget.user.id});
      }
      setState(() => _blockedByMe = !_blockedByMe);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _addContact() async {
    final s = ref.read(settingsProvider).s;
    try {
      await ApiClient.instance.request('POST', '/contacts', body: {'userId': widget.user.id});
      setState(() => _isContact = true);
      if (mounted) showSnack(context, s.fa ? 'به مخاطبین اضافه شد' : 'Added to contacts');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _report() async {
    final s = ref.read(settingsProvider).s;
    final details = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('report')),
        content: TextField(controller: details, maxLines: 3, decoration: InputDecoration(labelText: s.call('description'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('send'))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ApiClient.instance.request('POST', '/reports', body: {
        'targetType': 'user',
        'targetId': widget.user.id,
        'reason': 'abuse',
        'details': details.text.trim(),
      });
      if (mounted) showSnack(context, s.fa ? 'گزارش ثبت شد' : 'Report submitted');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final user = _user!;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('profile'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: NovaAvatar(name: user.displayName, size: 96, online: _online)),
          const SizedBox(height: 12),
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(user.displayName, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                if (user.isVerified)
                  const Padding(
                    padding: EdgeInsets.only(left: 5),
                    child: Icon(Icons.verified_rounded, color: NovaColors.cyan, size: 20),
                  ),
              ],
            ),
          ),
          Center(child: Text('@${user.username}', style: const TextStyle(color: NovaColors.cyan))),
          if (user.customStatus.isNotEmpty) ...[
            const SizedBox(height: 6),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: NovaColors.violet.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: Text('${user.customStatusEmoji} ${user.customStatus}'.trim(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
          const SizedBox(height: 6),
          Center(
            child: Text(
              _loading ? s.call('loading') : (_online ? s.call('online') : (_lastSeenAt != null ? '${s.call('offline')} ${formatDateTime(_lastSeenAt!)}' : s.call('offline'))),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          if (user.bio.isNotEmpty) ...[
            const SizedBox(height: 14),
            SectionCard(child: Text(user.bio, textAlign: TextAlign.center)),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _blockedByMe ? null : _startChat,
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                  label: Text(s.call('sendMessage')),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.call_outlined),
                  label: Text(s.call('voiceCall')),
                  onPressed: _blockedByMe
                      ? null
                      : () async {
                          try {
                            await ref.read(callProvider.notifier).startCall(user, 'audio');
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e, s));
                          }
                        },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.videocam_outlined),
                  label: Text(s.call('videoCall')),
                  onPressed: _blockedByMe
                      ? null
                      : () async {
                          try {
                            await ref.read(callProvider.notifier).startCall(user, 'video');
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e, s));
                          }
                        },
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                if (!_isContact)
                  ListTile(leading: const Icon(Icons.person_add_alt_1_outlined), title: Text(s.fa ? 'افزودن به مخاطبین' : 'Add to contacts'), onTap: _addContact),
                ListTile(
                  leading: Icon(_blockedByMe ? Icons.lock_open_rounded : Icons.block_rounded),
                  title: Text(_blockedByMe ? s.call('unblock') : s.call('block')),
                  onTap: _toggleBlock,
                ),
                ListTile(leading: const Icon(Icons.flag_outlined), title: Text(s.call('report')), onTap: _report),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Privacy & security
// ---------------------------------------------------------------------------

class PrivacySecurityScreen extends ConsumerStatefulWidget {
  const PrivacySecurityScreen({super.key});

  @override
  ConsumerState<PrivacySecurityScreen> createState() => _PrivacySecurityScreenState();
}

class _PrivacySecurityScreenState extends ConsumerState<PrivacySecurityScreen> {
  String _lastSeenPrivacy = 'contacts';
  bool _readReceipts = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/me/settings');
      final data = res['settings'] as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _lastSeenPrivacy = (data['lastSeenPrivacy'] ?? 'contacts') as String;
        _readReceipts = data['readReceipts'] != false;
      });
    } catch (_) {}
  }

  Future<void> _patch(Map<String, dynamic> body) async {
    try {
      await ApiClient.instance.request('PATCH', '/me/settings', body: body);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, ref.read(settingsProvider).s));
    }
  }

  Future<void> _changePassword() async {
    final s = ref.read(settingsProvider).s;
    final current = TextEditingController();
    final next = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('changePassword')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: current, obscureText: true, decoration: InputDecoration(labelText: s.call('currentPassword'))),
            const SizedBox(height: 10),
            TextField(controller: next, obscureText: true, decoration: InputDecoration(labelText: s.call('newPassword'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('save'))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(authProvider.notifier).changePassword(current.text, next.text);
      if (mounted) showSnack(context, s.fa ? 'رمز عبور تغییر کرد' : 'Password changed');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _exportData() async {
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      final data = await ApiClient.instance.request('GET', '/me/export');
      final pretty = const JsonEncoder.withIndent('  ').convert(data);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.call('exportData')),
          content: SizedBox(
            width: double.maxFinite,
            height: 360,
            child: SingleChildScrollView(child: SelectableText(pretty, style: const TextStyle(fontSize: 11, fontFamily: 'monospace'), textDirection: TextDirection.ltr)),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: pretty));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) showSnack(context, s.fa ? 'خروجی در کلیپ‌بورد کپی شد' : 'Export copied to clipboard');
              },
              child: Text(s.call('copy')),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('done'))),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteAccount() async {
    final s = ref.read(settingsProvider).s;
    final password = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('deleteAccount')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.fa ? 'این عمل برگشت‌پذیر نیست. برای تأیید رمز عبور را وارد کنید.' : 'This cannot be undone. Enter your password to confirm.', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            TextField(controller: password, obscureText: true, decoration: InputDecoration(labelText: s.call('password'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: NovaColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.call('deleteAccount')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(authProvider.notifier).deleteAccount(password.text);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('privacy'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.verified_user_outlined, color: NovaColors.cyan, size: 20),
                    const SizedBox(width: 8),
                    Text(s.fa ? 'وضعیت رمزنگاری' : 'Encryption status', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  s.fa
                      ? 'گفتگوهای خصوصی با X25519 + AES-256-GCM به‌صورت سرتاسری رمزنگاری می‌شوند. کلید خصوصی فقط روی دستگاه شما ذخیره می‌شود. این پیاده‌سازی هنوز Double Ratchet و محرمانگی رو به جلو ندارد. گروه‌ها و کانال‌ها رمزنگاری سرتاسری ندارند.'
                      : 'Private chats use device-to-device X25519 + AES-256-GCM. Private keys stay on your device. This build does not yet include a double ratchet or forward secrecy. Groups and channels are not end-to-end encrypted.',
                  style: const TextStyle(fontSize: 12, height: 1.6),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                ListTile(
                  title: Text(s.fa ? 'آخرین بازدید' : 'Last seen'),
                  trailing: DropdownButton<String>(
                    value: _lastSeenPrivacy,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(value: 'everyone', child: Text(s.fa ? 'همه' : 'Everyone')),
                      DropdownMenuItem(value: 'contacts', child: Text(s.fa ? 'مخاطبین' : 'Contacts')),
                      DropdownMenuItem(value: 'nobody', child: Text(s.fa ? 'هیچ‌کس' : 'Nobody')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _lastSeenPrivacy = value);
                      _patch({'lastSeenPrivacy': value});
                    },
                  ),
                ),
                SwitchListTile(
                  title: Text(s.fa ? 'رسید خواندن' : 'Read receipts'),
                  subtitle: Text(s.fa ? 'نمایش «خوانده شد» به طرف مقابل' : 'Show read status to others', style: const TextStyle(fontSize: 11)),
                  value: _readReceipts,
                  onChanged: (value) {
                    setState(() => _readReceipts = value);
                    _patch({'readReceipts': value});
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const AppLockSection(),
          const SizedBox(height: 14),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                ListTile(leading: const Icon(Icons.password_rounded), title: Text(s.call('changePassword')), onTap: _changePassword),
                ListTile(leading: const Icon(Icons.devices_rounded), title: Text(s.call('devices')), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DevicesScreen()))),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: Text(s.call('exportData')),
                  trailing: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  onTap: _busy ? null : _exportData,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.delete_forever_rounded, color: NovaColors.danger),
              title: Text(s.call('deleteAccount'), style: const TextStyle(color: NovaColors.danger)),
              onTap: _deleteAccount,
            ),
          ),
        ],
      ),
    );
  }
}

class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  List<Map<String, dynamic>> _devices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/me/devices');
      if (!mounted) return;
      setState(() {
        _devices = ((res['devices'] as List?) ?? []).map((d) => Map<String, dynamic>.from(d as Map)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _revoke(String id) async {
    try {
      await ApiClient.instance.request('DELETE', '/me/devices/$id');
      await _load();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('devices'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final d in _devices)
                  SectionCard(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Icon(d['platform'] == 'android' ? Icons.android_rounded : Icons.computer_rounded, color: NovaColors.violet),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${d['name']}${d['current'] == true ? (s.fa ? ' (این دستگاه)' : ' (this device)') : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text('${d['platform']} • ${formatDateTime((d['lastSeenAt'] as num).toInt())}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                        ),
                        if (d['current'] != true)
                          TextButton(
                            onPressed: () => _revoke(d['id'] as String),
                            child: Text(s.fa ? 'خروج' : 'Revoke', style: const TextStyle(color: NovaColors.danger)),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  icon: const Icon(Icons.logout_rounded),
                  label: Text(s.call('logoutOthers')),
                  onPressed: () async {
                    try {
                      await ApiClient.instance.request('POST', '/me/logout-others');
                      await _load();
                    } catch (e) {
                      if (context.mounted) showSnack(context, errorText(e, s));
                    }
                  },
                ),
              ],
            ),
    );
  }
}

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = settings.s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('notifications'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: SwitchListTile(
              title: Text(s.fa ? 'پیش‌نمایش متن پیام در اعلان' : 'Show message preview in notifications'),
              subtitle: Text(s.fa ? 'در صورت غیرفعال بودن، فقط «پیام جدید» نمایش داده می‌شود' : 'When off, notifications only say "New message"', style: const TextStyle(fontSize: 11)),
              value: settings.notificationPreview,
              onChanged: (v) => ref.read(settingsProvider.notifier).update((st) => st.copyWith(notificationPreview: v)),
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.fa
                        ? 'اعلان‌های درون‌برنامه‌ای در تب اعلان‌ها در دسترس‌اند. اعلان سیستمی ویندوز و Firebase Cloud Messaging اندروید در این نسخه فعال نشده‌اند (نیازمند پروژه Firebase و کلیدهای مالک هستند).'
                        : 'In-app notifications are available in the notifications tab. Windows system notifications and Android Firebase Cloud Messaging are not enabled in this build (they require a Firebase project and owner keys).',
                    style: const TextStyle(fontSize: 12, height: 1.6),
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

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(chatProvider.notifier).markAllNotificationsRead());
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    final list = ref.watch(chatProvider).notifications;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.call('notifications')),
        actions: [
          if (list.isNotEmpty)
            IconButton(
              tooltip: s.call('clearHistory'),
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => ref.read(chatProvider.notifier).clearNotifications(),
            ),
        ],
      ),
      body: list.isEmpty
          ? EmptyState(icon: Icons.notifications_none_rounded, title: s.fa ? 'اعلانی ندارید' : 'No notifications')
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (context, i) {
                final n = list[i];
                return ListTile(
                  leading: Icon(
                    n.kind == 'channel' ? Icons.campaign_rounded : (n.kind == 'group' ? Icons.group_rounded : Icons.chat_bubble_outline_rounded),
                    color: NovaColors.violet,
                  ),
                  title: Text(n.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Text(formatDateTime(n.createdAt), style: const TextStyle(fontSize: 10)),
                  onTap: n.conversationId == null
                      ? null
                      : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: n.conversationId!))),
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Search and media
// ---------------------------------------------------------------------------

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _query = TextEditingController();
  List<User> _users = [];
  List<Map<String, dynamic>> _channels = [];
  List<Message> _messages = [];
  bool _loading = false;
  bool _searched = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() => _loading = true);
    try {
      final users = await ApiClient.instance.request('GET', '/users/search?q=${Uri.encodeQueryComponent(q)}');
      final channels = await ApiClient.instance.request('GET', '/channels/search?q=${Uri.encodeQueryComponent(q)}').catchError((_) => <String, dynamic>{});
      final messages = await ApiClient.instance.request('GET', '/messages/search?q=${Uri.encodeQueryComponent(q)}').catchError((_) => <String, dynamic>{});
      if (!mounted) return;
      setState(() {
        _users = ((users['users'] as List?) ?? []).map((u) => User.fromJson(u as Map<String, dynamic>)).toList();
        _channels = ((channels['channels'] as List?) ?? []).map((c) => Map<String, dynamic>.from(c as Map)).toList();
        _messages = ((messages['messages'] as List?) ?? []).map((m) => Message.fromJson(m as Map<String, dynamic>)).toList();
        _searched = true;
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('search'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _run(),
              decoration: InputDecoration(
                hintText: s.fa ? 'جست‌وجوی کاربر، کانال و پیام' : 'Search users, channels and messages',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _run),
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: !_searched
                ? Center(child: Text(s.fa ? 'عبارت جست‌وجو را وارد کنید' : 'Enter a search term', style: const TextStyle(color: Colors.grey)))
                : ListView(
                    children: [
                      if (_users.isNotEmpty) _header(s.fa ? 'کاربران' : 'Users'),
                      for (final u in _users)
                        UserTile(
                          user: u,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => UserProfileScreen(user: u))),
                        ),
                      if (_channels.isNotEmpty) _header(s.fa ? 'کانال‌های عمومی' : 'Public channels'),
                      for (final c in _channels)
                        ListTile(
                          leading: NovaAvatar(name: (c['title'] ?? 'C') as String, size: 42),
                          title: Text((c['title'] ?? '') as String),
                          subtitle: Text('@${c['username'] ?? ''} • ${c['subscriberCount'] ?? 0} ${s.call('subscribers')}'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            final username = c['username'] as String?;
                            if (username == null) return;
                            try {
                              await ref.read(chatProvider.notifier).joinChannelByUsername(username);
                              final conv = ref.read(chatProvider).conversationById(c['id'] as String);
                              if (!context.mounted) return;
                              if (conv != null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
                            } catch (e) {
                              if (context.mounted) showSnack(context, errorText(e, s));
                            }
                          },
                        ),
                      if (_messages.isNotEmpty) _header(s.fa ? 'پیام‌ها (غیررمزنگاری‌شده)' : 'Messages (non-E2EE)'),
                      for (final m in _messages)
                        ListTile(
                          leading: const Icon(Icons.message_outlined, color: NovaColors.violet),
                          title: Text(m.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(formatDateTime(m.createdAt), style: const TextStyle(fontSize: 11)),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: m.conversationId))),
                        ),
                      if (_users.isEmpty && _channels.isEmpty && _messages.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(30),
                          child: Center(child: Text(s.fa ? 'نتیجه‌ای پیدا نشد' : 'No results found', style: const TextStyle(color: Colors.grey))),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey)),
      );
}

class MediaGalleryScreen extends ConsumerWidget {
  final String conversationId;
  const MediaGalleryScreen({super.key, required this.conversationId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).s;
    final state = ref.watch(chatProvider);
    final media = (state.messages[conversationId] ?? [])
        .where((m) => !m.isDeleted && m.payload != null && (m.payload!['a'] is Map))
        .toList()
        .reversed
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.call('gallery'))),
      body: media.isEmpty
          ? EmptyState(icon: Icons.photo_library_outlined, title: s.fa ? 'رسانه‌ای وجود ندارد' : 'No media yet')
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: media.length,
              itemBuilder: (context, i) {
                final m = media[i];
                final a = m.payload!['a'] as Map<String, dynamic>;
                final kind = (m.payload!['t'] ?? 'file') as String;
                final bytes = state.mediaCache[a['id']];
                if (kind == 'image' && bytes != null) {
                  return GestureDetector(
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MediaViewerScreen(message: m, bytes: bytes, title: (a['fileName'] ?? 'image') as String))),
                    child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true)),
                  );
                }
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    if (kind == 'image') {
                      final data = await ref.read(chatProvider.notifier).loadMedia(m);
                      if (data != null && context.mounted) {
                        Navigator.of(context).push(MaterialPageRoute(builder: (_) => MediaViewerScreen(message: m, bytes: data, title: (a['fileName'] ?? 'image') as String)));
                      }
                    } else {
                      final path = await ref.read(chatProvider.notifier).saveMediaToDisk(m);
                      if (context.mounted) {
                        showSnack(context, path != null ? (s.fa ? 'ذخیره شد: $path' : 'Saved to: $path') : (s.fa ? 'دریافت ناموفق بود' : 'Download failed'));
                      }
                    }
                  },
                  child: Container(
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(14)),
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(kind == 'video' ? Icons.videocam_rounded : (kind == 'audio' ? Icons.mic_rounded : Icons.insert_drive_file_rounded), color: NovaColors.violet),
                        const SizedBox(height: 6),
                        Text((a['fileName'] ?? 'file') as String, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10)),
                        Text(formatBytes((a['size'] as num?)?.toInt() ?? 0), style: const TextStyle(fontSize: 9, color: Colors.grey)),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Group and channel creation
// ---------------------------------------------------------------------------

class CreateGroupScreen extends ConsumerStatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  ConsumerState<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends ConsumerState<CreateGroupScreen> {
  final _title = TextEditingController();
  final _search = TextEditingController();
  final Map<String, User> _selected = {};
  List<User> _results = [];
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _searchUsers(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _results = []);
      return;
    }
    try {
      final res = await ApiClient.instance.request('GET', '/users/search?q=${Uri.encodeQueryComponent(q.trim())}');
      if (!mounted) return;
      setState(() => _results = ((res['users'] as List?) ?? []).map((u) => User.fromJson(u as Map<String, dynamic>)).toList());
    } catch (_) {}
  }

  Future<void> _create() async {
    final s = ref.read(settingsProvider).s;
    if (_title.text.trim().isEmpty) {
      showSnack(context, s.call('title'));
      return;
    }
    setState(() => _busy = true);
    try {
      final conv = await ref.read(chatProvider.notifier).createGroup(_title.text.trim(), _selected.keys.toList());
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('newGroup'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _title, decoration: InputDecoration(labelText: s.call('title'))),
          const SizedBox(height: 12),
          if (_selected.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final u in _selected.values)
                  Chip(
                    avatar: NovaAvatar(name: u.displayName, size: 22),
                    label: Text(u.displayName),
                    onDeleted: () => setState(() => _selected.remove(u.id)),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _search,
            onChanged: _searchUsers,
            decoration: InputDecoration(hintText: s.call('addMembers'), prefixIcon: const Icon(Icons.search_rounded)),
          ),
          const SizedBox(height: 8),
          for (final u in _results)
            CheckboxListTile(
              value: _selected.containsKey(u.id),
              secondary: NovaAvatar(name: u.displayName, size: 38),
              title: Text(u.displayName),
              subtitle: Text('@${u.username}'),
              onChanged: (checked) {
                setState(() {
                  if (checked == true) {
                    _selected[u.id] = u;
                  } else {
                    _selected.remove(u.id);
                  }
                });
              },
            ),
          const SizedBox(height: 16),
          GradientButton(label: s.call('create'), busy: _busy, onPressed: _create),
        ],
      ),
    );
  }
}

class CreateChannelScreen extends ConsumerStatefulWidget {
  const CreateChannelScreen({super.key});

  @override
  ConsumerState<CreateChannelScreen> createState() => _CreateChannelScreenState();
}

class _CreateChannelScreenState extends ConsumerState<CreateChannelScreen> {
  final _title = TextEditingController();
  final _username = TextEditingController();
  final _description = TextEditingController();
  bool _isPublic = true;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _username.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final s = ref.read(settingsProvider).s;
    if (_title.text.trim().isEmpty) {
      showSnack(context, s.call('title'));
      return;
    }
    setState(() => _busy = true);
    try {
      final conv = await ref.read(chatProvider.notifier).createChannel(
            _title.text.trim(),
            username: _username.text.trim().isEmpty ? null : _username.text.trim().toLowerCase(),
            description: _description.text.trim(),
            isPublic: _isPublic,
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversationId: conv.id)));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      appBar: AppBar(title: Text(s.call('newChannel'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _title, decoration: InputDecoration(labelText: s.call('title'))),
          const SizedBox(height: 12),
          TextField(controller: _username, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Username (optional)', prefixText: '@')),
          const SizedBox(height: 12),
          TextField(controller: _description, maxLines: 3, decoration: InputDecoration(labelText: s.call('description'))),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.call('public')),
            subtitle: Text(s.fa ? 'کانال عمومی با نام کاربری قابل جست‌وجو است' : 'Public channels are discoverable by username', style: const TextStyle(fontSize: 11)),
            value: _isPublic,
            onChanged: (v) => setState(() => _isPublic = v),
          ),
          const SizedBox(height: 12),
          GradientButton(label: s.call('create'), busy: _busy, onPressed: _create),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Group details
// ---------------------------------------------------------------------------

class GroupDetailsScreen extends ConsumerStatefulWidget {
  final String conversationId;
  const GroupDetailsScreen({super.key, required this.conversationId});

  @override
  ConsumerState<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends ConsumerState<GroupDetailsScreen> {
  Map<String, dynamic>? _group;
  bool _loading = true;
  String? _myRole;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/groups/${widget.conversationId}');
      if (!mounted) return;
      setState(() {
        _group = Map<String, dynamic>.from(res['group'] as Map);
        _myRole = _group!['viewerRole'] as String?;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _isAdmin => _myRole == 'owner' || _myRole == 'admin';

  Future<void> _editTitle() async {
    final s = ref.read(settingsProvider).s;
    final title = TextEditingController(text: (_group?['title'] ?? '') as String);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('edit')),
        content: TextField(controller: title, decoration: InputDecoration(labelText: s.call('title'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('save'))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ApiClient.instance.request('PATCH', '/groups/${widget.conversationId}', body: {'title': title.text.trim()});
      await _load();
      await ref.read(chatProvider.notifier).refreshConversations();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _addMember() async {
    final s = ref.read(settingsProvider).s;
    final query = TextEditingController();
    List<User> results = [];
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s.call('addMembers'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 8),
              TextField(
                controller: query,
                decoration: InputDecoration(hintText: s.call('searchUsers'), prefixIcon: const Icon(Icons.search_rounded)),
                onChanged: (v) async {
                  if (v.trim().isEmpty) return;
                  try {
                    final res = await ApiClient.instance.request('GET', '/users/search?q=${Uri.encodeQueryComponent(v.trim())}');
                    setSheetState(() => results = ((res['users'] as List?) ?? []).map((u) => User.fromJson(u as Map<String, dynamic>)).toList());
                  } catch (_) {}
                },
              ),
              for (final u in results)
                ListTile(
                  leading: NovaAvatar(name: u.displayName, size: 38),
                  title: Text(u.displayName),
                  subtitle: Text('@${u.username}'),
                  trailing: const Icon(Icons.add_rounded),
                  onTap: () async {
                    try {
                      await ApiClient.instance.request('POST', '/groups/${widget.conversationId}/members', body: {'userIds': [u.id]});
                      if (ctx.mounted) Navigator.pop(sheetContext);
                      await _load();
                      await ref.read(chatProvider.notifier).refreshConversations();
                    } catch (e) {
                      if (ctx.mounted) showSnack(ctx, errorText(e, s));
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _memberActions(Map<String, dynamic> member) async {
    final s = ref.read(settingsProvider).s;
    final user = member['user'] as Map<String, dynamic>;
    final role = member['role'] as String;
    final isOwnerViewer = _myRole == 'owner';
    if (!_isAdmin || role == 'owner') return;
    await showModalBottomSheet(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isOwnerViewer)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: Text(role == 'admin' ? (s.fa ? 'تبدیل به عضو عادی' : 'Demote to member') : (s.fa ? 'ارتقا به مدیر' : 'Promote to admin')),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  try {
                    await ApiClient.instance.request('PATCH', '/groups/${widget.conversationId}/members/${user['id']}', body: {'role': role == 'admin' ? 'member' : 'admin'});
                    await _load();
                  } catch (e) {
                    if (mounted) showSnack(context, errorText(e, s));
                  }
                },
              ),
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline_rounded),
              title: Text(member['canPost'] == true ? (s.fa ? 'محدود کردن ارسال پیام' : 'Restrict sending messages') : (s.fa ? 'اجازه ارسال پیام' : 'Allow sending messages')),
              onTap: () async {
                Navigator.pop(sheetContext);
                try {
                  await ApiClient.instance.request('PATCH', '/groups/${widget.conversationId}/members/${user['id']}', body: {'canPost': member['canPost'] != true});
                  await _load();
                } catch (e) {
                  if (mounted) showSnack(context, errorText(e, s));
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: NovaColors.danger),
              title: Text(s.fa ? 'حذف از گروه' : 'Remove from group', style: const TextStyle(color: NovaColors.danger)),
              onTap: () async {
                Navigator.pop(sheetContext);
                try {
                  await ApiClient.instance.request('DELETE', '/groups/${widget.conversationId}/members/${user['id']}');
                  await _load();
                } catch (e) {
                  if (mounted) showSnack(context, errorText(e, s));
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createInvite() async {
    final s = ref.read(settingsProvider).s;
    try {
      final res = await ApiClient.instance.request('POST', '/groups/${widget.conversationId}/invites', body: {'maxUses': 10, 'expiresInHours': 24});
      final invite = res['invite'] as Map<String, dynamic>;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.call('inviteLink')),
          content: SelectableText('${invite['url']}\n\n${s.fa ? 'کد دعوت' : 'Invite code'}: ${invite['code']}', textDirection: TextDirection.ltr),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: invite['url'] as String));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.call('copy')),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('done'))),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _leaveOrDelete({required bool delete}) async {
    final s = ref.read(settingsProvider).s;
    final me = ApiClient.instance.userId;
    try {
      if (delete) {
        await ApiClient.instance.request('DELETE', '/groups/${widget.conversationId}');
      } else {
        await ApiClient.instance.request('DELETE', '/groups/${widget.conversationId}/members/$me');
      }
      await ref.read(chatProvider.notifier).refreshConversations();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    if (_loading) return Scaffold(appBar: AppBar(title: Text(s.call('members'))), body: const Center(child: CircularProgressIndicator()));
    final group = _group;
    if (group == null) return Scaffold(appBar: AppBar(), body: Center(child: Text(s.call('error'))));
    final members = (group['members'] as List?) ?? const [];
    final isOwner = _myRole == 'owner';
    return Scaffold(
      appBar: AppBar(
        title: Text(group['title'] as String? ?? ''),
        actions: [
          if (_isAdmin) IconButton(icon: const Icon(Icons.edit_outlined), onPressed: _editTitle),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: NovaAvatar(name: group['title'] as String? ?? 'G', size: 88)),
          const SizedBox(height: 10),
          Center(child: Text(group['title'] as String? ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
          if (((group['description'] ?? '') as String).isNotEmpty) ...[
            const SizedBox(height: 6),
            Center(child: Text(group['description'] as String, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Colors.grey))),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.link_rounded),
                  label: Text(s.call('inviteLink')),
                  onPressed: _isAdmin ? _createInvite : null,
                ),
              ),
              if (_isAdmin) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: Text(s.call('members')),
                    onPressed: _addMember,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Text('${s.call('members')} (${members.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final raw in members)
            Builder(builder: (context) {
              final m = Map<String, dynamic>.from(raw as Map);
              final u = User.fromJson(m['user'] as Map<String, dynamic>);
              return ListTile(
                leading: NovaAvatar(name: u.displayName, size: 42),
                title: Text(u.displayName),
                subtitle: Text('@${u.username}${m['canPost'] == false ? (s.fa ? ' • ارسال محدود' : ' • restricted') : ''}'),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: NovaColors.violet.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                  child: Text(m['role'] == 'owner' ? s.call('owner') : (m['role'] == 'admin' ? s.call('admin') : s.call('member')), style: const TextStyle(fontSize: 10, color: NovaColors.violet)),
                ),
                onTap: () => _memberActions(m),
              );
            }),
          const SizedBox(height: 18),
          if (isOwner)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: NovaColors.danger, minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.delete_forever_rounded),
              label: Text(s.call('deleteGroup')),
              onPressed: () => _leaveOrDelete(delete: true),
            )
          else
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: NovaColors.danger, minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.exit_to_app_rounded),
              label: Text(s.call('leave')),
              onPressed: () => _leaveOrDelete(delete: false),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Channel details
// ---------------------------------------------------------------------------

class ChannelDetailsScreen extends ConsumerStatefulWidget {
  final String conversationId;
  const ChannelDetailsScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ChannelDetailsScreen> createState() => _ChannelDetailsScreenState();
}

class _ChannelDetailsScreenState extends ConsumerState<ChannelDetailsScreen> {
  Map<String, dynamic>? _channel;
  List<Map<String, dynamic>> _subscribers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.request('GET', '/channels/${widget.conversationId}');
      final channel = Map<String, dynamic>.from(res['channel'] as Map);
      List<Map<String, dynamic>> subs = [];
      if (channel['myRole'] == 'owner' || channel['myRole'] == 'admin') {
        try {
          final subRes = await ApiClient.instance.request('GET', '/channels/${widget.conversationId}/subscribers');
          subs = ((subRes['subscribers'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _channel = channel;
        _subscribers = subs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _subscribe() async {
    final s = ref.read(settingsProvider).s;
    try {
      await ref.read(chatProvider.notifier).startChannelJoin(widget.conversationId);
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _unsubscribe() async {
    final s = ref.read(settingsProvider).s;
    try {
      await ApiClient.instance.request('POST', '/channels/${widget.conversationId}/unsubscribe');
      await ref.read(chatProvider.notifier).refreshConversations();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _editTitle() async {
    final s = ref.read(settingsProvider).s;
    final title = TextEditingController(text: (_channel?['title'] ?? '') as String);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.call('edit')),
        content: TextField(controller: title, decoration: InputDecoration(labelText: s.call('title'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.call('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.call('save'))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ApiClient.instance.request('PATCH', '/channels/${widget.conversationId}', body: {'title': title.text.trim()});
      await _load();
      await ref.read(chatProvider.notifier).refreshConversations();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _setAdmin(Map<String, dynamic> sub) async {
    final s = ref.read(settingsProvider).s;
    final makeAdmin = sub['role'] != 'admin';
    try {
      await ApiClient.instance.request('POST', '/channels/${widget.conversationId}/admins', body: {
        'userId': sub['userId'],
        'role': makeAdmin ? 'admin' : 'subscriber',
      });
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _createInvite() async {
    final s = ref.read(settingsProvider).s;
    try {
      final res = await ApiClient.instance.request('POST', '/groups/${widget.conversationId}/invites', body: {'maxUses': 20, 'expiresInHours': 48});
      final invite = res['invite'] as Map<String, dynamic>;
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(s.call('inviteLink')),
          content: SelectableText('${invite['url']}\n\n${s.fa ? 'کد دعوت' : 'Invite code'}: ${invite['code']}', textDirection: TextDirection.ltr),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: invite['url'] as String));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: Text(s.call('copy')),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(s.call('done'))),
          ],
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  Future<void> _deleteChannel() async {
    final s = ref.read(settingsProvider).s;
    try {
      await ApiClient.instance.request('DELETE', '/channels/${widget.conversationId}');
      await ref.read(chatProvider.notifier).refreshConversations();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    if (_loading) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    final channel = _channel;
    if (channel == null) return Scaffold(appBar: AppBar(), body: Center(child: Text(s.call('error'))));
    final isOwner = channel['myRole'] == 'owner';
    final isAdmin = isOwner || channel['myRole'] == 'admin';
    final isMember = channel['isMember'] == true;
    return Scaffold(
      appBar: AppBar(
        title: Text(channel['title'] as String? ?? ''),
        actions: [if (isAdmin) IconButton(icon: const Icon(Icons.edit_outlined), onPressed: _editTitle)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(child: NovaAvatar(name: channel['title'] as String? ?? 'C', size: 88)),
          const SizedBox(height: 10),
          Center(child: Text(channel['title'] as String? ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
          if (channel['username'] != null) Center(child: Text('@${channel['username']}', style: const TextStyle(color: NovaColors.cyan))),
          const SizedBox(height: 6),
          Center(child: Text('${channel['subscriberCount'] ?? 0} ${s.call('subscribers')} • ${channel['isPublic'] == true ? s.call('public') : s.call('private')}', style: const TextStyle(fontSize: 12, color: Colors.grey))),
          if (((channel['description'] ?? '') as String).isNotEmpty) ...[
            const SizedBox(height: 12),
            SectionCard(child: Text(channel['description'] as String, style: const TextStyle(fontSize: 13, height: 1.6))),
          ],
          const SizedBox(height: 16),
          if (!isMember)
            FilledButton.icon(icon: const Icon(Icons.add_rounded), label: Text(s.call('join')), onPressed: _subscribe)
          else if (!isOwner)
            OutlinedButton.icon(icon: const Icon(Icons.exit_to_app_rounded), label: Text(s.call('leave')), onPressed: _unsubscribe),
          if (isAdmin) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(icon: const Icon(Icons.link_rounded), label: Text(s.call('inviteLink')), onPressed: _createInvite),
          ],
          if (_subscribers.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('${s.call('subscribers')} (${_subscribers.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
            for (final sub in _subscribers)
              ListTile(
                leading: NovaAvatar(name: (sub['displayName'] ?? 'U') as String, size: 40),
                title: Text((sub['displayName'] ?? '') as String),
                subtitle: Text('@${sub['username'] ?? ''}'),
                trailing: isOwner && sub['role'] != 'owner'
                    ? TextButton(
                        onPressed: () => _setAdmin(sub),
                        child: Text(sub['role'] == 'admin' ? (s.fa ? 'حذف مدیر' : 'Demote') : (s.fa ? 'مدیر' : 'Make admin')),
                      )
                    : (sub['role'] == 'owner'
                        ? Text(s.call('owner'), style: const TextStyle(fontSize: 11, color: NovaColors.violet))
                        : (sub['role'] == 'admin' ? Text(s.call('admin'), style: const TextStyle(fontSize: 11)) : null)),
              ),
          ],
          const SizedBox(height: 18),
          if (isOwner)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: NovaColors.danger, minimumSize: const Size.fromHeight(48)),
              icon: const Icon(Icons.delete_forever_rounded),
              label: Text(s.call('deleteChannel')),
              onPressed: _deleteChannel,
            ),
        ],
      ),
    );
  }
}
