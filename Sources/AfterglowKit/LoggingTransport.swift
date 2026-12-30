//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTConnection
import Synchronization

// MARK: - LoggingTransport

/// 包在真正的傳輸外面，把經過的資料記進診斷 log，資料本身原樣轉交。
internal final class LoggingTransport: PTTTransport {

	// MARK: Lifecycle

	/// 包住一條已建立的傳輸，並開始轉交收到的資料。
	///
	/// - Parameters:
	///   - base: 真正的傳輸。
	///   - recorder: 這次連線的 log。
	internal init(base: any PTTTransport, recorder: DiagnosticLogRecorder) {
		self.base = base
		self.recorder = recorder
		let (inbound, relay): (
			AsyncThrowingStream<[UInt8], any Error>,
			AsyncThrowingStream<[UInt8], any Error>.Continuation
		) = AsyncThrowingStream.makeStream()
		self.inbound = inbound
		self.relaying = .init { [isClosing] in
			do {
				for try await chunk in base.inbound {
					recorder.record(.received(chunk))
					relay.yield(chunk)
				}
				recorder.record(.disconnected(isClosing.isSet ? .local : .remote))
				await recorder.finish()
				relay.finish()
			} catch {
				recorder.record(.failed(String(describing: error)))
				recorder.record(.disconnected(.failure))
				await recorder.finish()
				relay.finish(throwing: error)
			}
		}
	}

	// MARK: Internal

	/// 收到的資料，與真正的傳輸相同。
	internal let inbound: AsyncThrowingStream<[UInt8], any Error>

	/// 先記再送：站方的回應（包括帳號的回顯）一定排在這次送出之後。
	internal func send(_ bytes: [UInt8]) async throws {
		recorder.record(.sent(bytes))
		do {
			try await base.send(bytes)
		} catch {
			recorder.record(.failed(String(describing: error)))
			throw error
		}
	}

	/// 關閉真正的傳輸；返回時 log 已經寫完。
	internal func close() async {
		isClosing.set()
		await base.close()
		await relaying.value // 關閉後收到的流會結束：等剩下的資料都轉交、記完
	}

	// MARK: Private

	/// 跨 task 共用的旗標。
	private final class ClosingFlag: Sendable {

		/// 是否已設起。
		fileprivate var isSet: Bool { flag.load(ordering: .acquiring) }

		/// 設起；不會再放下。
		fileprivate func set() {
			flag.store(true, ordering: .releasing)
		}

		/// 旗標本體。
		private let flag: Atomic<Bool> = .init(false)
	}

	/// 真正的傳輸。
	private let base: any PTTTransport

	/// 這次連線的 log。
	private let recorder: DiagnosticLogRecorder

	/// 我方已經開始關閉；用來分辨連線是誰結束的。
	private let isClosing: ClosingFlag = .init()

	/// 轉交收到的資料，直到連線結束。
	private let relaying: Task<Void, Never>
}
