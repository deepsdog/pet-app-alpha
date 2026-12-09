# Alpha test signing key (NOT the Play Store key)

The key that signs the alpha APKs published by CI is stored **only** in the
repository secret `ALPHA_KEYSTORE_B64` (base64 of a PKCS12 keystore, alias
`androiddebugkey`). The workflow writes it to `~/.android/debug.keystore`, so
each new build installs as an update over the previous one.

The earlier key (`kumpaw-alpha.keystore`, committed until 0.5.1) was public and
is retired: anyone could have signed a fake update with it. Builds signed with
the new key need **one uninstall** of the old Kumpaw alpha before installing.

Never commit a keystore. For Google Play, create a separate upload key held
only by the product owner and enroll in Play App Signing.

Owner step (once): GitHub → Settings → Secrets and variables → Actions →
New repository secret → name `ALPHA_KEYSTORE_B64`, value = the base64 text
you received privately.
