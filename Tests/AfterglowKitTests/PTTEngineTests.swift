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
import Synchronization
import Testing

// MARK: - PTTEngineTests

private final class PTTEngineTests {

	/// 建立接上指定假傳輸的引擎。
	private static func makeEngine(transport: FakeTransport) -> PTTEngine {
		.init(deviceIdentifier: "test", connections: .init(connector: FakeConnector(transport: transport)))
	}

	/// 讀到流結束，依序收下每一段。
	private static func collect(_ stream: AsyncStream<[UInt8]>) async -> [[UInt8]] {
		var received: [[UInt8]] = []
		for await chunk in stream {
			received.append(chunk)
		}
		return received
	}

	/// 前導剝除、ANSI 原樣保留，跨段的 Big5 字合成一個、中間不冒出空段。
	@Test(.timeLimit(.minutes(1)))
	private func `decoded output is utf8 with ansi preserved`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		transport.emit(Array("HTTP/1.1 200 OK\r\n\r\n".utf8))
		transport.emit([0x1B, 0x5B, 0x31, 0x6D])
		transport.emit([0xB3])
		transport.emit([0x5C, 0x21])
		transport.endStream()
		try await engine.connect()
		let received: [[UInt8]] = await Self.collect(engine.decoded)
		#expect(received == [[0x1B, 0x5B, 0x31, 0x6D], [0xE8, 0xA8, 0xB1, 0x21]])
	}

	/// 斷線時還沒收完的控制序列照樣送出，不吞掉。
	@Test(.timeLimit(.minutes(1)))
	private func `unfinished escape is flushed when the connection ends`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		transport.emit([0x41, 0x1B, 0x5B])
		transport.endStream()
		try await engine.connect()
		let received: [[UInt8]] = await Self.collect(engine.decoded)
		#expect(received == [[0x41], [0x1B, 0x5B]])
	}

	/// 上行位元組原樣送出，不經轉碼。
	@Test(.timeLimit(.minutes(1)))
	private func `raw input is sent unchanged`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		try await engine.sendRaw([0xB3, 0x5C, 0x0D])
		#expect(transport.sentPayloads == [[0xB3, 0x5C, 0x0D]])
		await engine.close()
	}

	/// 文字轉成 Big5-UAO、控制鍵取固定序列，整串併成一次送出。
	@Test(.timeLimit(.minutes(1)))
	private func `keys are encoded and sent together`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		try await engine.send([.text("s許"), .enter, .arrowLeft])
		#expect(transport.sentPayloads == [[0x73, 0xB3, 0x5C, 0x0D, 0x1B, 0x4F, 0x44]])
		await engine.close()
	}

	/// 後面的文字轉不了時，前面已經轉好的按鍵也不送。
	@Test(.timeLimit(.minutes(1)))
	private func `unencodable text sends nothing`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		await #expect(throws: UAOEncodingError.unencodable("\u{1F600}")) {
			try await engine.send([.text("s"), .enter, .text("\u{1F600}")])
		}
		#expect(transport.sentPayloads.isEmpty)
		await engine.close()
	}

	/// 連線前不能送資料，連上後不能重複連線。
	@Test(.timeLimit(.minutes(1)))
	private func `calls out of order are rejected`() async throws {
		let engine: PTTEngine = Self.makeEngine(transport: .init())
		await #expect(throws: PTTEngineError.notConnected) { try await engine.sendRaw([0x20]) }
		try await engine.connect()
		await #expect(throws: PTTEngineError.alreadyConnected) { try await engine.connect() }
		await engine.close()
	}

	/// 站方斷線後輸出結束，之後送資料與重新連線都回報已結束。
	@Test(.timeLimit(.minutes(1)))
	private func `server disconnect ends the engine`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		transport.endStream()
		#expect(await Self.collect(engine.decoded).isEmpty)
		await #expect(throws: PTTEngineError.closed) { try await engine.sendRaw([0x20]) }
		await #expect(throws: PTTEngineError.closed) { try await engine.connect() }
	}

	/// 主動關閉會關掉傳輸並結束輸出；重複關閉無害。
	@Test(.timeLimit(.minutes(1)))
	private func `close shuts the transport and ends the output`() async throws {
		let transport: FakeTransport = .init()
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		await engine.close()
		await engine.close()
		#expect(await Self.collect(engine.decoded).isEmpty)
		#expect(transport.isClosed)
		await #expect(throws: PTTEngineError.closed) { try await engine.sendRaw([0x20]) }
	}

	/// 第一次關閉還在進行時再關一次，不會截掉還沒轉送的輸出。
	@Test(.timeLimit(.minutes(1)))
	private func `second close keeps pending output`() async throws {
		let transport: FakeTransport = .init(holdsClose: true)
		let engine: PTTEngine = Self.makeEngine(transport: transport)
		try await engine.connect()
		var iterator: AsyncStream<[UInt8]>.Iterator = engine.decoded.makeAsyncIterator()
		transport.emit([0x41])
		let first: [UInt8]? = await iterator.next()
		#expect(first == [0x41])
		let closing: Task<Void, Never> = .init { await engine.close() }
		await transport.closeStarted.wait()
		await engine.close()
		transport.emit([0x42])
		let second: [UInt8]? = await iterator.next()
		#expect(second == [0x42])
		transport.closeAllowed.open()
		await closing.value
		let end: [UInt8]? = await iterator.next()
		#expect(end == nil)
	}

	/// 沒連線就關閉，輸出一樣會結束，不讓讀取端一直等。
	@Test(.timeLimit(.minutes(1)))
	private func `close before connecting ends the output`() async {
		let engine: PTTEngine = Self.makeEngine(transport: .init())
		await engine.close()
		#expect(await Self.collect(engine.decoded).isEmpty)
	}

	/// 連線途中被關閉：晚到的連線要關掉，不留著佔配額。
	@Test(.timeLimit(.minutes(1)))
	private func `connection arriving after close is discarded`() async throws {
		let transport: FakeTransport = .init()
		let connector: FakeConnector = .init(transport: transport, holdsConnect: true)
		let engine: PTTEngine = .init(deviceIdentifier: "test", connections: .init(connector: connector))
		let connecting: Task<Void, any Error> = .init { try await engine.connect() }
		await connector.connectStarted.wait()
		await engine.close()
		connector.connectAllowed.open()
		await #expect(throws: PTTEngineError.closed) { try await connecting.value }
		#expect(transport.isClosed)
	}

	/// 等登入頻率限制時被關閉：等待當場取消，之後不會再連上站方。
	@Test(.timeLimit(.minutes(1)))
	private func `close cancels waiting for the login delay`() async throws {
		let connector: FakeConnector = .init(transport: .init(), failures: 1)
		let delayStarted: Latch = .init()
		let connections: PTTConnectionEngine = .init(connector: connector, clock: .holdingLoginDelay(delayStarted))
		let engine: PTTEngine = .init(deviceIdentifier: "test", connections: connections)
		await #expect(throws: FakeConnector.ConnectFailed.self) { try await engine.connect() }
		let connecting: Task<Void, any Error> = .init { try await engine.connect() }
		await delayStarted.wait()
		await engine.close()
		await #expect(throws: PTTEngineError.closed) { try await connecting.value }
		#expect(connector.attemptCount == 1)
	}

	/// 連線失敗時原樣丟出連線層的錯誤，引擎回到未連線、可以再試。
	@Test(.timeLimit(.minutes(1)))
	private func `failed connection can be retried`() async throws {
		let connector: FakeConnector = .init(transport: .init(), failures: 1)
		let engine: PTTEngine = .init(
			deviceIdentifier: "test",
			connections: .init(connector: connector, clock: .skippingLoginDelay)
		)
		await #expect(throws: FakeConnector.ConnectFailed.self) { try await engine.connect() }
		await #expect(throws: PTTEngineError.notConnected) { try await engine.sendRaw([0x20]) }
		try await engine.connect()
		try await engine.sendRaw([0x20])
		await engine.close()
	}
}

