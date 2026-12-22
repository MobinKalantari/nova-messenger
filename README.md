# NOVA Messenger

> **Connect Freely. Communicate Securely.**
> پیام‌رسان مدرن، امن و چندسکویی — ساخته‌شده با Flutter + Node.js

NOVA یک پیام‌رسان واقعی و قابل اجراست: ثبت‌نام و ورود، گفتگوی خصوصی با رمزنگاری
سرتاسری، تحویل پیام در حالت آفلاین، گروه، کانال، فایل رمزنگاری‌شده و تماس صوتی/تصویری
یک‌به‌یک با WebRTC. بک‌اند روی هر میزبان Node.js (رایگان یا محلی) اجرا می‌شود و هیچ
وابستگی به سرویس پولی ندارد. هیچ حساب ابری به‌صورت خودکار ساخته نشده است.

---

## ۱. وضعیت واقعی پروژه (صادقانه)

| بخش | وضعیت |
|---|---|
| بک‌اند (API، WebSocket، دیتابیس، صف آفلاین، گروه، کانال، فایل، سیگنالینگ تماس) | **پیاده‌سازی و تست‌شده** — ۱۲ گروه تست خودکار، همه قبول (`backend/tests/api.test.js`) |
| تست سناریوی دو کاربر آنلاین، آفلاین، قطع اینترنت (صف/Idempotency)، گروه، کانال، امنیت دسترسی، محدودیت نرخ | **تست‌شده در سطح بک‌اند** |
| سورس اپ Flutter (ویندوز + اندروید) | نوشته شده؛ نتیجه کامپایل/بیلد در `TEST_REPORT.md` ثبت می‌شود |
| APK/AAB اندروید | تلاش بیلد در `TEST_REPORT.md` ثبت می‌شود |
| نسخه ویندوز (EXE/Installer) | نیازمند Visual Studio C++ Build Tools است که در این سیستم نصب نیست (در `TEST_REPORT.md` توضیح داده شده) |
| رمزنگاری سرتاسری خصوصی (X25519 + AES-256-GCM) | پیاده‌سازی‌شده؛ **بدون** Double Ratchet/Forward Secrecy و بدون تأیید کلید — جزئیات در `SECURITY.md` |
| E2EE گروه/کانال | پیاده‌سازی نشده (در UI هم اعلام می‌شود) |
| اعلان FCM / ویندوز | پیاده‌سازی نشده؛ فقط اعلان درون‌برنامه‌ای |
| تماس گروهی | پیاده‌سازی نشده (فقط ۱:۱ WebRTC) |
| ضبط پیام صوتی / پخش ویدئو درون‌برنامه | پیاده‌سازی نشده (ارسال فایل صوتی/ویدئویی و ذخیره آن کار می‌کند) |

جدول کامل قابلیت‌ها در بخش ۹ همین فایل است.

---

## ۲. ساختار پروژه

```
apps/nova_flutter/     اپ Flutter (اندروید و ویندوز)
backend/               بک‌اند Node.js + SQLite (node:sqlite)
  migrations/          اسکیمای دیتابیس (001_init.sql)
  src/                 کد سرور
  tests/               تست‌های خودکار node:test
docs/                  راهنماهای تکمیلی
scripts/               اسکریپت‌های کمکی
releases/              خروجی‌های ساخت (APK/AAB/EXE)
ARCHITECTURE.md        معماری فنی
SECURITY.md            امنیت و محدودیت‌ها
COST_AND_LIMITS.md     هزینه‌ها و سهمیه‌های رایگان
TEST_REPORT.md         گزارش واقعی تست‌ها
CHANGELOG.md           تغییرات نسخه
.env.example           نمونه متغیرهای محیطی (بدون مقدار واقعی)
```

---

## ۳. پیش‌نیازها

- **Node.js 22.5 یا بالاتر** (برای `node:sqlite`؛ تست‌شده روی Node 26.14 و npm 11)
- برای اپ: **Flutter 3.50+ / Dart 3.14+**
- برای اندروید: JDK 17، Android SDK (platform 35 + build-tools 35)، Gradle 8.9 (در این سیستم در `C:\Users\mahdi\AndroidDev` موجود است)
- برای ویندوز: Visual Studio 2022 با workload «Desktop development with C++» (در این سیستم نصب نیست)

---

## ۴. راه‌اندازی بک‌اند (اجرا روی کامپیوتر خودتان)

```bash
cd backend
npm install
cp ../.env.example .env        # سپس NOVA_JWT_SECRET را عوض کنید (اجباری در production)
npm start
```

