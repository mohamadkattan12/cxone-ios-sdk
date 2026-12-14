# CXONE iOS SDK

Embeds the CXONE live chat in a native iOS app. The chat itself is the CXONE web widget,
loaded in one `WKWebView`; the SDK adds a native bridge, a persistent visitor identity,
unread counts and notification handling.

- iOS 15+, Swift 5.9+, no third-party dependencies.
- English and Arabic (RTL) native strings. List `ar` in your app's `CFBundleLocalizations`
  so iOS picks the Arabic strings; the chat language follows your app's language.

## Install

Swift Package Manager: in Xcode choose `File > Add Package Dependencies…`, enter
`https://github.com/mohamadkattan12/cxone-ios-sdk`, and add the `Cxone` library. In a `Package.swift`:

```swift
.package(url: "https://github.com/mohamadkattan12/cxone-ios-sdk", from: "0.1.0")
```

## Configure

Call once at launch, for example in `App.init` or `application(_:didFinishLaunchingWithOptions:)`:

```swift
import Cxone

Cxone.configure(widgetToken: "YOUR_WIDGET_TOKEN")
```

The widget token is in CXONE under Settings → Channels → Live chat, in the widget's embed snippet. It is public (it also ships in
your website's embed snippet); it is not a secret.

The SDK starts loading the chat immediately and keeps it alive while the app is in the foreground,
so the unread count is live even when the chat is closed.

### `hostOrigin`

If the widget lists **allowed origins**, the CXONE API rejects visitors whose origin is not in the
list. An app has no web origin, so pass one of the listed `https` origins:

```swift
Cxone.configure(widgetToken: "YOUR_WIDGET_TOKEN", hostOrigin: "https://example.com")
```

Without allowed origins, leave it out.

Debug builds only: `Cxone.configure(widgetToken:hostOrigin:widgetBaseURL:apiBaseURL:)` points the
SDK at another widget/API deployment (for example a local widget). Release builds always use
`https://widget.cxone.ai` and `https://api.cxone.ai`.

## Show the chat

```swift
// UIKit
Cxone.presentChat(from: viewController)

// SwiftUI
.fullScreenCover(isPresented: $showChat) {
    ChatView { showChat = false }
}
```

`ChatViewController` can also be pushed or embedded; set `onClose` to handle the chat's close button
(the default dismisses it). The chat has its own header and close button; the SDK shows a native
spinner, error message, retry and close button only until the chat has loaded.

## Identify signed-in users

Anonymous visitors work with no extra code, but their history lives on this device only and ends
after 24 hours without activity. To give a signed-in user the same conversation on every device,
identify them with a **signed** user id:

```swift
Cxone.identify(userId: user.id, identityHash: hashFromYourServer,
               name: user.name, email: user.email, phone: user.phone)
```

`identityHash` is the hex HMAC-SHA256 of `userId`, keyed with the widget's **identity secret**
(CXONE widget settings, shown once when you rotate it). Compute it on your server and send it to
the app with the signed-in user; never put the secret in the app. The chat forwards `userId` only
together with `identityHash`. The SDK re-sends the identity whenever the chat reloads.

Node.js:

```js
const crypto = require('crypto');
const identityHash = crypto.createHmac('sha256', process.env.CXONE_IDENTITY_SECRET)
  .update(String(user.id)).digest('hex');
```

PHP:

```php
$identityHash = hash_hmac('sha256', (string) $user->id, getenv('CXONE_IDENTITY_SECRET'));
```

Python:

```python
import hashlib, hmac, os
identity_hash = hmac.new(os.environ["CXONE_IDENTITY_SECRET"].encode(),
                         str(user.id).encode(), hashlib.sha256).hexdigest()
```

## Attributes and messages

```swift
Cxone.setAttributes(["plan": "gold", "orders": 12])   // JSON values only
Cxone.sendMessage("I need help with order 1042")       // sent as the visitor
```

Calls made before the chat finishes loading are queued and sent once it is ready.

## Unread count

```swift
Cxone.unreadCount                                   // current value
Cxone.onUnreadCountChange = { count in badge = count }
NotificationCenter.default.addObserver(forName: Cxone.unreadCountDidChangeNotification,
                                       object: nil, queue: .main) { note in
    let count = note.userInfo?["count"] as? Int ?? 0
}
```

The count is live while the app is in the foreground. When the app goes to the background the SDK
tells CXONE the chat is hidden, so replies are notified instead (below).

## Notifications

**Sent by CXONE.** Add your APNs key (.p8, Key ID, Team ID, bundle ID) in CXONE (Settings > Live
chat > your widget > Install > Mobile push notifications), then register the device token:

```swift
func application(_ application: UIApplication,
                 didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    Cxone.registerPushToken(deviceToken)
}
```

CXONE pushes agent replies to signed-in users (`identify` with a signed `userId`) whose chat is
not open, with a `cxone` object in the payload, so the tap handling below works unchanged.
`Cxone.logout()` stops pushes for that user on the device.

**Or through your server:** CXONE calls **your server** with the outbound webhook
event `webchat.agent_reply` (CXONE Settings → Webhooks) for identified users of native apps whose
chat is not open. Your server sends the push with your own APNs key. Include a `cxone` object in
the push payload, for example:

```json
{ "aps": { "alert": { "title": "New reply", "body": "Support replied" } },
  "cxone": { "conversationId": "<conversationId from the webhook>" } }
```

When the user taps it, pass the payload to the SDK:

```swift
func userNotificationCenter(_ center: UNUserNotificationCenter,
                            didReceive response: UNNotificationResponse) async {
    let userInfo = response.notification.request.content.userInfo
    if await Cxone.handleNotification(userInfo) { return }
    // not a CXONE notification: handle it yourself
}
```

`handleNotification` returns `true` and opens the chat when the payload has a `cxone` key (and the
SDK is configured). The chat resumes the identified user's latest conversation; `conversationId` is
for your own routing.

## Log out

```swift
Cxone.logout()
```

Call it when the user signs out. It deletes the visitor token from the Keychain, forgets the
identity, and reloads the chat as a fresh anonymous visitor, so the next user of the device does not
see the previous user's conversation.

## Privacy and security

- The SDK stores one value: a random visitor token, in the Keychain
  (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synced to another device).
  CXONE may replace it with a token it issues; the SDK then stores that one.
- The chat's own web data lives in the app's default `WKWebsiteDataStore`.
- The bridge accepts messages only from the widget origin, and every link to another site opens in
  the system browser, never inside the chat view.
- Values you pass (`identify`, `setAttributes`, `sendMessage`) reach the chat as data, never as script.
- No advertising identifiers or analytics. Declare in your privacy label the data you pass for
  customer support (name, email, phone, user id, messages).

## Develop

```sh
swift test                                         # bridge logic on macOS
cd Example
cp CxoneExample/Config.example.json CxoneExample/Config.local.json   # gitignored; add your token
xcodegen generate
xcodebuild test -project CxoneExample.xcodeproj -scheme CxoneExample \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'          # same tests hosted in the app (real Keychain)
```

The example app also reads `CXONE_WIDGET_TOKEN` and `CXONE_HOST_ORIGIN` from the launch environment,
and, for smoke tests, `CXONE_OPEN_CHAT=1` and `CXONE_SEND_MESSAGE=<text>`. Debug builds log bridge
traffic (message types only) under the `ai.cxone.sdk` subsystem.
