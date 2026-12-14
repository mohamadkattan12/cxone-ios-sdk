import XCTest
@testable import Cxone

@MainActor
final class BridgeTests: XCTestCase {
    private let base = URL(string: "https://widget.cxone.ai")!
    private var store: VisitorStore!
    private var bridge: Bridge!
    private var delivered: [String] = []

    override func setUp() async throws {
        store = VisitorStore(service: "ai.cxone.sdk.tests.\(UUID().uuidString)")
        bridge = Bridge(widgetBase: base, store: store)
        delivered = []
        bridge.deliver = { [unowned self] in self.delivered.append($0) }
    }

    override func tearDown() async throws {
        store.token = nil
    }

    /// A hostless SPM test bundle on the iOS simulator has no Keychain entitlement (-34018);
    /// `swift test` on macOS and the Example app exercise the real Keychain.
    private func requireKeychain() throws {
        store.token = "probe"
        try XCTSkipIf(store.token == nil, "Keychain unavailable in this test host")
    }

    private func fromWidget(_ body: Any) -> Bool {
        bridge.receive(body, scheme: "https", host: "widget.cxone.ai", port: 0)
    }

    func testSessionOverwritesStoredVisitorToken() throws {
        try requireKeychain()
        store.token = nil
        let initial = store.tokenOrCreate()
        XCTAssertEqual(store.token, initial)
        XCTAssertTrue(fromWidget(#"chatsdk:session:{"visitorToken":"server-minted"}"#))
        XCTAssertEqual(store.token, "server-minted")
        XCTAssertEqual(store.tokenOrCreate(), "server-minted")
    }

    func testRejectsMessagesFromOtherOrigins() throws {
        try requireKeychain()
        store.token = "mine"
        let session = #"chatsdk:session:{"visitorToken":"attacker"}"#
        XCTAssertFalse(bridge.receive(session, scheme: "https", host: "evil.example", port: 0))
        XCTAssertFalse(bridge.receive(session, scheme: "http", host: "widget.cxone.ai", port: 0))
        XCTAssertFalse(bridge.receive(session, scheme: "https", host: "widget.cxone.ai", port: 8443))
        XCTAssertFalse(bridge.receive(session, scheme: "https", host: "widget.cxone.ai.evil.example", port: 0))
        XCTAssertFalse(bridge.receive("chatsdk:ready", scheme: "https", host: "evil.example", port: 443))
        XCTAssertEqual(store.token, "mine")
        XCTAssertFalse(bridge.isReady)
        XCTAssertTrue(bridge.receive("chatsdk:ready", scheme: "https", host: "WIDGET.cxone.ai", port: 443))
    }

    func testRejectsNonStringAndUnknownBodies() {
        XCTAssertFalse(fromWidget(["type": "ready"]))
        XCTAssertFalse(fromWidget("ready"))
        XCTAssertFalse(fromWidget("chatsdk:nope"))
        XCTAssertFalse(fromWidget("chatsdk:unread-count:{bad json"))
    }

    func testUnreadListenerFires() {
        var counts: [Int] = []
        bridge.onUnreadChange = { counts.append($0) }
        XCTAssertTrue(fromWidget(#"chatsdk:unread-count:{"count":3}"#))
        XCTAssertTrue(fromWidget(#"chatsdk:unread-count:{"count":3}"#)) // unchanged: no second call
        XCTAssertTrue(fromWidget(#"chatsdk:unread-count:{"count":0}"#))
        XCTAssertEqual(counts, [3, 0])
        XCTAssertEqual(bridge.unreadCount, 0)
    }

    func testCloseCallsHandler() {
        var closed = false
        bridge.onClose = { closed = true }
        XCTAssertTrue(fromWidget("chatsdk:close"))
        XCTAssertTrue(closed)
    }

    func testQueuesUntilReadyThenSendsIdentityVisibilityQueue() {
        bridge.identify("chatsdk:identify:{}")
        bridge.setOpen(true)
        bridge.send("chatsdk:send-message:{\"text\":\"hi\"}")
        XCTAssertEqual(delivered, [])

        XCTAssertTrue(fromWidget("chatsdk:ready"))
        XCTAssertEqual(delivered, [
            "chatsdk:identify:{}",
            #"chatsdk:visibility:{"open":true}"#,
            #"chatsdk:send-message:{"text":"hi"}"#,
        ])

        // A reloaded frame (e.g. web content process killed) gets the identity again, not the old queue.
        delivered = []
        bridge.frameWillReload(clearUser: false)
        bridge.send("queued-after-reload")
        XCTAssertTrue(fromWidget("chatsdk:ready"))
        XCTAssertEqual(delivered, ["chatsdk:identify:{}", #"chatsdk:visibility:{"open":true}"#, "queued-after-reload"])
    }

    func testLogoutReloadForgetsIdentityQueueAndUnread() {
        var counts: [Int] = []
        bridge.onUnreadChange = { counts.append($0) }
        bridge.identify("chatsdk:identify:{}")
        XCTAssertTrue(fromWidget("chatsdk:ready"))
        XCTAssertTrue(fromWidget(#"chatsdk:unread-count:{"count":2}"#))
        bridge.frameWillReload(clearUser: true)
        bridge.send("pending-before-logout-reload")
        bridge.frameWillReload(clearUser: true)
        delivered = []
        XCTAssertTrue(fromWidget("chatsdk:ready"))
        XCTAssertEqual(delivered, [#"chatsdk:visibility:{"open":false}"#])
        XCTAssertEqual(counts, [2, 0])
    }

    func testBackgroundReportsHiddenWithoutChangingOpenState() {
        XCTAssertTrue(fromWidget("chatsdk:ready"))
        bridge.setOpen(true)
        bridge.reportVisibility(false)
        bridge.reportVisibility(bridge.isOpen)
        XCTAssertEqual(delivered.suffix(3), [
            #"chatsdk:visibility:{"open":true}"#,
            #"chatsdk:visibility:{"open":false}"#,
            #"chatsdk:visibility:{"open":true}"#,
        ])
    }

    func testPushTokenWaitsForSessionThenRegistersWithServerToken() throws {
        try requireKeychain()
        var calls: [[String]] = []
        bridge.onPushRegister = { calls.append([$0, $1]) }
        bridge.setPushToken("apns-1")
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(fromWidget(#"chatsdk:session:{"visitorToken":"server"}"#))
        XCTAssertEqual(calls, [["server", "apns-1"]])
        bridge.frameWillReload(clearUser: true)
        bridge.setPushToken("apns-1") // held until the reloaded frame's session
        XCTAssertEqual(calls.count, 1)
        XCTAssertTrue(fromWidget(#"chatsdk:session:{"visitorToken":"v2"}"#))
        XCTAssertEqual(calls.last, ["v2", "apns-1"])
    }

    func testFrameURL() {
        let url = Bridge.frameURL(widgetBase: base, widgetToken: "a+b/c=", visitorToken: "vt-1",
                                  apiBase: URL(string: "https://api.cxone.ai")!, language: "ar",
                                  hostOrigin: "https://shop.example.com")
        XCTAssertEqual(url.absoluteString,
                       "https://widget.cxone.ai/frame/index.html?token=a%2Bb%2Fc%3D&vt=vt-1"
                       + "&api=https%3A%2F%2Fapi.cxone.ai&hl=ar&ho=https%3A%2F%2Fshop.example.com")
        let noOrigin = Bridge.frameURL(widgetBase: base, widgetToken: "t", visitorToken: "v",
                                       apiBase: URL(string: "https://api.cxone.ai")!, language: "en", hostOrigin: nil)
        XCTAssertFalse(noOrigin.absoluteString.contains("ho="))
    }
}

final class WireMessageTests: XCTestCase {
    func testHostilePayloadRoundTripsIntact() throws {
        let nasty = #"He said "hi" \ back\slash '); alert(1); //</script><script>x()</script> مرحبا يا هلا 👋"# + "\n\u{2028}"
        let message = try XCTUnwrap(WireMessage.encode("identify", ["userId": nasty, "name": nasty, "n": 1]))
        let parsed = try XCTUnwrap(WireMessage.parse(message))
        XCTAssertEqual(parsed.type, "identify")
        XCTAssertEqual(parsed.payload["userId"] as? String, nasty)
        XCTAssertEqual(parsed.payload["name"] as? String, nasty)
        XCTAssertEqual(parsed.payload["n"] as? Int, 1)
    }

    func testEncodeWithoutPayloadAndInvalidPayload() {
        XCTAssertEqual(WireMessage.encode("ready"), "chatsdk:ready")
        XCTAssertNil(WireMessage.encode("set-attributes", ["when": Date()]))
    }

    func testParsesEveryInboundType() {
        XCTAssertEqual(InboundMessage("chatsdk:ready"), .ready)
        XCTAssertEqual(InboundMessage(##"chatsdk:config:{"primaryColor":"#c4703c","greeting":"أهلاً"}"##),
                       .config(primaryColor: "#c4703c", greeting: "أهلاً"))
        XCTAssertEqual(InboundMessage(##"chatsdk:config:{"primaryColor":"#000"}"##), .config(primaryColor: "#000", greeting: nil))
        XCTAssertEqual(InboundMessage(#"chatsdk:session:{"visitorToken":"abc"}"#), .session(visitorToken: "abc"))
        XCTAssertEqual(InboundMessage(#"chatsdk:unread-count:{"count":4}"#), .unreadCount(4))
        XCTAssertEqual(InboundMessage("chatsdk:close"), .close)
    }

    func testRejectsMalformedInbound() {
        XCTAssertNil(InboundMessage("ready"))
        XCTAssertNil(InboundMessage("chatsdk:unknown"))
        XCTAssertNil(InboundMessage(#"chatsdk:session:{"visitorToken":""}"#))
        XCTAssertNil(InboundMessage(#"chatsdk:session:{}"#))
        XCTAssertNil(InboundMessage(#"chatsdk:unread-count:{"count":"4"}"#))
        XCTAssertNil(InboundMessage("chatsdk:config:not-json"))
        XCTAssertNil(InboundMessage(#"chatsdk:config:["array"]"#))
    }
}