- آدرس پیش‌فرض: `http://127.0.0.1:8787` (پورت با `PORT` تغییر می‌کند)
- بررسی سلامت: `GET http://127.0.0.1:8787/health`
- اتصال WebSocket: `ws://127.0.0.1:8787/ws?token=<accessToken>`
- دیتابیس SQLite و پوشه فایل‌ها در `backend/data/` ساخته می‌شوند.

### ایمیل تأیید در حالت توسعه
با پیش‌فرض `NOVA_EMAIL_MODE=console` کد ۶ رقمی در لاگ سرور چاپ می‌شود و چون
`NOVA_DEV_CODES=1` است در پاسخ API هم برمی‌گردد و در صفحه تأیید اپ نمایش داده
می‌شود. **در production این دو مقدار را خاموش کنید** و یکی از این‌ها را تنظیم کنید:

```env
NOVA_EMAIL_MODE=resend
NOVA_RESEND_API_KEY=...        # حساب Resend خودتان (رایگان)
NOVA_EMAIL_FROM=NOVA <noreply@yourdomain>
```

### متغیرهای مهم (`backend/.env`)
| متغیر | پیش‌فرض | توضیح |
|---|---|---|
| `NOVA_JWT_SECRET` | (اجباری در production) | با `node -e "console.log(require('crypto').randomBytes(48).toString('hex'))"` بسازید |
| `NOVA_DB_PATH` | `./data/nova.sqlite` | مسیر دیتابیس |
| `NOVA_UPLOAD_DIR` | `./data/uploads` | محل فایل‌های رمزنگاری‌شده |
| `NOVA_MAX_UPLOAD_BYTES` | `26214400` (۲۵MB) | سقف حجم فایل |
| `NOVA_STUN_URLS` | STUN گوگل | آدرس‌های STUN با کاما |
| `NOVA_TURN_URL` / `USERNAME` / `CREDENTIAL` | خالی | TURN اختیاری برای شبکه‌های سخت |
| `NOVA_QUEUE_RETENTION_DAYS` | `30` | نگهداری پیام‌های تحویل‌نشده در صف |
| `NOVA_RATE_API_MAX` / `NOVA_RATE_AUTH_MAX` | `300` / `20` | محدودیت نرخ |

### تست‌های بک‌اند
```bash
cd backend
npm test
```
۱۲ گروه تست (فهرست در `TEST_REPORT.md`) شامل ثبت‌نام/ورود، چت آنلاین، صف آفلاین،
Idempotency، گروه، کانال، فایل، تماس، امنیت دسترسی و محدودیت نرخ اجرا می‌شود.

---

## ۵. ساخت و اجرای اپ Flutter

### ۵-۱. نصب/تنظیم Flutter
در این سیستم شبکه به `pub.dev` و `storage.googleapis.com` مسدود بود؛ از آینه‌ها استفاده شد:
```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://mirror.nju.edu.cn/flutter
export PATH="/d/flutter/bin:$PATH"
flutter --version
```
(در این سیستم Flutter در `D:\flutter` نصب شده است.)

### ۵-۲. دریافت بسته‌ها و بررسی کد
```bash
cd apps/nova_flutter
flutter pub get
flutter analyze
```
اگر پوشه‌های پلتفرم (android/windows) وجود نداشتند:
```bash
flutter create --platforms=android,windows --org com.nova --project-name nova_flutter .
```

### ۵-۳. اجرا
```bash
# ویندوز (نیازمند Visual Studio C++)
flutter run -d windows

# اندروید (دستگاه واقعی یا شبیه‌ساز)
flutter run -d <device-id>
```
آدرس سرور پیش‌فرض:
- ویندوز: `http://127.0.0.1:8787`
- شبیه‌ساز اندروید: `http://10.0.2.2:8787`
- **گوشی واقعی:** در صفحه خوش‌آمد گزینه «آدرس سرور» را باز کنید و
  `http://<IP-کامپیوتر>:8787` را وارد کنید. بک‌اند با `HOST=0.0.0.0` گوش می‌دهد؛
  فایروال ویندوز باید پورت ۸۷۸۷ را اجازه دهد. برای استفاده در اینترنت، بک‌اند را
  روی یک میزبان HTTPS بگذارید و آدرس `https://...` را وارد کنید (اپ خودکار به `wss` وصل می‌شود).

