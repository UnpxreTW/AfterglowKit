//
//  AfterglowKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import AfterglowKit
import Foundation
import PTTBig5Codec
import PTTConnection
import PTTSession
import PTTTerminal
import Testing

// MARK: - DiagnosticLogTests

private final class DiagnosticLogTests {

	/// 讀登入前畫面的擷取檔。
	private static func capture(_ name: String) throws -> [UInt8] {
		let tests: URL = .init(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
		return try Array(Data(contentsOf: tests.appending(path: "PTTBig5CodecTests/Captures/\(name).bin")))
	}

	/// 照站方 SSH 前端的上限切段送出，送完就斷線。
	private static func transport(sending bytes: [UInt8]) -> FakeTransport {
		let transport: FakeTransport = .init()
		for start in stride(from: 0, to: bytes.count, by: 1024) {
			transport.emit(Array(bytes[start ..< min(start + 1024, bytes.count)]))
		}
		transport.endStream()
		return transport
	}

	/// 讀完整條連線解碼後的輸出。
	private static func decodedOutput(of transport: any PTTTransport, log: LogCollector? = nil) async throws -> [UInt8] {
		var destination: (@Sendable (String) -> Void)?
		if let log { destination = { log.append($0) } }
		let engine: PTTEngine = .init(
			deviceIdentifier: "test",
			connections: .init(connector: FixedConnector(transport: transport)),
			diagnosticLog: destination
		)
		try await engine.connect()
		var output: [UInt8] = []
		for await chunk in engine.decoded {
			output += chunk
		}
		return output
	}

	/// 連線結束時留在畫面上的內容。
	private static func finalScreen(of transport: any PTTTransport) async throws -> PTTScreen {
		let engine: PTTEngine = .init(
			deviceIdentifier: "test",
			connections: .init(connector: FixedConnector(transport: transport)),
			tracksScreen: true
		)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		let never: PTTScreenTarget = .init(name: "不會出現", patterns: ["\u{0}"], outcome: .arrived)
		await #expect(throws: PTTSessionError.screenStreamEnded) {
			try await session.waitFor([never], timeout: .seconds(30))
		}
		return try #require(await session.currentScreen)
	}

	/// 登入前的畫面記成 log 再重播，解碼後的輸出與畫面都和直接餵原始資料相同。
	@Test(.timeLimit(.minutes(1)), arguments: ["cap-bbs", "cap-bbs-none"])
	private func `replayed log matches the raw capture`(name: String) async throws {
		let capture: [UInt8] = try Self.capture(name)
		let log: LogCollector = .init()
		let original: [UInt8] = try await Self.decodedOutput(of: Self.transport(sending: capture), log: log)
		let replayed: [UInt8] = try await Self.decodedOutput(of: ReplayTransport(log: log.lines.joined(separator: "\n")))
		#expect(!original.isEmpty)
		#expect(replayed == original)

		let entries: [DiagnosticLogEntry] = try log.entries
		let events: [DiagnosticLogEntry.Event] = entries.map(\.event)
		#expect(events == [.connected] + Array(repeating: .received, count: 5) + [.screen, .disconnected])
		let recorded: [UInt8] = entries.compactMap(\.wireBytes).flatMap { Array($0) }
		#expect(recorded == capture)
		#expect(entries.compactMap(\.text).joined().contains("請輸入代號，或以 guest 參觀"))
		#expect(entries.compactMap(\.screen) == ["登入提示"])
		#expect(entries.last?.reason == "remote")
		let times: [Double] = entries.map(\.elapsed)
		#expect(times == times.sorted())

		let screen: PTTScreen = try await Self.finalScreen(of: Self.transport(sending: capture))
		let replayedScreen: PTTScreen = try await Self.finalScreen(
			of: ReplayTransport(log: log.lines.joined(separator: "\n"))
		)
		#expect(PTTScreenText.flattened(screen).contains("請輸入代號"))
		#expect(replayedScreen == screen)
	}

