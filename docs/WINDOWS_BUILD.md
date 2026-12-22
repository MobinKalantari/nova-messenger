# Windows build guide (NOVA Messenger)

Flutter Windows desktop builds need the Microsoft C++ toolchain:

1. Install **Visual Studio 2022 Build Tools** with the workload
   **Desktop development with C++** (includes MSVC, CMake, Windows SDK).
   You can use the Visual Studio Installer or:
   `winget install Microsoft.VisualStudio.2022.BuildTools` and then add the
   workload in the installer. This needs administrator rights and several GB of
   disk space.

2. Verify:

```bash
flutter doctor -v
# "Visual Studio - develop Windows apps" must show a green check
```

3. Build:

```bash
cd apps/nova_flutter
export PUB_HOSTED_URL=https://pub.flutter-io.cn       # only if pub.dev is blocked
export FLUTTER_STORAGE_BASE_URL=https://mirror.nju.edu.cn/flutter
flutter pub get
flutter build windows --release
# Output: build/windows/x64/runner/Release/nova_flutter.exe (plus DLLs and data folder)
```

4. Installer options (free):

- **Inno Setup** (free): script a setup that copies the Release folder, creates
  Start Menu and Desktop shortcuts, adds an uninstaller, and optionally starts
  NOVA on login. Use the NOVA logo as the icon.
- **MSIX Packaging Tool** (free from Microsoft Store) if you prefer MSIX.

5. Useful next steps for a production installer (not included in this build):

- App icon: replace `windows/runner/resources/app_icon.ico`.
- Tray / minimize-to-tray and run-at-startup: add `tray_manager` and
  `window_manager` packages and handle the close event to hide the window.
- Windows notifications: add a toast library or `flutter_local_notifications`.
- Code signing (optional): an Authenticode certificate avoids SmartScreen
  warnings; certificates are not free.

If Visual Studio is not available in your environment, the Windows desktop
target cannot be compiled. The Flutter source is shared with Android, so the
same code runs on Windows once the toolchain is installed.