### ۵-۴. ساخت APK و AAB
```bash
cd apps/nova_flutter
flutter build apk --release          # خروجی: build/app/outputs/flutter-apk/app-release.apk
flutter build appbundle --release    # خروجی: build/app/outputs/bundle/release/app-release.aab
```
برای امضای انتشار، `android/key.properties` و keystore خودتان را بسازید
(راهنما: `docs/ANDROID_SIGNING.md`). بدون آن، بیلد با کلید debug امضا می‌شود و
مناسب انتشار در Google Play نیست.

### ۵-۵. ساخت نسخه ویندوز
```bash
flutter build windows --release
```
نیازمند Visual Studio با C++ workload است. ساخت Installer با Inno Setup یا
MSIX انجام می‌شود (راهنما در `docs/WINDOWS_BUILD.md`).

### ۵-۶. بیلد رایگان با GitHub Actions (بدون نصب Flutter روی کامپیوتر شما)
اگر نمی‌خواهید Flutter/Android SDK را دانلود کنید، می‌توانید با GitHub Actions
رایگان بسازید:

1. پروژه را در یک ریپازیتوری GitHub (عمومی یا خصوصی) push کنید.
2. در تب Actions گردش‌کار `Build apps` را اجرا کنید (یا یک tag `v*` push کنید).
3. پس از اتمام، فایل‌های APK/AAB و `nova-windows.zip` را از Artifacts دانلود کنید.
4. برای امضای انتشار، Secrets زیر را در Settings → Secrets and variables → Actions بگذارید:
   `KEYSTORE_BASE64`، `KEYSTORE_PASSWORD`، `KEY_PASSWORD`، `KEY_ALIAS`.
   بدون این Secrets، بیلد با کلید debug امضا می‌شود (برای تست مناسب است).

گردش‌کار `CI` هم تست‌های بک‌اند و `flutter analyze` را روی هر push اجرا می‌کند.
پوشه‌های پلتفرم (android/windows) در CI به‌صورت خودکار با `flutter create` ساخته می‌شوند.

---

## ۶. اجرای عمومی بک‌اند (رایگان)

بک‌اند یک سرویس Node.js با دیسک پایدار است. گزینه‌های رایگان و محدودیت‌ها در
`COST_AND_LIMITS.md` آمده است. خلاصه:

1. یک سرویس Web Service در Render/Fly/Koyeb یا یک VM رایگان (Oracle Always Free)
   یا کامپیوتر شخصی + Cloudflare Tunnel بسازید.
2. دستور شروع: `npm start` در پوشه `backend`.
3. متغیرها: `NOVA_JWT_SECRET`، `NOVA_DEV_CODES=0`، `NOVA_EMAIL_MODE=resend` و ...
4. **دیسک پایدار** لازم است تا SQLite و فایل‌ها از بین نروند.
5. TLS توسط خود میزبان یا Cloudflare فراهم می‌شود؛ اپ با `https://` به `wss://` وصل می‌شود.
6. از `backend/data`پشتیبان بگیرید: توقف سرور و کپی `nova.sqlite` + `uploads/`.

---

## ۷. نکات شبکه و محیط (تجربه این سیستم)

- `pub.dev` و `storage.googleapis.com` از این شبکه ۴۰۳ (محدودیت منطقه‌ای) می‌دادند.
  دانلود Flutter SDK از `mirror.nju.edu.cn/flutter` و بسته‌های Dart از
  `pub.flutter-io.cn` انجام شد.
- `dl.google.com` (Google Maven) هم مسدود بود؛ کش Gradle موجود در
  `C:\Users\mahdi\.gradle` کمک می‌کند، اما بیلد اندروید ممکن است به بعضی
  آرتیفکت‌های جدید نیاز داشته باشد که در این شبکه قابل دریافت نیستند.
- Visual Studio C++ Build Tools نصب نیست و نصب آن چند گیگابایت و حدود ۲۰–۴۰ دقیقه
  زمان می‌برد؛ دیسک آزاد C حدود ۱۵GB و D حدود ۱۴GB است.
- JDK 17 (`AndroidDev/jdk`)، Gradle 8.9 (`AndroidDev/gradle`) و Android SDK
  (platform 35، build-tools 35، platform-tools) از قبل موجود بودند.

---

## ۸. عیب‌یابی