	/// 走完整的登入流程：站方回顯帳號、主功能表顯示帳號，帳號與密碼都不出現在 log 的任何形式裡；
	/// 之後不含帳號的畫面照記。
	@Test(.timeLimit(.minutes(1)))
	private func `credentials never reach the log`() async throws {
		let response: [UInt8] = try UAO.encode("請輸入代號: SomeUser\r\n請輸入您的密碼: hunter42\r\n") + LogFixture.mainMenu()
		let transport: FakeTransport = .init(response: response)
		let log: LogCollector = .init()
		let engine: PTTEngine = .init(
			deviceIdentifier: "test",
			connections: .init(connector: FakeConnector(transport: transport)),
			tracksScreen: true,
			diagnosticLog: log.append
		)
		try await engine.connect()
		let session: PTTSession = try #require(await engine.session)
		try await session.logIn(userIdentifier: "SomeUser", password: "hunter42")
		try await session.send([.arrowLeft], awaiting: [PTTTargetTable.mainMenu], timeout: .seconds(30))
		let page: [UInt8] = try Array("\u{1B}[H\u{1B}[2J".utf8) + UAO.encode("第二頁")
		transport.emit(page)
		try await session.waitFor([.init(name: "第二頁", patterns: ["第二頁"], outcome: .arrived)], timeout: .seconds(30))
		await engine.close()

		#expect(transport.sentPayloads.first == Array("SomeUser\rhunter42\r\u{0C}".utf8))
		#expect(log.leaks(of: "SomeUser").isEmpty)
		#expect(log.leaks(of: "hunter42").isEmpty)
		let entries: [DiagnosticLogEntry] = try log.entries
		let events: [DiagnosticLogEntry.Event] = entries.map(\.event)
		#expect(events == [.connected, .sent, .withheld, .screen, .sent, .withheld, .received, .disconnected])
		#expect(entries.compactMap(\.keys) == [[.loginInput], [.arrow, .control]])
		#expect(entries.compactMap(\.screen) == ["主功能表"])
		#expect(entries.compactMap(\.text) == ["第二頁"])
		#expect(entries.compactMap(\.wireBytes) == [Data(page)])
		#expect(entries.last?.reason == "local")
	}

	/// 關閉途中還收到的資料照樣記下，而且排在連線結束之前。
	@Test(.timeLimit(.minutes(1)))
	private func `data arriving while closing is logged before the end`() async throws {
		let transport: FakeTransport = .init(holdsClose: true)
		let log: LogCollector = .init()
		let connector: LoggingTransportConnector = .init(
			base: FixedConnector(transport: transport),
			destination: log.append
		)
		let connected: any PTTTransport = try await connector.connect(to: .bbs)
		let closing: Task<Void, Never> = .init { await connected.close() }
		await transport.closeStarted.wait()
		transport.emit(Array("BYE".utf8))
		transport.closeAllowed.open()
		await closing.value
		let entries: [DiagnosticLogEntry] = try log.entries
		let events: [DiagnosticLogEntry.Event] = entries.map(\.event)
		#expect(events == [.connected, .received, .disconnected])
		#expect(entries.last?.reason == "local")
	}

	/// 連不上與讀取中斷都記下錯誤；再試一次時各自成一段。
	@Test(.timeLimit(.minutes(1)))
	private func `errors are logged`() async throws {
		let transport: FakeTransport = .init()
		let log: LogCollector = .init()
		let connector: LoggingTransportConnector = .init(
			base: FakeConnector(transport: transport, failures: 1),
			destination: log.append
		)
		await #expect(throws: FakeConnector.ConnectFailed.self) { try await connector.connect(to: .bbs) }
		let connected: any PTTTransport = try await connector.connect(to: .bbs)
		transport.endStream(throwing: FakeConnector.ConnectFailed())
		await #expect(throws: FakeConnector.ConnectFailed.self) {
			for try await _ in connected.inbound {}
		}
		let entries: [DiagnosticLogEntry] = try log.entries
		#expect(entries.map(\.event) == [.failed, .connected, .failed, .disconnected])
		#expect(entries.map(\.reason) == ["ConnectFailed()", nil, "ConnectFailed()", "failure"])
	}

}
