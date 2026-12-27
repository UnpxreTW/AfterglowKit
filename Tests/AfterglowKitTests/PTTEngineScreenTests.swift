//
//  AfterglowKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import AfterglowKit
import PTTConnection
import PTTSession
import PTTTerminal
import Testing

// MARK: - PTTEngineScreenTests

private final class PTTEngineScreenTests {

	/// 建立會維護畫面、接上指定假傳輸的引擎。
	private static func makeEngine(transport: FakeTransport) -> PTTEngine {
		.init(
			deviceIdentifier: "test",
			connections: .init(connector: FakeConnector(transport: transport)),
			tracksScreen: true
		)
	}

	/// 出現指定文字就算到了的目標畫面。
	private static func target(_ text: String) -> PTTScreenTarget {
		.init(name: text, patterns: [text], outcome: .arrived)
	}

	/// 站方送的 Big5 位元組經轉碼畫成 Session 讀得到的畫面，跨段的字也完整。
	@Test(.timeLimit(.minutes(1)))
	private func `session reads the decoded screen`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit([0xB3, 0x5C, 0xA5])
		transport.emit([0x5C, 0xBB, 0x5C])
		try await session.waitFor([Self.target("許功蓋")], timeout: .seconds(30))
		let screen: PTTScreen = try #require(await session.currentScreen)
		#expect(PTTScreenText.lines(of: screen).first == "許功蓋")
		await engine.close()
	}

	/// Session 的按鍵經引擎轉碼送給站方，站方的回應再變成 Session 等的畫面。
	@Test(.timeLimit(.minutes(1)))
	private func `session keys are encoded and answered`() async throws {
		let transport: FakeTransport = .init(response: Array("OK".utf8))
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		try await session.send([.text("許"), .enter], awaiting: [Self.target("OK")], timeout: .seconds(30))
		#expect(transport.sentPayloads == [[0xB3, 0x5C, 0x0D, 0x0C]])
		await engine.close()
	}

	/// 送鍵前就在的畫面不算回應；站方只回了不影響畫面的文字屬性時，也不算有新畫面。
	@Test(.timeLimit(.minutes(1)))
	private func `screen from before a send is not an answer`() async throws {
		let transport: FakeTransport = .init(response: Array("\u{1B}[1m".utf8))
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(Array("MENU".utf8))
		while await session.currentScreen == nil {
			try await Task.sleep(for: .milliseconds(5))
		}
		await #expect(throws: PTTSessionError.timedOut) {
			try await session.send([.enter], awaiting: [Self.target("MENU")], timeout: .milliseconds(500))
		}
		await engine.close()
	}

	/// 框住的更新分段到時，整框畫完才算回應：途中的畫面有新頁的開頭與舊頁的結尾，不能交出去。
	/// 結尾標記被切成兩段、最後一段不更新畫面時，也照樣交出。
	@Test(.timeLimit(.minutes(1)))
	private func `framed redraw is answered only when complete`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(Array("OLD\r\nFOOTER 1".utf8))
		try await session.waitFor([Self.target("FOOTER 1")], timeout: .seconds(30))
		let footer: PTTScreenTarget = Self.target("FOOTER")
		let answer: Task<[String], any Error> = .init {
			try await session.send([.pageForward], awaiting: [footer], timeout: .seconds(30))
			let screen: PTTScreen = try #require(await session.currentScreen)
			return Array(PTTScreenText.lines(of: screen).prefix(2))
		}
		await transport.sendStarted.wait()
		for piece in ["\u{1B}[?2026h\u{1B}[HNEW", "\r\nFOOTER 2\u{1B}[?20", "26l"] {
			transport.emit(Array(piece.utf8))
			// 每段之間留時間給 Session 看畫面：途中交出的快照會在這裡被當成回應。
			try await Task.sleep(for: .milliseconds(200))
		}
		#expect(try await answer.value == ["NEW", "FOOTER 2"])
		await engine.close()
	}

	/// 整頁重繪後內容與原本相同，仍算站方的回應；讀到最後一頁就是靠這樣認出來的。
	@Test(.timeLimit(.minutes(1)))
	private func `identical framed redraw is still an answer`() async throws {
		let page: [UInt8] = Array("\u{1B}[?2026h\u{1B}[H\u{1B}[2JLAST\u{1B}[?2026l".utf8)
		let transport: FakeTransport = .init(response: page)
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(page)
		try await session.waitFor([Self.target("LAST")], timeout: .seconds(30))
		try await session.send([.pageForward], awaiting: [Self.target("LAST")], timeout: .seconds(30))
		await engine.close()
	}

	/// 一框畫到一半就斷線時，半張畫面不交出去，留著的是上一張完整的畫面；
	/// 兩框的交界落在同一段裡時，前一框照樣交出。
	@Test(.timeLimit(.minutes(1)))
	private func `unfinished frame is dropped on disconnect`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(Array("\u{1B}[?2026h\u{1B}[HWHOLE\u{1B}[?2026l\u{1B}[?2026h\u{1B}[HHALF".utf8))
		try await session.waitFor([Self.target("WHOLE")], timeout: .seconds(30))
		transport.endStream()
		await #expect(throws: PTTSessionError.screenStreamEnded) {
			try await session.waitFor([Self.target("HALF")], timeout: .seconds(30))
		}
		let screen: PTTScreen = try #require(await session.currentScreen)
		#expect(PTTScreenText.lines(of: screen).first == "WHOLE")
	}

	/// 沒有框住的更新與下一框的開頭落在同一段裡時，不會被那一框扣住。
	@Test(.timeLimit(.minutes(1)))
	private func `unframed update before a frame is kept`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(Array("BYE\u{1B}[?2026h\u{1B}[HHALF".utf8))
		transport.endStream()
		try await session.waitFor([Self.target("BYE")], timeout: .seconds(30))
		let screen: PTTScreen = try #require(await session.currentScreen)
		#expect(PTTScreenText.lines(of: screen).first == "BYE")
	}

	/// 標記不會餵給終端機：框內詢問同步輸出的狀態，終端機回答的是關閉（`2`）。
	@Test(.timeLimit(.minutes(1)))
	private func `frame markers are kept from the terminal`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		transport.emit(Array("\u{1B}[?2026h\u{1B}[?2026$p".utf8))
		await transport.sendStarted.wait()
		#expect(transport.sentPayloads == [Array("\u{1B}[?2026;2$y".utf8)])
		await engine.close()
	}

	/// 站方查詢游標位置時，由引擎的終端機回覆。
	@Test(.timeLimit(.minutes(1)))
	private func `terminal query is answered`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		transport.emit(Array("\u{1B}[6n".utf8))
		await transport.sendStarted.wait()
		#expect(transport.sentPayloads == [Array("\u{1B}[1;1R".utf8)])
		await engine.close()
	}

	/// 斷線前最後一張畫面照樣讀得到；之後再等畫面會得知流已結束，送鍵則回報引擎已結束。
	/// 畫進畫面的內容不會另外留在 `decoded`。
	@Test(.timeLimit(.minutes(1)))
	private func `disconnect keeps the last screen and ends waiting`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		transport.emit(Array("BYE".utf8))
		transport.endStream()
		try await session.waitFor([Self.target("BYE")], timeout: .seconds(30))
		await #expect(throws: PTTSessionError.screenStreamEnded) {
			try await session.waitFor([Self.target("MENU")], timeout: .seconds(30))
		}
		await #expect(throws: PTTEngineError.closed) {
			try await session.send([.enter], awaiting: [Self.target("MENU")], timeout: .seconds(30))
		}
		for await chunk in engine.decoded {
			Issue.record("decoded 不該有內容：\(chunk)")
		}
	}

	/// 主動關閉引擎時，還在等畫面的操作立刻結束，不必等到逾時。
	@Test(.timeLimit(.minutes(1)))
	private func `close ends a waiting session operation`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		let menu: PTTScreenTarget = Self.target("MENU")
		let waiting: Task<Void, any Error> = .init {
			_ = try await session.waitFor([menu], timeout: .seconds(30))
		}
		await engine.close()
		await #expect(throws: PTTSessionError.screenStreamEnded) { try await waiting.value }
	}

	/// 沒有要求維護畫面時不建 Session，站方的查詢也不代為回覆。
	@Test(.timeLimit(.minutes(1)))
	private func `screen is not tracked by default`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = .init(
			deviceIdentifier: "test",
			connections: .init(connector: FakeConnector(transport: transport))
		)
		try await engine.connect()
		#expect(await engine.session == nil)
		transport.emit(Array("\u{1B}[6n".utf8))
		var iterator: AsyncStream<[UInt8]>.Iterator = engine.decoded.makeAsyncIterator()
		let query: [UInt8]? = await iterator.next()
		#expect(query == Array("\u{1B}[6n".utf8))
		// 連線還在時留一段時間，讓不該有的回覆來得及送出。
		try await Task.sleep(for: .milliseconds(200))
		#expect(transport.sentPayloads.isEmpty)
		await engine.close()
	}
}
