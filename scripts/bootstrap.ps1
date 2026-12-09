$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Install Flutter SDK first.' }
if (!(Test-Path android) -or !(Test-Path ios) -or !(Test-Path web)) {
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
  try {
    flutter create --platforms=android,ios,web --org com.qodetech --project-name kumpaw (Join-Path $tmp 'kumpaw')
    if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }
    foreach ($platform in @('android','ios','web')) { if (!(Test-Path $platform)) { Copy-Item (Join-Path $tmp "kumpaw/$platform") -Destination . -Recurse } }
    if (!(Test-Path .metadata)) { Copy-Item (Join-Path $tmp 'kumpaw/.metadata') -Destination . }
  } finally { if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force } }
}
# Display name shown to users (package/bundle IDs stay unchanged until approved).
$AppName = 'Kumpaw'
$manifest = 'android/app/src/main/AndroidManifest.xml'
if (Test-Path $manifest) { (Get-Content $manifest -Raw) -replace 'android:label="[^"]*"', "android:label=`"$AppName`"" | Set-Content $manifest -NoNewline }
$plist = 'ios/Runner/Info.plist'
if (Test-Path $plist) { (Get-Content $plist -Raw) -replace '(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)', "`${1}$AppName`${2}" | Set-Content $plist -NoNewline }
# Branding: launcher icons, iOS app icon and launch screen from branding/ (re-applied on every run).
$res = 'android/app/src/main/res'
if (Test-Path $res) {
  Copy-Item 'branding/android-res/*' -Destination $res -Recurse -Force
  New-Item -ItemType Directory -Force -Path "$res/drawable-xxxhdpi" | Out-Null
  Copy-Item 'branding/launch/launch_logo.png' -Destination "$res/drawable-xxxhdpi/launch_logo.png" -Force
  $launchXml = @"
<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@color/ic_launcher_background" />
    <item>
        <bitmap android:gravity="center" android:src="@drawable/launch_logo" />
    </item>
</layer-list>
"@
  foreach ($d in @('drawable','drawable-v21')) { if (Test-Path "$res/$d") { Set-Content "$res/$d/launch_background.xml" $launchXml } }
}
$xc = 'ios/Runner/Assets.xcassets'
if (Test-Path $xc) {
  if (Test-Path "$xc/AppIcon.appiconset") { Remove-Item "$xc/AppIcon.appiconset" -Recurse -Force }
  Copy-Item 'branding/ios-AppIcon.appiconset' -Destination "$xc/AppIcon.appiconset" -Recurse
  New-Item -ItemType Directory -Force -Path "$xc/LaunchImage.imageset" | Out-Null
  Copy-Item 'branding/launch/LaunchImage*.png' -Destination "$xc/LaunchImage.imageset" -Force
}
if (Test-Path web) { Copy-Item 'branding/web/*' -Destination web -Recurse -Force }
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
flutter doctor
