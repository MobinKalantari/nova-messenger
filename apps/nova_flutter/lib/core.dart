import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// NOVA visual identity.
class NovaColors {
  static const navy = Color(0xFF070B1A);
  static const navySoft = Color(0xFF0E1530);
  static const surfaceDark = Color(0xFF121A36);
  static const surfaceDark2 = Color(0xFF1A2448);
  static const violet = Color(0xFF7C4DFF);
  static const electric = Color(0xFF2F6BFF);
  static const cyan = Color(0xFF19E3D1);
  static const lightBg = Color(0xFFF6F7FB);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightText = Color(0xFF11162B);
  static const danger = Color(0xFFFF5470);
  static const success = Color(0xFF2ED47A);

  static const brandGradient = LinearGradient(
    colors: [violet, electric],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static const accentGradient = LinearGradient(
    colors: [electric, cyan],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

ThemeData buildNovaTheme(Brightness brightness, double fontScale) {
  final isDark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: NovaColors.violet,
    brightness: brightness,
    primary: NovaColors.violet,
    secondary: NovaColors.cyan,
    surface: isDark ? NovaColors.surfaceDark : NovaColors.lightSurface,
    error: NovaColors.danger,
  );
  final base = isDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  final textTheme = base.textTheme.apply(
    bodyColor: isDark ? Colors.white : NovaColors.lightText,
    displayColor: isDark ? Colors.white : NovaColors.lightText,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: isDark ? NovaColors.navy : NovaColors.lightBg,
    textTheme: textTheme,
    fontFamilyFallback: const ['Vazirmatn', 'Segoe UI', 'Tahoma', 'Arial'],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: isDark ? Colors.white : NovaColors.lightText,
    ),
    cardTheme: CardThemeData(
      color: isDark ? NovaColors.surfaceDark : NovaColors.lightSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isDark ? NovaColors.surfaceDark2.withValues(alpha: 0.7) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: NovaColors.violet, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: NovaColors.violet,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: isDark ? NovaColors.navySoft : Colors.white,
      indicatorColor: NovaColors.violet.withValues(alpha: 0.18),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 11)),
    ),
    dividerTheme: DividerThemeData(color: isDark ? Colors.white10 : Colors.black12),
    dialogTheme: DialogThemeData(
      backgroundColor: isDark ? NovaColors.surfaceDark : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Small two-language dictionary. Persian is the default language.
class NovaStrings {
  final bool fa;
  const NovaStrings(this.fa);

  static const _values = <String, List<String>>{
    // key: [fa, en]
    'appName': ['نوا مسنجر', 'NOVA Messenger'],
    'tagline': ['آزادانه وصل شو. امن گفتگو کن.', 'Connect Freely. Communicate Securely.'],
    'continueBtn': ['ادامه', 'Continue'],
    'login': ['ورود', 'Sign in'],
    'register': ['ثبت‌نام', 'Create account'],
    'welcomeTitle': ['به NOVA خوش آمدید', 'Welcome to NOVA'],
    'welcomeSub': ['پیام‌رسان مدرن، سریع و امن برای ویندوز و اندروید', 'A modern, fast and secure messenger for Windows and Android'],
    'email': ['ایمیل', 'Email'],
    'password': ['رمز عبور', 'Password'],
    'username': ['نام کاربری', 'Username'],
    'displayName': ['نام نمایشی', 'Display name'],
    'loginTitle': ['ورود به حساب', 'Sign in to your account'],
    'registerTitle': ['ساخت حساب جدید', 'Create a new account'],
    'noAccount': ['حساب ندارید؟ ثبت‌نام کنید', 'No account? Create one'],
    'haveAccount': ['قبلاً حساب دارید؟ وارد شوید', 'Already have an account? Sign in'],
    'forgotPassword': ['رمز عبور را فراموش کردم', 'Forgot password?'],
    'verifyTitle': ['تأیید ایمیل', 'Verify your email'],
    'verifySub': ['کد ۶ رقمی ارسال‌شده به ایمیل خود را وارد کنید', 'Enter the 6-digit code sent to your email'],
    'code': ['کد تأیید', 'Verification code'],
    'verify': ['تأیید', 'Verify'],
    'resend': ['ارسال مجدد کد', 'Resend code'],
    'profileSetupTitle': ['تکمیل پروفایل', 'Set up your profile'],
    'serverAddress': ['آدرس سرور', 'Server address'],
    'chats': ['گفتگوها', 'Chats'],
    'contacts': ['مخاطبین', 'Contacts'],
    'calls': ['تماس‌ها', 'Calls'],
    'settings': ['تنظیمات', 'Settings'],
    'search': ['جست‌وجو', 'Search'],
    'searchUsers': ['جست‌وجوی کاربر با نام کاربری', 'Search users by username'],
    'newChat': ['گفتگوی جدید', 'New chat'],
    'savedMessages': ['پیام‌های ذخیره‌شده', 'Saved messages'],
    'newGroup': ['گروه جدید', 'New group'],
    'newChannel': ['کانال جدید', 'New channel'],
    'sendMessage': ['پیام...', 'Message...'],
    'typing': ['در حال تایپ...', 'typing...'],
    'online': ['آنلاین', 'online'],
    'offline': ['آخرین بازدید', 'last seen'],
    'pending': ['در انتظار', 'Pending'],
    'sending': ['در حال ارسال', 'Sending'],
    'sent': ['ارسال شد', 'Sent'],
    'delivered': ['تحویل شد', 'Delivered'],
    'read': ['خوانده شد', 'Read'],
    'failed': ['ارسال نشد', 'Failed'],
    'retry': ['تلاش مجدد', 'Retry'],
    'reply': ['پاسخ', 'Reply'],
    'forward': ['هدایت', 'Forward'],
    'edit': ['ویرایش', 'Edit'],
    'delete': ['حذف', 'Delete'],
    'deleteForMe': ['حذف برای من', 'Delete for me'],
    'deleteForAll': ['حذف برای همه', 'Delete for everyone'],
    'pin': ['سنجاق', 'Pin'],
    'unpin': ['برداشتن سنجاق', 'Unpin'],
    'copy': ['کپی', 'Copy'],
    'cancel': ['انصراف', 'Cancel'],
    'save': ['ذخیره', 'Save'],
    'logout': ['خروج از حساب', 'Sign out'],
    'profile': ['پروفایل', 'Profile'],
    'privacy': ['حریم خصوصی و امنیت', 'Privacy & Security'],
    'devices': ['دستگاه‌های متصل', 'Connected devices'],
    'notifications': ['اعلان‌ها', 'Notifications'],
    'appearance': ['ظاهر و زبان', 'Appearance & language'],
    'theme': ['تم', 'Theme'],
    'dark': ['تیره', 'Dark'],
    'light': ['روشن', 'Light'],
    'system': ['سیستم', 'System'],
    'language': ['زبان', 'Language'],
    'persian': ['فارسی', 'Persian'],
    'english': ['انگلیسی', 'English'],
    'fontSize': ['اندازه متن', 'Text size'],
    'block': ['مسدودسازی', 'Block'],
    'unblock': ['رفع مسدودیت', 'Unblock'],
    'report': ['گزارش تخلف', 'Report'],
    'clearHistory': ['پاک کردن تاریخچه', 'Clear history'],
    'archive': ['آرشیو', 'Archive'],
    'unarchive': ['خروج از آرشیو', 'Unarchive'],
    'mute': ['بی‌صدا', 'Mute'],
    'unmute': ['باصدا', 'Unmute'],
    'call': ['تماس', 'Call'],
    'voiceCall': ['تماس صوتی', 'Voice call'],
    'videoCall': ['تماس تصویری', 'Video call'],
    'incomingCall': ['تماس ورودی', 'Incoming call'],
    'accept': ['پذیرش', 'Accept'],
    'decline': ['رد', 'Decline'],
    'endCall': ['پایان تماس', 'End call'],
    'muteMic': ['قطع میکروفون', 'Mute mic'],
    'cameraOff': ['خاموش کردن دوربین', 'Camera off'],
    'noChats': ['هنوز گفتگویی ندارید', 'No conversations yet'],
    'noContacts': ['هنوز مخاطبی ندارید', 'No contacts yet'],
    'noCalls': ['تماس اخیری ندارید', 'No recent calls'],
    'loading': ['در حال بارگذاری...', 'Loading...'],
    'error': ['خطا', 'Error'],
    'networkError': ['اتصال به سرور برقرار نشد. اطلاعات محلی همچنان در دسترس است.', 'Cannot reach the server. Local data stays available.'],
    'encrypted': ['رمزنگاری سرتاسری', 'End-to-end encrypted'],
    'encryptedHint': ['پیام‌های این گفتگو با E2EE محافظت می‌شوند', 'Messages in this chat are protected with E2EE'],
    'notEncrypted': ['بدون رمزنگاری سرتاسری', 'Not end-to-end encrypted'],
    'attach': ['پیوست', 'Attach'],
    'photo': ['تصویر', 'Photo'],
    'video': ['ویدئو', 'Video'],
    'file': ['فایل', 'File'],
    'location': ['موقعیت مکانی', 'Location'],
    'contact': ['مخاطب', 'Contact'],
    'members': ['اعضا', 'Members'],
    'subscribers': ['اعضا', 'Subscribers'],
    'admin': ['مدیر', 'Admin'],
    'owner': ['مالک', 'Owner'],
    'member': ['عضو', 'Member'],
    'create': ['ایجاد', 'Create'],
    'title': ['نام', 'Title'],
    'description': ['توضیحات', 'Description'],
    'public': ['عمومی', 'Public'],
    'private': ['خصوصی', 'Private'],
    'join': ['عضویت', 'Join'],
    'leave': ['خروج', 'Leave'],
    'deleteGroup': ['حذف گروه', 'Delete group'],
    'deleteChannel': ['حذف کانال', 'Delete channel'],
    'addMembers': ['افزودن عضو', 'Add members'],
    'inviteLink': ['لینک دعوت', 'Invite link'],
    'searchInChat': ['جست‌وجو در گفتگو', 'Search in chat'],
    'gallery': ['رسانه‌ها', 'Media gallery'],
    'bio': ['بیوگرافی', 'Bio'],
    'newPassword': ['رمز عبور جدید', 'New password'],
    'currentPassword': ['رمز عبور فعلی', 'Current password'],
    'changePassword': ['تغییر رمز عبور', 'Change password'],
    'sessions': ['نشست‌های فعال', 'Active sessions'],
    'logoutOthers': ['خروج از سایر نشست‌ها', 'Sign out other sessions'],
    'deleteAccount': ['حذف کامل حساب', 'Delete account'],
    'exportData': ['دریافت خروجی اطلاعات', 'Export my data'],
    'send': ['ارسال', 'Send'],
    'shareLocation': ['اشتراک موقعیت فعلی', 'Share current location'],
    'locationShared': ['موقعیت به‌صورت متنی ارسال می‌شود', 'Location is sent as coordinates you confirm'],
    'done': ['تمام', 'Done'],
    'skip': ['رد کردن', 'Skip'],
    'today': ['امروز', 'Today'],
    'yesterday': ['دیروز', 'Yesterday'],
    'notAvailable': ['در این نسخه فعال نیست', 'Not available in this version'],
  };

  String call(String key) {
    final entry = _values[key];
    if (entry == null) return key;
    return fa ? entry[0] : entry[1];
  }

  String get localeCode => fa ? 'fa' : 'en';
}

String formatTime(int millis) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  return DateFormat.Hm().format(d);
}

String formatDay(int millis, NovaStrings s) {
  final d = DateTime.fromMillisecondsSinceEpoch(millis);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return s.call('today');
  if (diff == 1) return s.call('yesterday');
  return DateFormat('yyyy/MM/dd').format(d);
}

String formatDateTime(int millis) {
  return DateFormat('yyyy/MM/dd HH:mm').format(DateTime.fromMillisecondsSinceEpoch(millis));
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String avatarInitials(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return '?';
  final parts = trimmed.split(RegExp(r'\s+'));
  if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
  return (parts[0].substring(0, 1) + parts[1].substring(0, 1)).toUpperCase();
}
