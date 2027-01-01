#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v flutter >/dev/null || { echo 'Install Flutter SDK first.'; exit 1; }
# Generate native platform scaffolds only when missing, without replacing app source.
if [[ ! -d android || ! -d ios || ! -d web ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  flutter create --platforms=android,ios,web --org com.qodetech --project-name kumpaw "$tmp/kumpaw"
  for platform in android ios web; do
    if [[ ! -d "$platform" ]]; then cp -R "$tmp/kumpaw/$platform" .; fi
  done
  if [[ ! -f .metadata ]]; then cp "$tmp/kumpaw/.metadata" .; fi
fi
# Display name shown to users (package/bundle IDs stay unchanged until approved).
APP_NAME="Kumpaw"
if [[ -f android/app/src/main/AndroidManifest.xml ]]; then
  sed -i.bak -E "s/android:label=\"[^\"]*\"/android:label=\"$APP_NAME\"/" android/app/src/main/AndroidManifest.xml && rm -f android/app/src/main/AndroidManifest.xml.bak
fi
if [[ -f ios/Runner/Info.plist ]]; then
  APP_NAME="$APP_NAME" perl -0pi -e 's#(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)#${1}$ENV{APP_NAME}${2}#' ios/Runner/Info.plist
fi
# Deep link for Google/Facebook/Apple sign-in callback (com.qodetech.kumpaw://login-callback).
MANIFEST=android/app/src/main/AndroidManifest.xml
if [[ -f $MANIFEST ]] && ! grep -q 'android:host="login-callback"' $MANIFEST; then
  perl -0pi -e 's#</activity>#    <intent-filter>\n                <action android:name="android.intent.action.VIEW"/>\n                <category android:name="android.intent.category.DEFAULT"/>\n                <category android:name="android.intent.category.BROWSABLE"/>\n                <data android:scheme="com.qodetech.kumpaw" android:host="login-callback"/>\n            </intent-filter>\n        </activity>#' $MANIFEST
fi
# Profile links (kumpaw.id/u/<code>): com.qodetech.kumpaw://u/<code> always opens
# the app; the https link does so once https://kumpaw.id/.well-known/assetlinks.json
# exists (docs/PROFILE_LINKS.md), until then it opens the website.
# app_links delivers them, so Flutter's own handling (named routes) is off.
if [[ -f $MANIFEST ]] && ! grep -q 'android:pathPrefix="/u/"' $MANIFEST; then
  perl -0pi -e 's#</activity>#    <meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>\n            <intent-filter>\n                <action android:name="android.intent.action.VIEW"/>\n                <category android:name="android.intent.category.DEFAULT"/>\n                <category android:name="android.intent.category.BROWSABLE"/>\n                <data android:scheme="com.qodetech.kumpaw" android:host="u"/>\n            </intent-filter>\n            <intent-filter android:autoVerify="true">\n                <action android:name="android.intent.action.VIEW"/>\n                <category android:name="android.intent.category.DEFAULT"/>\n                <category android:name="android.intent.category.BROWSABLE"/>\n                <data android:scheme="https" android:host="kumpaw.id" android:pathPrefix="/u/"/>\n            </intent-filter>\n        </activity>#' $MANIFEST
  grep -q 'android:pathPrefix="/u/"' $MANIFEST || { echo "Profile link patch did not apply to $MANIFEST"; exit 1; }
fi
PLIST=ios/Runner/Info.plist
if [[ -f $PLIST ]] && ! grep -q 'com.qodetech.kumpaw</string>' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>com.qodetech.kumpaw</string>\n\t\t\t</array>\n\t\t</dict>\n\t</array>\n</dict>\n</plist>\n#' $PLIST
fi
if [[ -f $PLIST ]] && ! grep -q 'FlutterDeepLinkingEnabled' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>FlutterDeepLinkingEnabled</key>\n\t<false/>\n</dict>\n</plist>\n#' $PLIST
fi
# Permissions: internet, approximate location; fine location only for live sharing (no background location).
if [[ -f $MANIFEST ]] && ! grep -q 'ACCESS_COARSE_LOCATION' $MANIFEST; then
  perl -0pi -e 's#(<manifest[^>]*>)#$1\n    <uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>#' $MANIFEST
fi
# 0.7.1: live location for friends needs precise location (foreground only).
if [[ -f $MANIFEST ]] && ! grep -q 'ACCESS_FINE_LOCATION' $MANIFEST; then
  perl -0pi -e 's#(<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>)#$1\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>#' $MANIFEST
fi
if [[ -f $PLIST ]] && ! grep -q 'NSLocationWhenInUseUsageDescription' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>NSLocationWhenInUseUsageDescription</key>\n\t<string>Kumpaw memakai lokasi Anda saat Anda memilih berbagi area (dibulatkan), membagikan lokasi live ke teman, atau mengirim lokasi di chat pet hilang (lokasi tepat, hanya selama aplikasi terbuka).</string>\n\t<key>NSPhotoLibraryUsageDescription</key>\n\t<string>Kumpaw memakai foto yang Anda pilih untuk profil dan hewan peliharaan.</string>\n\t<key>NSCameraUsageDescription</key>\n\t<string>Kumpaw memakai kamera bila Anda memotret hewan peliharaan.</string>\n</dict>\n</plist>\n#' $PLIST
fi
# Apple requires this text because the location plugin contains the "Always" API
# (ITMS-90683). Kumpaw never asks for "Always": the plugin asks for "While
# Using" whenever NSLocationWhenInUseUsageDescription is present.
if [[ -f $PLIST ]] && ! grep -q 'NSLocationAlwaysAndWhenInUseUsageDescription' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>\n\t<string>Kumpaw memakai lokasi Anda hanya selama aplikasi terbuka, saat Anda memilih berbagi area (dibulatkan), membagikan lokasi live ke teman, atau mengirim lokasi di chat pet hilang (lokasi tepat). Kumpaw tidak memakai lokasi di latar belakang.</string>\n</dict>\n</plist>\n#' $PLIST
fi
# Branding: launcher icons, iOS app icon and launch screen from branding/ (re-applied on every run).
if [[ -d android/app/src/main/res ]]; then
  cp -R branding/android-res/. android/app/src/main/res/
  mkdir -p android/app/src/main/res/drawable-xxxhdpi
  cp branding/launch/launch_logo.png android/app/src/main/res/drawable-xxxhdpi/launch_logo.png
  for d in drawable drawable-v21; do
    if [[ -d android/app/src/main/res/$d ]]; then
      cat > android/app/src/main/res/$d/launch_background.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@color/ic_launcher_background" />
    <item>
        <bitmap android:gravity="center" android:src="@drawable/launch_logo" />
    </item>
</layer-list>
XML
    fi
  done
fi
if [[ -d ios/Runner/Assets.xcassets ]]; then
  rm -rf ios/Runner/Assets.xcassets/AppIcon.appiconset
  cp -R branding/ios-AppIcon.appiconset ios/Runner/Assets.xcassets/AppIcon.appiconset
  mkdir -p ios/Runner/Assets.xcassets/LaunchImage.imageset
  cp branding/launch/LaunchImage*.png ios/Runner/Assets.xcassets/LaunchImage.imageset/
fi
if [[ -d web ]]; then
  cp -R branding/web/. web/
fi
# Contacts (read only, used after in-app consent to find friends; nothing uploaded raw).
if [[ -f $MANIFEST ]] && ! grep -q 'READ_CONTACTS' $MANIFEST; then
  perl -0pi -e 's#(<manifest[^>]*>)#$1\n    <uses-permission android:name="android.permission.READ_CONTACTS"/>#' $MANIFEST
fi
if [[ -f $PLIST ]] && ! grep -q 'NSContactsUsageDescription' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>NSContactsUsageDescription</key>\n\t<string>Kumpaw mencocokkan kontak Anda (dalam bentuk kode acak) untuk menemukan teman yang juga memakai Kumpaw. Buku alamat tidak disimpan.</string>\n</dict>\n</plist>\n#' $PLIST
fi
# iOS / App Store: microphone (video with sound), export-compliance answer
# (only standard HTTPS encryption), and the Sign in with Apple entitlement.
if [[ -f $PLIST ]] && ! grep -q 'NSMicrophoneUsageDescription' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>NSMicrophoneUsageDescription</key>\n\t<string>Kumpaw memakai mikrofon hanya saat Anda merekam video hewan peliharaan.</string>\n\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>\n</dict>\n</plist>\n#' $PLIST
fi
PBX=ios/Runner.xcodeproj/project.pbxproj
if [[ -f $PBX ]]; then
  cat > ios/Runner/Runner.entitlements <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.developer.applesignin</key>
	<array>
		<string>Default</string>
	</array>
</dict>
</plist>
XML
  # Push needs "Push Notifications" on the App ID, or signing fails; so only
  # once the Firebase values for iOS are filled in.
  if grep -Eq '"FIREBASE_IOS_APP_ID": *"[^"]+"' config/connected.json; then
    perl -0pi -e 's#<dict>#<dict>\n\t<key>aps-environment</key>\n\t<string>production</string>#' ios/Runner/Runner.entitlements
  fi
  if ! grep -q 'CODE_SIGN_ENTITLEMENTS' $PBX; then
    perl -pi -e 's#^(\s*)(INFOPLIST_FILE = Runner/Info.plist;)#$1CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;\n$1$2#' $PBX
  fi
  grep -q 'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements' $PBX || { echo "Entitlements patch did not apply to $PBX"; exit 1; }
  # iPhone only (the layout is phone-first; avoids required iPad screenshots and iPad review).
  perl -pi -e 's#TARGETED_DEVICE_FAMILY = "1,2";#TARGETED_DEVICE_FAMILY = 1;#' $PBX
fi
# Push notifications. Firebase is used for delivery only and is set up
# from Dart with the public values in config/connected.json. Android also needs
# them as resources, so a notification shows while the app is closed.
# Registration uses the Firebase installation ID and starts only when the app
# asks for it (after sign-in and permission), never on its own.
if [[ -f $MANIFEST ]] && ! grep -q 'firebase_messaging_installation_id_enabled' $MANIFEST; then
  perl -0pi -e 's#</application>#    <meta-data android:name="firebase_messaging_installation_id_enabled" android:value="true"/>\n        <meta-data android:name="firebase_messaging_auto_init_enabled" android:value="false"/>\n        <meta-data android:name="com.google.firebase.messaging.default_notification_icon" android:resource="\@drawable/ic_stat_kumpaw"/>\n        <meta-data android:name="com.google.firebase.messaging.default_notification_channel_id" android:value="kumpaw_umum"/>\n    </application>#' $MANIFEST
  grep -q 'firebase_messaging_installation_id_enabled' $MANIFEST || { echo "Push patch did not apply to $MANIFEST"; exit 1; }
fi
if [[ -d android/app/src/main/res/values ]]; then
  python3 - config/connected.json android/app/src/main/res/values/kumpaw_firebase.xml <<'PY'
import json, os, sys
from xml.sax.saxutils import escape
src, out = sys.argv[1:]
c = json.load(open(src)) if os.path.exists(src) else {}
names = {"google_app_id": "FIREBASE_ANDROID_APP_ID", "gcm_defaultSenderId": "FIREBASE_SENDER_ID",
         "google_api_key": "FIREBASE_ANDROID_API_KEY", "project_id": "FIREBASE_PROJECT_ID"}
if all(c.get(k) for k in names.values()):
    rows = "".join(f'    <string name="{n}" translatable="false">{escape(c[k])}</string>\n' for n, k in names.items())
    open(out, "w").write(f'<?xml version="1.0" encoding="utf-8"?>\n<resources>\n{rows}</resources>\n')
elif os.path.exists(out):
    os.remove(out)
PY
fi
ACTIVITY=android/app/src/main/kotlin/com/qodetech/kumpaw/MainActivity.kt
if [[ -f $ACTIVITY ]] && ! grep -q 'kumpaw_umum' $ACTIVITY; then
  cat > $ACTIVITY <<'KT'
package com.qodetech.kumpaw

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Channel for push notifications: sound and heads-up banner.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("kumpaw_umum", "Kumpaw", NotificationManager.IMPORTANCE_HIGH)
            )
        }
    }
}
KT
fi
if [[ -f $PLIST ]] && ! grep -q 'FirebaseMessagingInstallationIdEnabled' $PLIST; then
  perl -0pi -e 's#</dict>\s*</plist>\s*$#\t<key>FirebaseMessagingInstallationIdEnabled</key>\n\t<true/>\n\t<key>FirebaseMessagingAutoInitEnabled</key>\n\t<false/>\n</dict>\n</plist>\n#' $PLIST