// MARK: - FakeTransport

/// 假傳輸：測試端餵下行資料，並記錄上行與關閉。
private final class FakeTransport: PTTTransport {

	fileprivate init(holdsClose: Bool = false) {
		(self.inbound, self.continuation) = AsyncThrowingStream.makeStream(of: [UInt8].self)
		if !holdsClose { closeAllowed.open() }
	}

	fileprivate var sentPayloads: [[UInt8]] { state.withLock { $0.sent } }

	fileprivate var isClosed: Bool { state.withLock { $0.isClosed } }

	fileprivate let inbound: AsyncThrowingStream<[UInt8], any Error>

	fileprivate let closeStarted: Latch = .init()

	fileprivate let closeAllowed: Latch = .init()

	fileprivate func send(_ bytes: [UInt8]) async throws {
		state.withLock { $0.sent.append(bytes) }
	}

	fileprivate func close() async {
		closeStarted.open()
		await closeAllowed.wait()
		state.withLock { $0.isClosed = true }
		continuation.finish()
	}

	fileprivate func emit(_ bytes: [UInt8]) {
		continuation.yield(bytes)
	}

	fileprivate func endStream() {
		continuation.finish()
	}

	private struct State {

		fileprivate var sent: [[UInt8]] = []

		fileprivate var isClosed: Bool = false
	}

