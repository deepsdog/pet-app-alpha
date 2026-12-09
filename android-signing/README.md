# Alpha test signing key (NOT the Play Store key)

`kumpaw-alpha.keystore` signs the APKs that CI publishes for closed alpha
testing, so each new build installs as an update over the previous one.
It uses the standard Android debug credentials (store/key password
`android`, alias `androiddebugkey`) and is copied to `~/.android/debug.keystore`
by the workflow. It is deliberately low-value: never use it for Google Play.
For Play, create a separate upload key held only by the product owner and
enroll in Play App Signing.
