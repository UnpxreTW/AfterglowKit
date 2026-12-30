//
//  AfterglowKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTConnection
import Synchronization

// MARK: - FakeTransport

/// 假傳輸：測試端餵下行資料，並記錄上行與關閉；給了 `response` 就在每次上行後餵它，當作站方的回應。
internal final class FakeTransport: PTTTransport {

	internal init(holdsClose: Bool = false, response: [UInt8]? = nil) {
		self.response = response
		(self.inbound, self.continuation) = AsyncThrowingStream.makeStream(of: [UInt8].self)
		if !holdsClose { closeAllowed.open() }
	}

	internal var sentPayloads: [[UInt8]] { state.withLock { $0.sent } }

	internal var isClosed: Bool { state.withLock { $0.isClosed } }

	internal let inbound: AsyncThrowingStream<[UInt8], any Error>

	internal let sendStarted: Latch = .init()

	internal let closeStarted: Latch = .init()

	internal let closeAllowed: Latch = .init()

	internal func send(_ bytes: [UInt8]) async throws {
		state.withLock { $0.sent.append(bytes) }
		sendStarted.open()
		if let response { continuation.yield(response) }
	}

	internal func close() async {
		closeStarted.open()
		await closeAllowed.wait()
		state.withLock { $0.isClosed = true }
		continuation.finish()
	}

	internal func emit(_ bytes: [UInt8]) {
		continuation.yield(bytes)
	}

	internal func endStream(throwing error: (any Error)? = nil) {
		continuation.finish(throwing: error)
	}

	private struct State {

		fileprivate var sent: [[UInt8]] = []

		fileprivate var isClosed: Bool = false
	}

	private let response: [UInt8]?

	private let continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation

	private let state: Mutex<State> = .init(.init())
}

// MARK: - FakeConnector

/// 假連線工廠：可先失敗幾次，也可停在連線途中等測試端放行。
internal final class FakeConnector: PTTTransportConnector {

	internal init(transport: FakeTransport, failures: Int = 0, holdsConnect: Bool = false) {
		self.transport = transport
		self.failures = failures
		if !holdsConnect { connectAllowed.open() }
	}

	internal struct ConnectFailed: Error {}

	internal var attemptCount: Int { attempts.withLock { $0 } }

	internal let connectStarted: Latch = .init()

	internal let connectAllowed: Latch = .init()

	internal func connect(to endpoint: PTTEndpoint) async throws -> any PTTTransport {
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
internal struct Latch {

	internal init() {
		(self.stream, self.continuation) = AsyncStream.makeStream(of: Void.self)
	}

	internal func open() {
		continuation.finish()
	}

	internal func wait() async {
		for await _ in stream {}
	}

	private let stream: AsyncStream<Void>

	private let continuation: AsyncStream<Void>.Continuation
}
