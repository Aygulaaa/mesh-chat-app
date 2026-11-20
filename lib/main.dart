import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'app/di/injection_container.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _registerAssetLicenses();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(statusBarColor: Colors.transparent),
  );
  await initDependencies();
  runApp(const MeshChatApp());
}

/// Bundled art and fonts are open source; their licenses must ship with the
/// app. They appear in Profile → Open-source licenses.
void _registerAssetLicenses() {
  const assets = {
    'Fluent Emoji (stickers)': 'assets/stickers/LICENSE-fluent-emoji.txt',
    'Blobmoji (stickers)': 'assets/stickers/LICENSE-blobmoji.txt',
    'Plus Jakarta Sans (font)': 'assets/fonts/OFL.txt',
  };
  LicenseRegistry.addLicense(() async* {
    for (final entry in assets.entries) {
      yield LicenseEntryWithLineBreaks(
        [entry.key],
        await rootBundle.loadString(entry.value),
      );
    }
  });
}
