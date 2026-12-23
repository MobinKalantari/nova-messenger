import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core.dart';
import 'screens_auth.dart';
import 'screens_chat.dart';
import 'screens_features.dart';
import 'screens_home.dart';
import 'state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: NovaApp()));
}

class NovaApp extends ConsumerWidget {
  const NovaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final themeMode = settings.systemTheme ? ThemeMode.system : (settings.dark ? ThemeMode.dark : ThemeMode.light);
    return MaterialApp(
      title: 'NOVA Messenger',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: buildNovaTheme(Brightness.light, settings.fontScale),
      darkTheme: buildNovaTheme(Brightness.dark, settings.fontScale),
      locale: Locale(settings.fa ? 'fa' : 'en'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(settings.fontScale)),
          child: Directionality(
            textDirection: settings.fa ? TextDirection.rtl : TextDirection.ltr,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: const RootGate(),
    );
  }
}

class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final call = ref.watch(callProvider);
    final lock = ref.watch(appLockProvider);
    Widget child;
    if (lock.enabled && lock.locked) {
      child = const LockScreen();
    } else if (!auth.initialized) {
      child = const SplashScreen();
    } else if (auth.needsVerification) {
      child = const VerifyEmailScreen();
    } else if (auth.signedIn) {
      child = const HomeScreen();
    } else {
      child = const WelcomeScreen();
    }
    return Stack(
      children: [
        child,
        if (call.active) const CallOverlay(),
      ],
    );
  }
}
