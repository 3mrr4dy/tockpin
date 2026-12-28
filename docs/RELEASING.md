# Releasing Tockpin

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
2. Write `.github/release-notes/vX.Y.Z.md`.
3. Merge to `main`. The **Draft release** workflow builds the universal app, tests it and attaches `Tockpin-vX.Y.Z-macOS.dmg` to a draft.
4. Download the draft's disk image, install it on a Mac and set a timer.
5. Publish the draft on GitHub. Leave **Set as a pre-release** off: the app's update check only sees full releases, and tells people about this one within a day.

The workflow never publishes, and stops if the version is already published.

## Signing and notarization

Without the secrets below, the app is signed ad hoc and people have to approve it in System Settings for every version. With all five, the same workflow signs it with a Developer ID, has Apple notarize the disk image, staples the ticket and checks the result with Gatekeeper. If only some are set, it stops and names the missing ones.

This needs a paid [Apple Developer Program](https://developer.apple.com/programs/enroll/) membership.

| Repository secret | What it holds |
| --- | --- |
| `MACOS_CERTIFICATE` | The **Developer ID Application** certificate with its private key, exported from Keychain Access as `.p12`, in base64 (`base64 -i certificate.p12`) |
| `MACOS_CERTIFICATE_PASSWORD` | The password chosen for that export |
| `NOTARY_KEY` | An App Store Connect team API key (`.p8`) with the Developer role, in base64 |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the list of keys |

Only the Account Holder can create the certificate. Keep a copy of the `.p12`: anyone who has it and its password can sign software as you, and it never belongs in this repository.

After the first notarized release, remove the approval steps from `README.md` and the release notes. The signature changes, so macOS may ask people once more for access to Reminders. If [assistants](ASSISTANTS.md) are on, a connected one may need **Restore Connection** in **Settings → Assistants**, or connecting again.

## Entitlements

Notarization requires the hardened runtime, so every build uses it, ad hoc ones included. The app isn't sandboxed and needs one entitlement, in `Tools/Tockpin.entitlements`:

- `com.apple.security.personal-information.calendars`, which covers Apple Reminders as well as calendars.

Notifications, sounds, global shortcuts, launch at login, the Keychain and the network need none. If the app ever uses the microphone, camera, contacts or location, or controls other apps, add the matching entitlement here.
