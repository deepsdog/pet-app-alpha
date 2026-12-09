$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Install Flutter SDK first.' }
if (!(Test-Path android) -or !(Test-Path ios)) {
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
  try {
    flutter create --platforms=android,ios --org com.qodetech --project-name petaround (Join-Path $tmp 'petaround')
    if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }
    foreach ($platform in @('android','ios')) { if (!(Test-Path $platform)) { Copy-Item (Join-Path $tmp "petaround/$platform") -Destination . -Recurse } }
    if (!(Test-Path .metadata)) { Copy-Item (Join-Path $tmp 'petaround/.metadata') -Destination . }
  } finally { if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force } }
}
# Display name shown to users (package/bundle IDs stay unchanged until approved).
$AppName = 'Kumpaw'
$manifest = 'android/app/src/main/AndroidManifest.xml'
if (Test-Path $manifest) { (Get-Content $manifest -Raw) -replace 'android:label="[^"]*"', "android:label=`"$AppName`"" | Set-Content $manifest -NoNewline }
$plist = 'ios/Runner/Info.plist'
if (Test-Path $plist) { (Get-Content $plist -Raw) -replace '(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)', "`${1}$AppName`${2}" | Set-Content $plist -NoNewline }
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
flutter doctor
