# HAAuthKit

Sign a user in to [Home Assistant](https://www.home-assistant.io/) and keep them signed in.

This is the login and token layer of the
[Home Assistant app for Apple platforms](https://github.com/home-assistant/iOS), as a Swift package
with no dependencies. It knows nothing about that app, so any project can add it as is.

- [Requirements](#requirements)
- [Adding it to a project](#adding-it-to-a-project)
- [What the app itself needs](#what-the-app-itself-needs)
- [Quick start](#quick-start)
- [Step by step](#step-by-step): [the client](#1-describe-your-app), [the login page](#2-show-the-login-page),
  [the tokens](#3-exchange-the-code-and-keep-the-tokens), [signed requests](#4-sign-requests),
  [logging in again](#5-when-the-user-has-to-log-in-again), [signing out](#6-signing-out)
- [Using it with HAKit](#using-it-with-hakit)
- [Showing the frontend in a web view](#showing-the-frontend-in-a-web-view)
- [Errors](#errors)
- [Client certificates (mTLS) and self-signed servers](#client-certificates-mtls-and-self-signed-servers)
- [Fitting it into an existing app](#fitting-it-into-an-existing-app)
- [API at a glance](#api-at-a-glance)
- [Example app](#example-app)
- [Tests](#tests)

## Requirements

| Product | What it gives you | Platforms |
|---------|-------------------|-----------|
| `HAAuthKit` | The login address, the token endpoint (exchange, refresh, revoke), token storage, and a token manager that hands out a valid access token | iOS 16, macOS 13, tvOS 16, watchOS 9, visionOS 1 |
| `HAAuthKitUI` | The login page in a web view, as a SwiftUI view | iOS, Mac Catalyst, macOS, visionOS (the platforms that have WebKit) |

Swift 5.9 or newer. Foundation, Security and CryptoKit only; `HAAuthKitUI` adds SwiftUI and
WebKit.

## Adding it to a project

**In Xcode:** File › Add Package Dependencies…, enter `https://github.com/bgoncal/HAAuthKit`, and add
the products your target needs.

**In a `Package.swift`:**

```swift
dependencies: [
    .package(url: "https://github.com/bgoncal/HAAuthKit.git", from: "0.3.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "HAAuthKit", package: "HAAuthKit"),
        .product(name: "HAAuthKitUI", package: "HAAuthKit"),
    ]),
]
```

A target without a user interface (a watch app, a widget, a command-line tool) needs only
`HAAuthKit`. `import HAAuthKitUI` brings `HAAuthKit` along, so a file that shows the login needs the
one import.

## What the app itself needs

Little, and for most servers nothing. Checked with a new Xcode project (default settings, Swift 5
and Swift 6 language modes) against a real Home Assistant:

- **No URL scheme to register** when the login runs in the web view: the web view sees the redirect
  itself. A custom scheme only has to be registered for a login in the system browser.
- **No web page to host** when the redirect URI is on the client ID's own host; see
  [Describe your app](#1-describe-your-app).
- **Plain `http` works for `localhost`, IP addresses and `.local` names** as it is, which is how most
  servers are reached at home. A plain `http` address of any other host name is refused by App
  Transport Security until the app's Info.plist allows it (`NSAppTransportSecurity`). The login
  page says so instead of staying blank, see `HALoginViewModel.loadFailure`.
- **On a device, the first request to a server on the local network makes iOS ask for Local Network
  access.** Give the prompt its explanation with `NSLocalNetworkUsageDescription`.
- **A sandboxed Mac app needs Outgoing Connections (Client)**, for the web view and the token
  requests alike.
- **The Keychain store needs no entitlement.** Sharing the login with an extension takes a Keychain
  access group, passed to `HAKeychainTokenStore(service:account:accessGroup:)`.

## Quick start

Everything an app needs, in one place: log in, keep the tokens in the Keychain, sign requests, and
show the login again when the session ends.

```swift
import HAAuthKit
import HAAuthKitUI
import SwiftUI

@MainActor
final class HomeAssistantSession: ObservableObject {
    static let client = HAAuthClient(
        clientID: "https://example.com/myapp",
        redirectURI: "https://example.com/myapp/auth-callback"
    )

    let serverURL: URL
    let tokens: HATokenManager
    @Published var needsLogin: Bool

    init(serverURL: URL) {
        self.serverURL = serverURL
        let store = HAKeychainTokenStore(service: "com.example.myapp", account: serverURL.absoluteString)
        self.tokens = HATokenManager(serverURL: serverURL, client: Self.client, store: store)
        self.needsLogin = store.read() == nil
        tokens.onReauthenticationRequired = { [weak self] _ in
            self?.needsLogin = true
        }
    }

    /// A login page to present. Make a new one for each login.
    func makeLogin() throws -> HALoginViewModel {
        try HALoginViewModel(request: HAAuthorizationRequest(serverURL: serverURL, client: Self.client))
    }

    /// Waits for the login page to hand back its code, and trades it for the session's tokens.
    func finish(_ login: HALoginViewModel) async throws {
        let result = try await login.result()
        let tokenInfo = try await HAAuthAPI(client: Self.client).token(
            authorizationCode: result.authorizationCode(),
            serverURL: login.request.serverURL
        )
        tokens.store(tokenInfo)
        needsLogin = false
    }

    /// A request to the server's API, signed with a token that is valid right now.
    func get(_ path: String) async throws -> Data {
        var request = URLRequest(url: serverURL.appendingPathComponent(path))
        let token = try await tokens.validToken().accessToken
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            tokens.handleAccessTokenRejected(token)
        }
        return data
    }

    func signOut() async {
        await tokens.revoke()
        needsLogin = true
    }
}

struct LoginScreen: View {
    let session: HomeAssistantSession
    /// From `session.makeLogin()`, kept by whoever presents this screen.
    let login: HALoginViewModel

    var body: some View {
        HALoginView(viewModel: login)
            .task {
                // A cancelled login throws `CancellationError`; there is nothing to do about it here.
                try? await session.finish(login)
            }
    }
}
```

The rest of this file explains each piece and what can be swapped.

## Step by step

### 1. Describe your app

Home Assistant follows [IndieAuth](https://developers.home-assistant.io/docs/auth_api/), so there is
nothing to register on the server. The client ID is an address that stands for your app, which the
login page shows to the user ("You're about to give https://example.com/myapp access…"), and the
redirect URI is where the login page sends the authorization code.

```swift
import HAAuthKit

let client = HAAuthClient(
    clientID: "https://example.com/myapp",
    redirectURI: "https://example.com/myapp/auth-callback"
)
```

Home Assistant accepts a redirect URI on the client ID's own host as it is, without looking at
either address. In a web view that is all it takes: the redirect is recognized before it is loaded,
so no page has to exist there, and nothing has to be registered in the app.

A custom URL scheme (`myapp://auth-callback`), which a login in the system browser needs to get back
to the app, is on another "host" than the client ID. Home Assistant then fetches the page at the
client ID and accepts the redirect URI only if that page advertises it, near the top, since it
reads only the first 10 KB:

```html
<link rel="redirect_uri" href="myapp://auth-callback">
```

The same client has to be used for the login page and for every token request that follows.

### 2. Show the login page

Home Assistant's login is a web page on purpose: it carries whatever the server is set up with
(several users, two-factor codes, trusted networks), which a native form could not follow.

```swift
import HAAuthKitUI

let request = try HAAuthorizationRequest(serverURL: serverURL, client: client)
let login = HALoginViewModel(request: request)
```

```swift
.sheet(item: $login) { login in     // @State var login: HALoginViewModel?
    HALoginView(viewModel: login)
}
```

`HALoginView` loads the page when it appears, covers it with a progress indicator while a page loads
and once the login finished, and counts being dismissed without an outcome as a cancellation. When
the page cannot be loaded (the server is unreachable, its certificate is not trusted, the address is
refused), it says why and offers to try again. One view model is one login attempt: make a new one
for the next.

- **Your own chrome around the page:** show `HALoginWebView(viewModel:)` instead and drive the view
  model yourself with `startIfNeeded()`, `refresh()` and `cancel()`. `isLoading`,
  `didCompleteLogin` and `loadError` (`loadFailure` as a value to switch over) are published for
  your own progress and error states.
- **A callback instead of `await`:** set `login.onCompletion`.
- **A custom user agent or content mode:** pass a `WKWebViewConfiguration` to the view model.
- **A self-signed certificate or a client certificate:** set `login.security` (see
  [Client certificates (mTLS) and self-signed servers](#client-certificates-mtls-and-self-signed-servers)).
- **No web view at all** (the system browser, or a platform without WebKit): load `request.url`, wait
  for an address `client.isCallback(_:)` recognizes, and read it with `HAAuthorizationCallback(url:)`.

### 3. Exchange the code and keep the tokens

```swift
let result = try await login.result()          // throws CancellationError when cancelled
let tokenInfo = try await HAAuthAPI(client: client).token(
    authorizationCode: result.authorizationCode(),
    serverURL: request.serverURL
)

let store = HAKeychainTokenStore(service: "com.example.myapp", account: request.serverURL.absoluteString)
let tokens = HATokenManager(serverURL: request.serverURL, client: client, store: store)
tokens.store(tokenInfo)
```

The authorization code is single use and short lived, so exchange it right away.

`result.resolvedServerURL` is the page the web view ended on. A server may redirect its login page to
another port or scheme, and that is then the address that actually reaches it.

Keep one `HATokenManager` per server for as long as the app runs, and build it the same way at
launch: with the same store it picks the session up where it was left.

### 4. Sign requests

Ask the manager for a token before every request instead of keeping one around:

```swift
var request = URLRequest(url: serverURL.appendingPathComponent("api/states"))
let token = try await tokens.validToken().accessToken
request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
```

`validToken()` returns the stored token while it has more than a minute left and refreshes it
otherwise. On top of that the manager takes care of what goes wrong in practice:

- **One refresh at a time.** Every caller that needs a refresh at the same moment shares one request.
- **A refused refresh token is never sent again.** Home Assistant logs every refused attempt as a
  failed login, notifies the user, and eventually bans the address. After a refusal (`400...403`)
  the manager fails with `HATokenError.reauthenticationRequired` without asking the server, until a
  login stores new tokens.
- **A rejected access token is not reused.** When a request comes back `401`, tell the manager, and
  the next `validToken()` refreshes:

  ```swift
  tokens.handleAccessTokenRejected(token)
  ```

- **Late answers are dropped.** A refresh that finishes after a new login replaced the session is not
  written over it, and does not ask for another login.

### 5. When the user has to log in again

```swift
tokens.onReauthenticationRequired = { reason in
    // On the main actor. Called once per dead session, however many requests ran into it.
    showLogin()
}
```

`reason` is `.refreshTokenRejected(HAAuthError)` when the server ended the session, or
`.missingRefreshToken` when there are no credentials to begin with. Every caller that was waiting for
a token gets `HATokenError.reauthenticationRequired`. After the new login, hand its tokens to the same
manager with `store(_:)`.

### 6. Signing out

```swift
await tokens.revoke()   // asks the server to end the session, then forgets the refresh token
```

If something else ended the session (the frontend's own log out, for instance), call
`handleTokenRevoked()` so the manager stops sending the tokens. Neither is followed by
`onReauthenticationRequired`: a deliberate log out needs no prompt.

## Using it with HAKit

[HAKit](https://github.com/home-assistant/HAKit) asks for a token through a closure, which is where
the manager goes:

```swift
let connection = HAKit.connection(configuration: .init(
    connectionInfo: { try? .init(url: serverURL) },
    fetchAuthToken: { completion in
        Task {
            do {
                completion(.success(try await tokens.validToken().accessToken))
            } catch {
                completion(.failure(error))
            }
        }
    }
))
```

## Showing the frontend in a web view

A web view that loads the frontend with `?external_auth=1` is asked for a token through the
`getExternalAuth` message, whose `force` field is set when the frontend's token was rejected. Answer
it with:

```swift
let payload = try await tokens.externalAuthPayload(forceRefresh: force)
// payload.dictionary is ["access_token": …, "expires_in": …]
```

When the frontend logs the user out itself (`revokeExternalAuth`), call `tokens.handleTokenRevoked()`.

## Errors

Functions throw what went wrong where it went wrong: `HAAuthError` from the token endpoint,
`HATokenError` from the token manager, `URLError` from the network, an error from WebKit for the
login page. To act on any of them, wrap what was caught in `HAAuthFailure`, which is one value to
switch over:

```swift
do {
    let token = try await tokens.validToken()
} catch {
    switch HAAuthFailure(error) {
    case .cancelled:
        break
    case .reauthenticationRequired:
        showLogin()
    case let .serverRefused(_, code, _) where code == .invalidGrant:
        showLogin()                         // the session was deleted on the server
    case .clientCertificateRequired:
        askForCertificate()                 // see the next section
    case let .serverCertificateUntrusted(trust):
        askWhetherToTrust(trust)            // see the next section
    case .serverUnreachable:
        retryLater()
    case let failure:
        show(failure.localizedDescription)
    }
}
```

| Failure | Meaning | What to do |
|---------|---------|------------|
| `.cancelled` | The user closed the login, or the task was cancelled | Nothing |
| `.invalidServerURL` | The address cannot be a Home Assistant server | Ask for the address again |
| `.invalidLoginResponse` | The login handed back control without a usable code | Start the login again |
| `.reauthenticationRequired` | The session is over and nothing was sent | Show the login |
| `.serverRefused(statusCode:code:description:)` | The token endpoint refused the request. `code` is an `HAOAuthErrorCode` (`.invalidGrant`, `.invalidRequest`, `.accessDenied`, `.unsupportedGrantType`, `.unknown`), or `nil` when what answered was not Home Assistant | Log in again when `requiresLogin` is true |
| `.unexpectedResponse(statusCode:)` | The answer is neither a token nor a refusal | Check that the address is a Home Assistant |
| `.serverUnreachable` | No network, unknown host, nothing listening, timeout | Retry |
| `.serverCertificateUntrusted(SecTrust?)` | The system does not trust the server's certificate | Ask the user, then add an `HAServerTrustException` |
| `.clientCertificateRequired` | The server asks for a client certificate and none was given | Ask the user for theirs |
| `.clientCertificateRejected` | The server did not accept the certificate presented | Ask for another certificate |
| `.clientCertificateUnreadable` | The PKCS#12 file could not be read: `.wrongPassword`, `.invalidData`, `.noIdentity` | Ask for the password or the file again |
| `.secureConnectionFailed` | The TLS connection could not be set up | Show it |
| `.insecureConnectionBlocked` | App Transport Security refused a plain `http` address | Use `https`, or add the exception to Info.plist |
| `.serverURLUnavailable` | The manager's `serverURL` closure returned `nil` | Retry when the server is reachable |
| `.unknown(Error)` | Anything else, kept as it came | Show it |

`failure.requiresLogin` says whether only a new login gets past it. `HATokenManager` already
decides that for its own refreshes and calls `onReauthenticationRequired`; the switch above is for
showing the right thing where the app caught the error. The login page reports the same way:
`HALoginViewModel.loadFailure` is an `HAAuthFailure`.

## Client certificates (mTLS) and self-signed servers

Some servers sit behind a proxy that only lets in clients presenting a certificate (mutual TLS), and
many use a certificate the system does not trust on its own. Both are settled in one value,
`HAConnectionSecurity`, handed to everything that connects.

```swift
var security = HAConnectionSecurity()

let login = HALoginViewModel(request: request)
login.security = security

let transport = HAURLSessionAuthTransport(security: security)
let api = HAAuthAPI(client: client, transport: transport)
let tokens = HATokenManager(serverURL: serverURL, client: client, store: store, transport: transport)
```

### The server asks for a client certificate

Neither the login page nor a token request goes on without one: the page stops with
`loadFailure == .clientCertificateRequired`, and a request throws an error that `HAAuthFailure` reads
the same way. `HALoginView` explains it, and takes the app's way forward as a button under the
explanation:

```swift
HALoginView(viewModel: login) { failure in
    if case .clientCertificateRequired = failure {
        Button("Choose Certificate…") { isChoosingCertificate = true }
    }
}
```

That is the moment to ask the user for the PKCS#12 file (`.p12`, `.pfx`) they were given, and its
password:

```swift
do {
    let certificate = try HAClientCertificate(pkcs12: fileData, password: password)
    security.clientCertificate = certificate
    certificateStore.save(certificate)      // HAKeychainClientCertificateStore, so it is asked once

    login.security = security
    login.refresh()
} catch HAClientCertificateError.wrongPassword {
    askForThePasswordAgain()
} catch {
    show(HAAuthFailure(error).localizedDescription)
}
```

On the next launch, read it back before connecting:

```swift
let certificateStore = HAKeychainClientCertificateStore(
    service: "com.example.myapp.certificates",
    account: serverURL.absoluteString
)
security.clientCertificate = certificateStore.read()
```

A file written by OpenSSL 3 has to be exported with its `-legacy` option to be readable on Apple
platforms; anything else that cannot be read is `HAClientCertificateError.invalidData`.

### The server's certificate is not trusted

The page stops with `.serverCertificateUntrusted(trust)`, and so does a token request. Show the user
whose certificate it is, and if they choose to trust it, remember that:

```swift
if case let .serverCertificateUntrusted(trust?) = login.loadFailure,
   let exception = HAServerTrustException(trust: trust) {
    security.serverTrustExceptions.append(exception)    // Codable, keep it with the server's settings
    login.security = security
    login.refresh()
}
```

The exception stands for that one certificate, so a different certificate at the same address is not
trusted by it.

### The app's own requests, and HAKit

Requests the app makes itself have to get through the same proxy. Answer its `URLSession`'s
challenges from the same value:

```swift
final class APISessionDelegate: NSObject, URLSessionDelegate {
    let security: HAConnectionSecurity

    init(security: HAConnectionSecurity) {
        self.security = security
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        security.answer(to: challenge)
    }
}
```

For [HAKit](https://github.com/home-assistant/HAKit), the identity goes into its connection info:
`HAConnectionInfo(url: serverURL, clientIdentity: { security.clientCertificate?.identity })`.

## Fitting it into an existing app

Every piece that touches the outside world can be replaced.

### Where tokens are stored

`HAKeychainTokenStore` and `HAInMemoryTokenStore` are included. To keep the tokens wherever the app
already does, conform to `HATokenStore`:

```swift
final class MyTokenStore: HATokenStore, @unchecked Sendable {
    private let lock = NSLock()

    func read() -> HATokenInfo? {
        lock.withLock { loadFromMyStorage() }
    }

    func update(_ body: (inout HATokenInfo?) -> Void) {
        lock.withLock {
            var token = loadFromMyStorage()
            body(&token)
            saveToMyStorage(token)
        }
    }
}
```

`update(_:)` has to be one atomic step, so that a refresh and a login finishing together cannot
overwrite each other. `HATokenInfo` is `Codable`. A Keychain store shared with an extension takes an
access group: `HAKeychainTokenStore(service:account:accessGroup:)`.

### How requests are sent

`HAURLSessionAuthTransport` is the default, and `HAURLSessionAuthTransport(security:)` is all an
app needs for client certificates and servers the user chose to trust (see
[above](#client-certificates-mtls-and-self-signed-servers)). An app that already has its own way of
deciding those can answer the challenges itself instead:

```swift
let transport = HAURLSessionAuthTransport { challenge in
    guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
          let trust = challenge.protectionSpace.serverTrust, isTrustedByTheUser(trust) else {
        return (.performDefaultHandling, nil)
    }
    return (.useCredential, URLCredential(trust: trust))
}
```

The login page meets the same server, so give it the same answer:

```swift
login.challengeHandler = { challenge in
    // the same decision as above
    (.performDefaultHandling, nil)
}
```

To route token requests through a networking stack the app already has, conform to `HAAuthTransport`.
Return whatever status the server answered, and throw only when no answer arrived:

```swift
struct MyTransport: HAAuthTransport {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, response)
    }
}
```

### Where the server is

An app that reaches its server at one address at home and another one away passes a closure, which
is asked before each request:

```swift
let tokens = HATokenManager(
    serverURL: { isAtHome() ? internalURL : externalURL },
    client: client,
    store: store
)
```

For full control, the manager takes the refresh itself:

```swift
let tokens = HATokenManager(
    store: store,
    refresh: { tokenInfo in try await api.refresh(tokenInfo, serverURL: currentServerURL()) },
    revoke: { tokenInfo in await api.revoke(refreshToken: tokenInfo.refreshToken, serverURL: currentServerURL()) }
)
```

Throw `HAAuthError` for the server's refusals from `refresh`, as `HAAuthAPI` does: that is how the
manager recognizes a dead session.

### What gets logged

Nothing, unless a logger is passed. Messages never contain a token.

```swift
let tokens = HATokenManager(
    serverURL: serverURL,
    client: client,
    store: store,
    logger: .unified(subsystem: "com.example.myapp")   // or HAAuthLogger { level, message in … }
)
```

### Two servers behind one address

A restored backup running next to the original, or a DNS name two homes share, makes two different
Home Assistant systems answer one address: one accepts the session and the other refuses it. Pass a
history for the manager to tell that apart from a session that simply ended:

```swift
let tokens = HATokenManager(
    serverURL: serverURL,
    client: client,
    store: store,
    history: HARefreshTokenHistory(defaults: .standard)
)

if tokens.isAnsweredByAnotherServer {
    // Explain it, rather than asking for a login that the other system would refuse again.
}
```

## API at a glance

| Type | Role |
|------|------|
| `HAAuthClient` | Your app's client ID and redirect URI; `isCallback(_:)` recognizes the login's answer |
| `HAAuthorizationRequest` | The login page address (`url`) for a server, and the base address to exchange the code at (`serverURL`) |
| `HAAuthorizationCallback` | Reads the authorization code (and `state`) out of the login's answer |
| `HAAuthAPI` | The token endpoint: `token(authorizationCode:serverURL:)`, `refresh(_:serverURL:)`, `revoke(refreshToken:serverURL:)` |
| `HATokenInfo` | Access token, refresh token and expiration; `Codable` |
| `HATokenManager` | `validToken()`, `refresh()`, `store(_:)`, `revoke()`, `handleAccessTokenRejected(_:)`, `handleTokenRevoked()`, `externalAuthPayload(forceRefresh:)`, `onReauthenticationRequired` |
| `HATokenStore` | Where tokens live; `HAKeychainTokenStore`, `HAInMemoryTokenStore` |
| `HAAuthTransport` | How token requests are sent; `HAURLSessionAuthTransport` |
| `HAAuthFailure` | Any error of a login or a session as one value to switch over; `requiresLogin` |
| `HAOAuthErrorCode` | The token endpoint's reason for a refusal |
| `HAConnectionSecurity` | The client certificate to present and the servers to trust; `answer(to:)` |
| `HAClientCertificate` | A client certificate read from a PKCS#12 file; `HAKeychainClientCertificateStore` keeps it |
| `HAServerTrustException` | The user's decision to trust one server's certificate |
| `HARefreshTokenHistory` | Detects two servers answering one address |
| `HAAuthLogger` | Where the package reports what it does |
| `HALoginViewModel` | Owns the login web view; `result()`, `onCompletion`, `loadFailure`, `security` (`HAAuthKitUI`) |
| `HALoginView`, `HALoginWebView` | The ready-made login screen, and the bare web view (`HAAuthKitUI`) |

Every public type and method carries a documentation comment, so Xcode's Quick Help has the details.

## Example app

[`Examples/HAAuthKitDemo`](Examples/HAAuthKitDemo) is a small SwiftUI app for iOS, macOS and
visionOS that uses everything above: it logs in, keeps the session in the Keychain, signs a request,
refreshes, signs out, and handles a server that needs to be trusted or asks for a client
certificate. Open `Examples/HAAuthKitDemo/HAAuthKitDemo.xcodeproj` (Xcode 27 or newer) and run the
`HAAuthKitDemo` scheme; it builds against this checkout of the package.

## Tests

```sh
swift test
```

The suite runs on macOS without a simulator. To run it on another platform:

```sh
xcodebuild test -scheme HAAuthKit-Package -destination 'platform=iOS Simulator,name=iPhone 17'
```

## License

[Apache 2.0](LICENSE.md), the same as the app it comes from.