	private let continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation

	private let state: Mutex<State> = .init(.init())
}

// MARK: - FakeConnector

/// 假連線工廠：可先失敗幾次，也可停在連線途中等測試端放行。
private final class FakeConnector: PTTTransportConnector {

	fileprivate init(transport: FakeTransport, failures: Int = 0, holdsConnect: Bool = false) {
		self.transport = transport
		self.failures = failures
		if !holdsConnect { connectAllowed.open() }
	}

	fileprivate struct ConnectFailed: Error {}

	fileprivate var attemptCount: Int { attempts.withLock { $0 } }

	fileprivate let connectStarted: Latch = .init()

	fileprivate let connectAllowed: Latch = .init()

	fileprivate func connect(to endpoint: PTTEndpoint) async throws -> any PTTTransport {
		let attempt: Int = attempts.withLock { count in
			count += 1
			return count
		}
		if attempt <= failures { throw ConnectFailed() }
		connectStarted.open()
		// 放在獨立的 task 裡等，外層取消傳不進來：重現取消攔不下來的連線。
		await Task { [connectAllowed] in await connectAllowed.wait() }.value
		return transport
	}

	private let transport: FakeTransport

	private let failures: Int

	private let attempts: Mutex<Int> = .init(0)
}

// MARK: - Latch

/// 只開一次的門：開之前等待者掛起，開之後一律直接通過；等待者被取消時也會放行。
private struct Latch: Sendable {

	fileprivate init() {
		(self.stream, self.continuation) = AsyncStream.makeStream(of: Void.self)
	}

	fileprivate func open() {
		continuation.finish()
	}

	fileprivate func wait() async {
		for await _ in stream {}
	}

	private let stream: AsyncStream<Void>

	private let continuation: AsyncStream<Void>.Continuation
}

extension EngineClock {

	/// 登入頻率的等待開始時通知測試端，然後掛起到被取消；沒被取消時，九十秒後自己結束，不讓測試行程卡住。
	fileprivate static func holdingLoginDelay(_ started: Latch) -> EngineClock {
		.init(
			now: { .now },
			sleep: { _ in
				started.open()
				try await Task.sleep(for: .seconds(90))
			},
			wallClockNow: { Date(timeIntervalSince1970: 1_783_296_000) }
		)
	}

	/// 登入頻率的等待直接跳過；保持連線用的長等待照常掛起，否則背景迴圈會空轉。
	fileprivate static var skippingLoginDelay: EngineClock {
		let skipped: SkippedTime = .init()
		return .init(
			now: { .now + skipped.total },
			sleep: { duration in
				if duration > .seconds(60) {
					try await Task.sleep(for: duration)
				} else {
					skipped.add(duration)
				}
			},
			wallClockNow: { Date(timeIntervalSince1970: 1_783_296_000) }
		)
	}
}

// MARK: - SkippedTime

/// 已跳過的等待時間總和。
private final class SkippedTime: Sendable {

	fileprivate var total: Duration { elapsed.withLock { $0 } }

	fileprivate func add(_ duration: Duration) {
		elapsed.withLock { $0 += duration }
	}

	private let elapsed: Mutex<Duration> = .init(.zero)
}
