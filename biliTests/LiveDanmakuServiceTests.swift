import XCTest

@testable import bili

final class LiveDanmakuServiceTests: XCTestCase {
    @MainActor func testRepeatedStopAndDeinitEmitOneStopEvent() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let api = BiliAPIClient(session: .shared,
            sessionStore: SessionStore(keychain: .inMemory(service: name)),
            libraryStore: LibraryStore(userDefaults: defaults), homeRecommendDiagnosticsStore: .shared)
        var stops = 0
        var service: LiveDanmakuService? = LiveDanmakuService(roomID: 1, api: api, onDiagnostics: { event in
            if case .stopped = event { stops += 1 }
        }, onItems: { _ in })
        weak let released = service
        service?.stop()
        service?.stop()
        service = nil
        XCTAssertNil(released)
        await Task { @MainActor in }.value
        XCTAssertEqual(stops, 1)
    }

    func testAuthenticationBodyMatchesTheLiveSocketProtocol() throws {
        let data = try LiveDanmakuService.authenticationBody(roomID: 123, uid: 456, token: "socket-token")
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["roomid", "uid", "protover", "platform", "type", "key"])
        XCTAssertEqual((body["roomid"] as? NSNumber)?.intValue, 123)
        XCTAssertEqual((body["uid"] as? NSNumber)?.intValue, 456)
        XCTAssertEqual((body["protover"] as? NSNumber)?.intValue, 3)
        XCTAssertEqual(body["platform"] as? String, "web")
        XCTAssertEqual((body["type"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual(body["key"] as? String, "socket-token")
    }
    func testEndpointDiagnosticsKeepTheLastFailureReason() {
        var snapshot = LiveDanmakuDiagnosticSnapshot(roomID: 1)
        snapshot.apply(.endpointAttempt(index: 1, total: 3, endpoint: "wss://chat.example.com:443/sub"))
        snapshot.apply(.endpointFailed(endpoint: "wss://chat.example.com:443/sub", error: "鉴权超时"))
        XCTAssertEqual(snapshot.endpointAttemptCount, 1)
        XCTAssertEqual(snapshot.endpointFailureCount, 1)
        XCTAssertEqual(snapshot.endpointSummary, "1 尝试 · 1 失败")
        XCTAssertEqual(snapshot.lastEndpointError, "chat.example.com：鉴权超时")
    }
    func testHistoryDiagnosticsDistinguishSuccessfulBackfillFromRealtimeDanmaku() {
        var snapshot = LiveDanmakuDiagnosticSnapshot(roomID: 1)
        snapshot.apply(.historyLoaded(count: 12))
        XCTAssertEqual(snapshot.historyMessageCount, 12)
        XCTAssertNil(snapshot.historyError)
        XCTAssertEqual(snapshot.historySummary, "12 条")
        XCTAssertEqual(snapshot.danmakuCommandCount, 0)
        XCTAssertEqual(snapshot.deliveredItemCount, 0)
    }
    func testRealtimeDanmakuPreservesSenderName() throws {
        let command = Data(
            #"{"cmd":"DANMU_MSG:4:0:2:2:2:0","info":[[0,0,1,16777215],"你好",[123,"弹幕用户"]]}"#.utf8)
        let item = try XCTUnwrap(
            LiveDanmakuService.parsedItems(from: command, roomID: 1, startDate: .distantPast).first)
        XCTAssertEqual(item.senderName, "弹幕用户")
        XCTAssertEqual(item.text, "你好")
    }
    func testLiveInteractionEventsKeepSenderSeparateFromBodyText() throws {
        let command = Data(
            #"{"cmd":"SEND_GIFT","data":{"uname":"送礼用户","giftName":"小花","action":"送出","num":2}}"#.utf8)
        let item = try XCTUnwrap(
            LiveDanmakuService.parsedItems(from: command, roomID: 1, startDate: .distantPast).first)
        XCTAssertEqual(item.senderName, "送礼用户")
        XCTAssertEqual(item.text, "送出 2 个 小花")
    }
    func testDanmuMsgDecodesColorsEmotesAndSenderFallbacks() throws {
        let stringEmotes = Data(
            #"""
            {
              "cmd": "DANMU_MSG",
              "info": [
                [0, 0, 1, 65416, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                  "{\"url\":\"//i0.hdslb.com/single.png\",\"width\":\"48\",\"height\":48}",
                  0,
                  "{\"extra\":\"{\\\"emots\\\":{\\\"[doge]\\\":\\\"{\\\\\\\"gif_url\\\\\\\":\\\\\\\"//i0.hdslb.com/doge.gif\\\\\\\",\\\\\\\"width\\\\\\\":32,\\\\\\\"height\\\\\\\":32}\\\"}}\"}"
                ],
                "hello [doge]",
                {"uinfo": {"base": {"name": "嵌套昵称"}}}
              ]
            }
            """#.utf8)
        let first = try XCTUnwrap(
            LiveDanmakuService.parsedItems(from: stringEmotes, roomID: 1, startDate: .distantPast).first)
        XCTAssertEqual(first.color, 65_416)
        XCTAssertEqual(first.senderName, "嵌套昵称")
        XCTAssertEqual(first.inlineEmotes["hello [doge]"]?.url, "https://i0.hdslb.com/single.png")
        XCTAssertEqual(first.inlineEmotes["hello [doge]"]?.width, 48)
        XCTAssertEqual(first.inlineEmotes["[doge]"]?.url, "https://i0.hdslb.com/doge.gif")
        XCTAssertEqual(first.inlineEmotes["[doge]"]?.height, 32)

        let objectEmotesWithDataSender = Data(
            #"""
            {
              "cmd": "DANMU_MSG",
              "info": [
                [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                  {"url_png": "//i0.hdslb.com/obj.png", "width": 20, "height": 20},
                  0,
                  {"emots": {"[赞]": {"url_webp": "//i0.hdslb.com/like.webp", "width": 24, "height": 24}}}
                ],
                "hi [赞]",
                [1, ""]
              ],
              "data": {"uname": "顶层发送者"}
            }
            """#.utf8)
        let second = try XCTUnwrap(
            LiveDanmakuService.parsedItems(from: objectEmotesWithDataSender, roomID: 1, startDate: .distantPast).first)
        XCTAssertEqual(second.color, 0xFF_FF_FF)
        XCTAssertEqual(second.senderName, "顶层发送者")
        XCTAssertEqual(second.inlineEmotes["hi [赞]"]?.url, "https://i0.hdslb.com/obj.png")
        XCTAssertEqual(second.inlineEmotes["[赞]"]?.url, "https://i0.hdslb.com/like.webp")
    }
    func testCommandArrayFrameSkipsUnknownAndDirtyEntries() {
        let frame = Data(
            #"""
            [
              {"cmd": "WATCHED_CHANGE", "data": {"num": 999}},
              123,
              {"cmd": "DANMU_MSG", "info": "bad"},
              {"cmd": "DANMU_MSG", "info": [[0,0,1,16777215], "有效弹幕", [1, "观众"]]},
              {"cmd": "NOTICE_MSG", "msg_common": "系统广播"}
            ]
            """#.utf8)
        let items = LiveDanmakuService.parsedItems(from: frame, roomID: 1, startDate: .distantPast)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].text, "有效弹幕")
        XCTAssertEqual(items[0].senderName, "观众")
        XCTAssertEqual(items[1].text, "系统广播")
        XCTAssertEqual(items[1].mode, 5)
    }
    func testAllSupportedLiveCommandPayloads() throws {
        let sc = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(
                    ##"{"cmd":"SUPER_CHAT_MESSAGE","data":{"message":"醒目留言","background_bottom_color":"#FF5500","user_info":{"uname":"SC用户"}}}"##
                        .utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(sc.text, "醒目留言")
        XCTAssertEqual(sc.color, 0xFF_55_00)
        XCTAssertEqual(sc.mode, 5)
        XCTAssertEqual(sc.senderName, "SC用户")

        let dmInteraction = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(
                    #"{"cmd":"DM_INTERACTION","data":{"data":{"uname":"互动者","msg":"互动者: 点赞了直播间"}}}"#.utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(dmInteraction.senderName, "互动者")
        XCTAssertEqual(dmInteraction.text, "点赞了直播间")

        let interactWord = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(#"{"cmd":"INTERACT_WORD","data":{"uname":"进场者","msg_type":2}}"#.utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(interactWord.senderName, "进场者")
        XCTAssertEqual(interactWord.text, "关注了直播间")

        let entryEffect = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(
                    #"{"cmd":"ENTRY_EFFECT","data":{"uname":"舰长A","copy_writing":"欢迎 <%user_name%> 舰长A 驾到"}}"#
                        .utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(entryEffect.senderName, "舰长A")
        XCTAssertEqual(entryEffect.text, "欢迎 舰长A 驾到")

        let comboSend = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(
                    #"{"cmd":"COMBO_SEND","data":{"uname":"老板","gift_name":"摩天大楼","combo_num":"3"}}"#.utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(comboSend.senderName, "老板")
        XCTAssertEqual(comboSend.text, "送出 3 个 摩天大楼")

        let guardBuy = try XCTUnwrap(
            LiveDanmakuService.parsedItems(
                from: Data(#"{"cmd":"GUARD_BUY","data":{"username":"新舰长","guard_level":3}}"#.utf8),
                roomID: 1, startDate: .distantPast
            ).first)
        XCTAssertEqual(guardBuy.senderName, "新舰长")
        XCTAssertEqual(guardBuy.text, "开通了舰长")
        XCTAssertEqual(guardBuy.mode, 5)
    }
    func testAuthenticationReplyAcceptsZeroAndRejectsNonZeroOrInvalidJSON() {
        let ok = LiveDanmakuService.encodePacketForTesting(operation: 8, body: Data(#"{"code":0}"#.utf8))
        let rejected = LiveDanmakuService.encodePacketForTesting(operation: 8, body: Data(#"{"code":-400}"#.utf8))
        let invalid = LiveDanmakuService.encodePacketForTesting(operation: 8, body: Data("not-json".utf8))
        XCTAssertEqual(LiveDanmakuService.authenticationReply(in: ok), .accepted)
        XCTAssertEqual(LiveDanmakuService.authenticationReply(in: rejected), .rejected(code: -400))
        XCTAssertEqual(LiveDanmakuService.authenticationReply(in: invalid), .rejected(code: -1))
    }
    func testHistoryMessageAcceptsAlternateNicknameFields() throws {
        let data = Data(#"{"text":"历史消息","uname":"历史用户","timeline":"12:00:00"}"#.utf8)
        let message = try JSONDecoder().decode(LiveDanmakuHistoryMessage.self, from: data)
        XCTAssertEqual(message.nickname, "历史用户")
    }
    func testBrowserCompatibleWebSocketRequestKeepsLiveClientHeaders() throws {
        let endpoint = try XCTUnwrap(URL(string: "wss://chat.example.com:443/sub"))
        let request = LiveDanmakuService.browserCompatibleWebSocketRequest(
            endpoint: endpoint,
            headers: [
                "User-Agent": "Bili Browser", "Referer": "https://live.bilibili.com/1",
                "Origin": "https://live.bilibili.com", "Cookie": "SESSDATA=test",
            ])
        XCTAssertEqual(request.url, endpoint)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Bili Browser")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://live.bilibili.com/1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://live.bilibili.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "SESSDATA=test")
    }
    func testRawWebSocketUpgradeRequestKeepsLiveClientHeaders() throws {
        let endpoint = try XCTUnwrap(URL(string: "wss://chat.example.com:443/sub?room=1"))
        let request = LiveDanmakuRawWebSocket.rawUpgradeRequest(
            endpoint: endpoint,
            headers: ["User-Agent": "Bili Browser", "Origin": "https://live.bilibili.com", "Cookie": "SESSDATA=test"],
            key: "dGhlIHNhbXBsZSBub25jZQ==")
        let requestText = try XCTUnwrap(String(data: request, encoding: .utf8))
        XCTAssertTrue(requestText.hasPrefix("GET /sub?room=1 HTTP/1.1\r\n"))
        XCTAssertTrue(requestText.contains("Host: chat.example.com\r\n"))
        XCTAssertTrue(requestText.contains("Upgrade: websocket\r\n"))
        XCTAssertTrue(requestText.contains("Connection: Upgrade\r\n"))
        XCTAssertTrue(requestText.contains("Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"))
        XCTAssertTrue(requestText.contains("Sec-WebSocket-Version: 13\r\n"))
        XCTAssertTrue(requestText.contains("User-Agent: Bili Browser\r\n"))
        XCTAssertTrue(requestText.contains("Origin: https://live.bilibili.com\r\n"))
        XCTAssertTrue(requestText.contains("Cookie: SESSDATA=test\r\n"))
        XCTAssertTrue(requestText.hasSuffix("\r\n\r\n"))
    }
    func testRawWebSocketHandshakeValidatesRFCExample() throws {
        let responseText =
            "HTTP/1.1 101 Switching Protocols\r\n" + "Upgrade: websocket\r\n" + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
        let response = Data(responseText.utf8)
        XCTAssertNoThrow(
            try LiveDanmakuRawWebSocket.validateHandshakeResponse(response, expectedKey: "dGhlIHNhbXBsZSBub25jZQ=="))
    }
    func testNormalizedMessageTextStripsHTMLTagsCollapsesWhitespaceAndPreservesUnclosedAngleBrackets() {
        XCTAssertEqual(LiveDanmakuService.normalizedMessageText("普通弹幕"), "普通弹幕")
        XCTAssertEqual(
            LiveDanmakuService.normalizedMessageText("  <em class=\"hot\">高能</em>\n\t预警   "), "高能 预警")
        XCTAssertEqual(LiveDanmakuService.normalizedMessageText("爱你 <3 呀"), "爱你 <3 呀")
        XCTAssertNil(LiveDanmakuService.normalizedMessageText("<span>  </span>"))
        XCTAssertEqual(LiveDanmakuService.sanitizeCommandIdentifier("DANMU_MSG:4:0:2:2:2:0"), "DANMU_MSG:4:0:2:2:2:0")
        XCTAssertEqual(LiveDanmakuService.sanitizeCommandIdentifier("CMD/测试"), "CMD---")
    }
}
