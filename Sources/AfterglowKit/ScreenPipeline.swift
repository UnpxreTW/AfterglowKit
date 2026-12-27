//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTSession
import PTTTerminal

// MARK: - ScreenPipeline

/// 引擎的畫面側：把解碼後的輸出畫進終端機，每次畫面更新就交一張快照給 ``session``。
///
/// 只服務一條連線：連線建立後組一份，連線結束時呼叫 ``finish()``。
internal struct ScreenPipeline {

	// MARK: Lifecycle

	/// 組好終端機與 Session，並開始轉送終端機的回覆。
	///
	/// - Parameters:
	///   - keySink: Session 的送鍵出口。
	///   - reply: 送出終端機對站方查詢（例如游標位置）的回覆。
	internal init(keySink: PTTKeySink, reply: @escaping @Sendable ([UInt8]) async -> Void) {
		let terminal: PTTTerminal = .init()
		let (screens, snapshots): (AsyncStream<PTTScreen>, AsyncStream<PTTScreen>.Continuation) =
			AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
		self.terminal = terminal
		self.snapshots = snapshots
		self.session = .init(screens: screens, keySink: keySink)
		self.replies = .init { [outbound = terminal.outbound] in
			for await bytes in outbound {
				await reply(bytes)
			}
		}
	}

	// MARK: Internal

	/// 讀這些畫面、並經送鍵出口操作站方的 Session。
	internal let session: PTTSession

	/// 讓 ``session`` 開始收畫面。
	///
	/// - Important: 要在第一次 ``feed(_:)`` 之前呼叫，否則積著的舊畫面會被當成第一次送鍵的回應。
	internal func start() async {
		// 只有 Session 已經被關閉時才會丟錯，那時不必再收畫面。
		try? await session.startPump()
	}

	/// 畫一段解碼後的輸出；畫面有更新才交出快照。
	///
	/// 沒有更新就不交：Session 把送鍵之後收到的每一張快照都當成站方的回應，
	/// 重送一張舊畫面會讓等待提早結束。
	///
	/// - Note: 以收到的每一段為單位，不等站方重畫完：只有定位游標（`ESC[列;欄H`）的一段，
	///   或重畫到一半的一段，也會各交一張快照。
	internal func feed(_ bytes: [UInt8]) async {
		guard await terminal.feed(bytes) else { return }
		await snapshots.yield(terminal.screen)
	}

	/// 結束快照流；正在等下一張畫面的操作會得知連線已結束，不必等到逾時。
	internal func finish() {
		snapshots.finish()
		replies.cancel()
	}

	// MARK: Private

	/// 畫面狀態的唯一來源。
	private let terminal: PTTTerminal

	/// 快照流的寫入端。
	private let snapshots: AsyncStream<PTTScreen>.Continuation

	/// 轉送終端機回覆的 task；終端機不會自己結束回覆流，要由 ``finish()`` 取消。
	private let replies: Task<Void, Never>
}
