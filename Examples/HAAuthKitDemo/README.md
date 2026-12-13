# HAAuthKitDemo

A small app that signs in to Home Assistant with [HAAuthKit](../../README.md). It started as a new
Xcode project left on the template's settings, to check that a fresh app can use the package without
anything special, and it is kept here as an example of using it.

It needs Xcode 27 or newer, and runs on iOS 17, macOS 14 and visionOS 1 or later. It uses the
package from this checkout (a local package reference to `../..`), so it always builds against the
code next to it. In your own app, add the package by its address instead, as
[the package's README](../../README.md#adding-it-to-a-project) shows.

What it does: asks for a server address, shows Home Assistant's login page, keeps the session in the
Keychain, shows what the server says about itself (`GET /api/config`, signed with the access token),
refreshes the token on request, and signs out.

It also handles the two things a server may want before it shows its login page: a certificate the
system does not trust (the login page offers "Trust This Server") and a client certificate for mutual
TLS ("Choose Certificate…", then the file's password). Both are kept, so they are settled once.

| File | What is in it |
|------|---------------|
| `DemoSession.swift` | All of the logic: the client, the login, the token manager, one signed request |
| `ContentView.swift` | Switches between the two states and presents the login sheet |
| `ServerEntryView.swift` | The address field and the Log In button |
| `LoginSheet.swift` | `HALoginView` with a Cancel button, and what the demo offers for an untrusted server or a missing client certificate |
| `APISessionDelegate.swift` | Lets the demo's own request through with the same certificate and trust |
| `SignedInView.swift` | Server details and the session's controls |

Nothing was added to the project's settings for the package, apart from Outgoing Connections (Client)
for the sandboxed Mac build, and deployment targets lowered from the template's to the oldest
versions with `@Observable`. There is no URL scheme and no Info.plist entry: the demo's redirect URI
is on its client ID's host, which Home Assistant accepts as is and the login web view recognizes
without loading.

## Tests

Run from this folder. The unit tests need nothing, and run on the Mac too
(`-destination 'platform=macOS' -only-testing:HAAuthKitDemoTests`). The UI tests log in for real, so they need a Home Assistant started
from the Home Assistant app's E2E fixture (`.github/e2e/homeassistant` in home-assistant/iOS, user
`citest`):

```sh
xcodebuild test -project HAAuthKitDemo.xcodeproj -scheme HAAuthKitDemo \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

`TEST_RUNNER_DEMO_HOME_ASSISTANT_URL`, `…_USERNAME`, `…_PASSWORD` and `…_LOCATION_NAME` point them at
another instance (defaults: `http://localhost:8123`, `citest`, the fixture's password, and
`HAAuthKit Demo Fixture`).

The mutual TLS test is skipped unless it is told where the proxy is. With the proxy from
`.github/e2e/mtls` in home-assistant/iOS running in front of the instance, and its certificate
authority left untrusted on the simulator so that both prompts come up:

```sh
TEST_RUNNER_DEMO_MTLS_URL=https://localhost:8443 \
TEST_RUNNER_DEMO_CLIENT_CERTIFICATE_FILE=/tmp/mtls/client.p12 \
xcodebuild test -project HAAuthKitDemo.xcodeproj -scheme HAAuthKitDemo \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```
