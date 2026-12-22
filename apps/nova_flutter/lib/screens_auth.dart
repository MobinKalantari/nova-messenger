import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core.dart';
import 'data.dart';
import 'state.dart';
import 'widgets.dart';

class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      body: AuthBackground(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const NovaLogo(size: 96),
              const SizedBox(height: 24),
              const GradientText('NOVA', style: TextStyle(fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 4)),
              const SizedBox(height: 10),
              Text(s.call('tagline'), style: const TextStyle(color: Colors.white70, fontSize: 14)),
              const SizedBox(height: 40),
              const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: NovaColors.cyan)),
            ],
          ),
        ),
      ),
    );
  }
}

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final s = settings.s;
    final controller = TextEditingController(text: ApiClient.instance.baseUrl);
    return Scaffold(
      body: AuthBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Align(
                alignment: AlignmentDirectional.topStart,
                child: IconButton(
                  tooltip: s.call('language'),
                  icon: const Icon(Icons.translate_rounded, color: Colors.white70),
                  onPressed: () {
                    ref.read(settingsProvider.notifier).update((st) => st.copyWith(fa: !st.fa));
                  },
                ),
              ),
              const SizedBox(height: 20),
              const NovaLogo(size: 92),
              const SizedBox(height: 26),
              GradientText(s.call('appName'), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              Text(s.call('tagline'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
              const SizedBox(height: 44),
              SectionCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    _FeatureRow(icon: Icons.lock_rounded, text: s.fa ? 'رمزنگاری سرتاسری گفتگوهای خصوصی' : 'End-to-end encryption for private chats'),
                    const SizedBox(height: 12),
                    _FeatureRow(icon: Icons.cloud_done_rounded, text: s.fa ? 'تحویل پیام در حالت آفلاین' : 'Message delivery while offline'),
                    const SizedBox(height: 12),
                    _FeatureRow(icon: Icons.devices_rounded, text: s.fa ? 'همگام‌سازی بین ویندوز و اندروید' : 'Sync between Windows and Android'),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              GradientButton(
                label: s.call('login'),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LoginScreen())),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white24),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                ),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const RegisterScreen())),
                child: Text(s.call('register')),
              ),
              const SizedBox(height: 28),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                iconColor: Colors.white60,
                collapsedIconColor: Colors.white60,
                title: Text(s.call('serverAddress'), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: 'https://nova.example.com',
                            hintStyle: const TextStyle(color: Colors.white38),
                            fillColor: Colors.white.withValues(alpha: 0.08),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.check_rounded, color: NovaColors.cyan),
                        onPressed: () async {
                          await ref.read(authProvider.notifier).setServerUrl(controller.text);
                          if (context.mounted) showSnack(context, s.fa ? 'آدرس سرور ذخیره شد' : 'Server address saved');
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;
  const _FeatureRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            gradient: NovaColors.brandGradient,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
      ],
    );
  }
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _login = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      await ref.read(authProvider.notifier).login(_login.text.trim(), _password.text);
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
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
      body: AuthBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.topStart,
                  child: IconButton(icon: const Icon(Icons.arrow_back_rounded, color: Colors.white), onPressed: () => Navigator.of(context).pop()),
                ),
                const SizedBox(height: 8),
                const Center(child: NovaLogo(size: 72)),
                const SizedBox(height: 22),
                Text(s.call('loginTitle'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                const SizedBox(height: 28),
                TextFormField(
                  controller: _login,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: '${s.call('email')} / ${s.call('username')}', labelStyle: const TextStyle(color: Colors.white60), prefixIcon: const Icon(Icons.alternate_email_rounded, color: Colors.white54)),
                  validator: (v) => (v == null || v.trim().isEmpty) ? s.call('email') : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: s.call('password'),
                    labelStyle: const TextStyle(color: Colors.white60),
                    prefixIcon: const Icon(Icons.lock_outline_rounded, color: Colors.white54),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_off_rounded : Icons.visibility_rounded, color: Colors.white54),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) => (v == null || v.length < 8) ? s.call('password') : null,
                  onFieldSubmitted: (_) => _submit(),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _ForgotPasswordSheet(initialEmail: _login.text.trim()),
                    ),
                    child: Text(s.call('forgotPassword'), style: const TextStyle(color: NovaColors.cyan)),
                  ),
                ),
                const SizedBox(height: 10),
                GradientButton(label: s.call('login'), busy: _busy, onPressed: _submit),
                const SizedBox(height: 14),
                TextButton(
                  onPressed: () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const RegisterScreen())),
                  child: Text(s.call('noAccount'), style: const TextStyle(color: Colors.white70)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _displayName = TextEditingController();
  final _username = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _displayName.dispose();
    _username.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      final devCode = await ref.read(authProvider.notifier).register(
            _email.text.trim(),
            _username.text.trim().toLowerCase(),
            _password.text,
            _displayName.text.trim(),
          );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => VerifyEmailScreen(
          email: _email.text.trim(),
          password: _password.text,
          displayName: _displayName.text.trim(),
          initialDevCode: devCode,
        ),
      ));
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
      body: AuthBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.topStart,
                  child: IconButton(icon: const Icon(Icons.arrow_back_rounded, color: Colors.white), onPressed: () => Navigator.of(context).pop()),
                ),
                const SizedBox(height: 8),
                const Center(child: NovaLogo(size: 68)),
                const SizedBox(height: 20),
                Text(s.call('registerTitle'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _displayName,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: s.call('displayName'), labelStyle: const TextStyle(color: Colors.white60), prefixIcon: const Icon(Icons.badge_outlined, color: Colors.white54)),
                  validator: (v) => (v == null || v.trim().isEmpty) ? s.call('displayName') : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _username,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: s.call('username'),
                    labelStyle: const TextStyle(color: Colors.white60),
                    prefixText: '@',
                    prefixStyle: const TextStyle(color: Colors.white54),
                    prefixIcon: const Icon(Icons.alternate_email_rounded, color: Colors.white54),
                  ),
                  validator: (v) {
                    final value = (v ?? '').trim().toLowerCase();
                    if (!RegExp(r'^[a-z][a-z0-9_]{2,31}$').hasMatch(value)) {
                      return s.fa ? '۳ تا ۳۲ کاراکتر: حروف کوچک انگلیسی، عدد، _' : '3-32 chars: a-z, 0-9, _';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: s.call('email'), labelStyle: const TextStyle(color: Colors.white60), prefixIcon: const Icon(Icons.mail_outline_rounded, color: Colors.white54)),
                  validator: (v) {
                    final value = (v ?? '').trim();
                    return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(value) ? null : s.call('email');
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _password,
                  obscureText: _obscure,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: s.call('password'),
                    labelStyle: const TextStyle(color: Colors.white60),
                    prefixIcon: const Icon(Icons.lock_outline_rounded, color: Colors.white54),
                    suffixIcon: IconButton(
                      icon: Icon(_obscure ? Icons.visibility_off_rounded : Icons.visibility_rounded, color: Colors.white54),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  validator: (v) {
                    final value = v ?? '';
                    if (value.length < 8 || !RegExp(r'[A-Za-z]').hasMatch(value) || !RegExp(r'[0-9]').hasMatch(value)) {
                      return s.fa ? 'حداقل ۸ کاراکتر شامل حرف و عدد' : 'At least 8 chars with a letter and a digit';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 22),
                GradientButton(label: s.call('register'), busy: _busy, onPressed: _submit),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen())),
                  child: Text(s.call('haveAccount'), style: const TextStyle(color: Colors.white70)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VerifyEmailScreen extends ConsumerStatefulWidget {
  final String? email;
  final String? password;
  final String? displayName;
  final String? initialDevCode;
  const VerifyEmailScreen({super.key, this.email, this.password, this.displayName, this.initialDevCode});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _devCode;
  String? _email;

  @override
  void initState() {
    super.initState();
    _devCode = widget.initialDevCode;
    _email = widget.email ?? ref.read(authProvider).pendingEmail;
    _code.text = _devCode ?? '';
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final s = ref.read(settingsProvider).s;
    final email = _email;
    if (email == null || _code.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final auth = ref.read(authProvider.notifier);
      await auth.verifyEmail(email, _code.text.trim());
      if (widget.password != null) {
        await auth.login(email, widget.password!);
        if (!mounted) return;
        Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => ProfileSetupScreen(initialName: widget.displayName ?? ''),
        ));
      } else {
        if (!mounted) return;
        showSnack(context, s.fa ? 'ایمیل تأیید شد. اکنون وارد شوید.' : 'Email verified. You can sign in now.');
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    final s = ref.read(settingsProvider).s;
    final email = _email;
    if (email == null) return;
    try {
      final code = await ref.read(authProvider.notifier).resendCode(email, 'verify_email');
      if (!mounted) return;
      if (code != null) {
        setState(() => _devCode = code);
      }
      showSnack(context, s.fa ? 'کد جدید ارسال شد' : 'A new code was sent');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Scaffold(
      body: AuthBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: NovaLogo(size: 76)),
              const SizedBox(height: 24),
              Text(s.call('verifyTitle'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Text('${s.call('verifySub')}\n${_email ?? ''}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.7)),
              const SizedBox(height: 26),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 26, letterSpacing: 8, fontWeight: FontWeight.w700),
                maxLength: 6,
                decoration: const InputDecoration(counterText: '', hintText: '------'),
              ),
              if (_devCode != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: NovaColors.cyan.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                  child: Text(
                    s.fa ? 'حالت توسعه: کد تأیید $_devCode' : 'Development mode: code $_devCode',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: NovaColors.cyan, fontSize: 13),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              GradientButton(label: s.call('verify'), busy: _busy, onPressed: _verify),
              const SizedBox(height: 10),
              TextButton(onPressed: _resend, child: Text(s.call('resend'), style: const TextStyle(color: Colors.white70))),
              if (widget.password != null)
                TextButton(
                  onPressed: () {
                    ref.read(authProvider.notifier).clearVerificationPending();
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    }
                  },
                  child: Text(s.call('skip'), style: const TextStyle(color: Colors.white54)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfileSetupScreen extends ConsumerStatefulWidget {
  final String initialName;
  const ProfileSetupScreen({super.key, this.initialName = ''});

  @override
  ConsumerState<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends ConsumerState<ProfileSetupScreen> {
  late final TextEditingController _name;
  final _bio = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save({bool skip = false}) async {
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      if (!skip && _name.text.trim().isNotEmpty) {
        await ref.read(authProvider.notifier).updateProfile(displayName: _name.text.trim(), bio: _bio.text.trim());
      }
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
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
      body: AuthBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 30, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: NovaAvatar(name: _name.text.isEmpty ? (user?.displayName ?? 'N') : _name.text, size: 96)),
              const SizedBox(height: 20),
              Text(s.call('profileSetupTitle'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text('@${user?.username ?? ''}', textAlign: TextAlign.center, style: const TextStyle(color: NovaColors.cyan)),
              const SizedBox(height: 26),
              TextField(
                controller: _name,
                style: const TextStyle(color: Colors.white),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: s.call('displayName'), labelStyle: const TextStyle(color: Colors.white60)),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _bio,
                maxLines: 3,
                maxLength: 280,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(labelText: s.call('bio'), labelStyle: const TextStyle(color: Colors.white60)),
              ),
              const SizedBox(height: 10),
              GradientButton(label: s.call('save'), busy: _busy, onPressed: _save),
              TextButton(onPressed: _busy ? null : () => _save(skip: true), child: Text(s.call('skip'), style: const TextStyle(color: Colors.white60))),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForgotPasswordSheet extends ConsumerStatefulWidget {
  final String initialEmail;
  const _ForgotPasswordSheet({required this.initialEmail});

  @override
  ConsumerState<_ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends ConsumerState<_ForgotPasswordSheet> {
  late final TextEditingController _email;
  final _code = TextEditingController();
  final _password = TextEditingController();
  String? _devCode;
  bool _sent = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      final code = await ref.read(authProvider.notifier).forgotPassword(_email.text.trim());
      setState(() {
        _sent = true;
        _devCode = code;
        if (code != null) _code.text = code;
      });
      if (mounted) showSnack(context, s.fa ? 'اگر این ایمیل ثبت شده باشد، کد بازیابی ارسال شد.' : 'If the email exists, a reset code was sent.');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final s = ref.read(settingsProvider).s;
    setState(() => _busy = true);
    try {
      await ref.read(authProvider.notifier).resetPassword(_email.text.trim(), _code.text.trim(), _password.text);
      if (!mounted) return;
      showSnack(context, s.fa ? 'رمز عبور تغییر کرد. وارد شوید.' : 'Password changed. Sign in now.');
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider).s;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.call('forgotPassword'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: s.call('email'))),
          if (_sent) ...[
            const SizedBox(height: 12),
            TextField(controller: _code, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: s.call('code'))),
            const SizedBox(height: 12),
            TextField(controller: _password, obscureText: true, decoration: InputDecoration(labelText: s.call('newPassword'))),
            if (_devCode != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(s.fa ? 'کد توسعه: $_devCode' : 'Development code: $_devCode', style: const TextStyle(color: NovaColors.cyan, fontSize: 12)),
              ),
          ],
          const SizedBox(height: 16),
          GradientButton(label: _sent ? s.call('save') : s.call('continueBtn'), busy: _busy, onPressed: _sent ? _reset : _send),
        ],
      ),
    );
  }
}
