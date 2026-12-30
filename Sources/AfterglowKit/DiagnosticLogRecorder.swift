//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - DiagnosticLogRecorder

/// 一次連線的診斷 log：收下發生的事、蓋上時間，照順序交給 ``DiagnosticLogWriter``。
///
/// 收下與寫出分開，傳輸不必等 log 寫完；順序以 ``record(_:)`` 的呼叫順序為準。
internal final class DiagnosticLogRecorder: Sendable {

	// MARK: Lifecycle

	/// 開始記一次連線；時間從這一刻起算。
	///
	/// - Parameter destination: 收下每一行；行尾不含換行。
	internal init(destination: @escaping @Sendable (String) -> Void) {
		let (occurrences, queue): (AsyncStream<TimedOccurrence>, AsyncStream<TimedOccurrence>.Continuation) =
			AsyncStream.makeStream()
		self.queue = queue
		self.worker = .init {
			var writer: DiagnosticLogWriter = .init(destination: destination)
			for await (occurrence, elapsed) in occurrences {
				await writer.write(occurrence, at: elapsed)
			}
		}
	}

	// MARK: Internal

	/// 收下一件事，立即返回。
	internal func record(_ occurrence: DiagnosticLogWriter.Occurrence) {
		queue.yield((occurrence, start.duration(to: .now)))
	}

	/// 不再收，並等到已收下的都寫完。
	internal func finish() async {
		queue.finish()
		await worker.value
	}

	// MARK: Private

	/// 一件事與它發生的時間。
	private typealias TimedOccurrence = (DiagnosticLogWriter.Occurrence, Duration)

	/// 開始連線的時刻。
	private let start: ContinuousClock.Instant = .now

	/// 等著寫出的事。
	private let queue: AsyncStream<TimedOccurrence>.Continuation

	/// 逐一寫出的 task；``finish()`` 之後結束。
	private let worker: Task<Void, Never>
}
