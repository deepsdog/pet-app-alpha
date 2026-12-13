# QA and acceptance checklist
Status: all Flutter and SQL runtime checks NOT RUN in authoring environment.

## Automated checks
Run `flutter pub get`, `dart format --output=none --set-exit-if-changed lib test` (source may require formatting; apply `dart format lib test`), `flutter analyze`, `flutter test`. Unit tests cover radius/species, blocking, local messaging, multiple pets and live opt-in. Widget test covers onboarding and profile navigation. Add integration_test coverage before release.

## Manual demo matrix (Android + iOS)
| Check | Expected |
|---|---|
| Empty onboarding | No transition |
| Enter name | Map shown, demo banner remains |
| Species / radius | List and map update consistently |
| Tap marker then profile | Selected pet summary matches |
| Connect twice | One pending request |
| Chat | Local text only, no transmission |
| Block | Pet disappears from map/chat list, messages and request cleared |
| Add multiple pets | Both appear; invalid age/name rejected |
| Switch ID/EN (sign-in button, Menu → Bahasa / Language) | Every label switches at once; choice kept after restart |
| Live with public mode | Disabled |
| Live with friends mode | Session expiry displayed; stop or invisible revokes |
| Restart | Local state resets |
| Services | Clearly marked inactive |

Test small screen, landscape, keyboard, text scaling, offline, screen readers and long user input. Check iOS/Android real device builds and store signing separately.

## Backend security gates (future, not passed)
Use two authenticated test accounts and one anonymous role. Verify no direct access to discovery/live/messages/connections; verify own pets CRUD and denial of other account changes; verify report insert cannot forge reporter; verify block policy cannot forge blocker. After implementing server endpoints, test both-way blocks, accepted-friend requirement, expired/revoked sessions, anti-triangulation, rate limits, authorization, deletion, backup/restore and incident response. Never deploy on demo QA alone.