| مشکل | راه‌حل |
|---|---|
| اپ به سرور وصل نمی‌شود | آدرس سرور در صفحه خوش‌آمد را بررسی کنید؛ `/health` را در مرورگر باز کنید؛ در گوشی واقعی IP کامپیوتر و فایروال را بررسی کنید. |
| کد تأیید را دریافت نمی‌کنم | در حالت توسعه کد در لاگ سرور چاپ می‌شود و در صفحه تأیید اپ نشان داده می‌شود. برای ایمیل واقعی `NOVA_EMAIL_MODE=resend` را تنظیم کنید. |
| پیام‌ها بین دو کاربر نمی‌رسد | هر دو کاربر باید با یک آدرس سرور وارد شده باشند؛ وضعیت اتصال (آیکون ابر) را ببینید. پیام‌های در صف با اتصال مجدد خودکار ارسال می‌شوند. |
| تماس وصل نمی‌شود | STUN برای بعضی شبکه‌ها کافی نیست؛ TURN تنظیم کنید. |
| رمز عبور/کاربری اشتباه | حداقل ۸ کاراکتر شامل حرف و عدد؛ نام کاربری: حروف کوچک انگلیسی، عدد و `_` و با حرف شروع شود. |
| خطای `NOVA_JWT_SECRET` | یک مقدار تصادفی طولانی در `backend/.env` بگذارید. |

---

## ۹. جدول وضعیت قابلیت‌ها

### پیاده‌سازی‌شده و تست‌شده (بک‌اند با تست خودکار)
| قابلیت | وضعیت |
|---|---|
| ثبت‌نام/ورود/تأیید ایمیل/بازیابی رمز/چرخش توکن/خروج | Implemented & Tested |
| پروفایل، نام کاربری یکتا، تنظیمات، مخاطبین، بلاک، گزارش | Implemented & Tested |
| گفتگوی خصوصی آنلاین + وضعیت تحویل و خواندن | Implemented & Tested |
| صف آفلاین + تحویل هنگام اتصال + تأیید تحویل | Implemented & Tested |
| Idempotency ارسال مجدد | Implemented & Tested |
| ویرایش/حذف (برای من/همه)/واکنش/سنجاق/پاسخ/جستجو/پاک‌سازی تاریخچه | Implemented & Tested |
| گروه: نقش‌ها، مجوز ارسال، دعوت، اخراج، حذف، انتقال مالکیت | Implemented & Tested |
| کانال: عمومی/خصوصی، عضویت، پست، بازدید، مدیران، محدودیت نرخ | Implemented & Tested |
| فایل: آپلود/دانلود احرازهویت‌شده، سقف حجم، MIME، رمزنگاری‌شده | Implemented & Tested |
| تماس: سیگنالینگ و چرخه accept/decline/end/cancel | Implemented & Tested (سیگنالینگ) |
| امنیت دسترسی (کاربر سوم ۴۰۳/۴۰۴، SQLi-style، توکن دست‌کاری‌شده) | Implemented & Tested |
| محدودیت نرخ | Implemented & Tested |

### اپ Flutter
| قابلیت | وضعیت |
|---|---|
| صفحه‌های ورود/ثبت‌نام/تأیید/تکمیل پروفایل | Implemented (بیلد/تست در TEST_REPORT.md) |
| چت خصوصی/گروه/کانال، ارسال/دریافت زنده، حباب پیام، پاسخ/ویرایش/حذف/واکنش/سنجاق | Implemented |
| کش محلی SQLite + Outbox + نمایش آفلاین + Retry | Implemented |
| E2EE خصوصی + رمزنگاری فایل | Implemented (پیاده‌سازی؛ تست میدانی در گزارش) |
| آپلود/دانلود تصویر، ویدئو، فایل، صدا به‌صورت فایل | Implemented (پخش درون‌برنامه/ضبط صدا: Not Implemented) |
| تماس صوتی/تصویری ۱:۱ WebRTC | Implemented (نیازمند تست روی دو دستگاه شبکه واقعی) |
| RTL فارسی، انگلیسی، تم تیره/روشن، اندازه متن | Implemented |
| مدیریت گروه/کانال، دعوت، نقش‌ها | Implemented |
| جستجو، اعلان‌های درون‌برنامه‌ای، گالری رسانه | Implemented |
| موقعیت مکانی | Partially Implemented (ورود دستی مختصات با تأیید کاربر؛ بدون GPS) |
| استیکر/GIF/Sticker bot، پوشه‌بندی، پیام ذخیره‌شده پیشرفته، QR login، پشتیبان‌گیری ابری، آمار مصرف | Not Implemented |
| اعلان سیستمی ویندوز/FCM | Not Implemented / Blocked by External Dependency (نیاز به پروژه Firebase و امضای اپ) |
| بیلد ویندوز (EXE/Installer) | Blocked by External Dependency (Visual Studio C++ نصب نیست) |

---

## ۱۰. مجوز

MIT — فایل `LICENSE`.