fi
# iOS: taps on a notification reach the app also when it was closed (UIScene).
DELEGATE=ios/Runner/AppDelegate.swift
if [[ -f $DELEGATE ]] && ! grep -q 'configureNotificationCenterDelegate' $DELEGATE; then
  perl -0pi -e 's#import UIKit\n#import UIKit\nimport firebase_messaging\n#; s#(\n\s*)(return super\.application\(application, didFinishLaunchingWithOptions: launchOptions\))#$1FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()$1$2#' $DELEGATE
  grep -q 'configureNotificationCenterDelegate' $DELEGATE || { echo "Push patch did not apply to $DELEGATE"; exit 1; }
fi
# Google Play: release signing from android/key.properties (written by CI from
# repository secrets, never committed) and target/compile SDK at least 36.
# Without key.properties the release build keeps Flutter's default signing.
GRADLE=android/app/build.gradle.kts
if [[ -f $GRADLE ]] && ! grep -q 'playKeyProps' $GRADLE; then
  perl -0pi -e 's#\A#import java.util.Properties\n\n#' $GRADLE
  perl -0pi -e 's#\nandroid \{#\nval playKeyProps = Properties().apply {\n    val f = rootProject.file("key.properties")\n    if (f.exists()) f.inputStream().use { load(it) }\n}\n\nandroid {\n    signingConfigs {\n        if (!playKeyProps.isEmpty) {\n            create("play") {\n                storeFile = file(playKeyProps.getProperty("storeFile"))\n                storePassword = playKeyProps.getProperty("storePassword")\n                keyAlias = playKeyProps.getProperty("keyAlias")\n                keyPassword = playKeyProps.getProperty("keyPassword")\n            }\n        }\n    }#' $GRADLE
  perl -pi -e 's#signingConfig = signingConfigs.getByName\("debug"\)#signingConfig = if (playKeyProps.isEmpty) signingConfigs.getByName("debug") else signingConfigs.getByName("play")#' $GRADLE
  perl -pi -e 's#compileSdk = flutter.compileSdkVersion#compileSdk = maxOf(flutter.compileSdkVersion, 36)#; s#targetSdk = flutter.targetSdkVersion#targetSdk = maxOf(flutter.targetSdkVersion, 36)#' $GRADLE
  grep -q 'getByName("play")' $GRADLE || { echo "Play signing patch did not apply to $GRADLE"; exit 1; }
fi
flutter pub get
flutter doctor
