//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTBig5Codec
import PTTSession
import PTTTerminal

// MARK: - ScreenPipeline

/// 引擎的畫面側：把解碼後的輸出畫進終端機，畫面更新後交一張快照給 ``session``。
///
/// 站方用同步輸出標記（`ESC[?2026h` 到 `ESC[?2026l`）框住一次更新時，整框畫完才交一張。
/// 站方的 SSH 前端每讀到至多 1024 位元組就送一段，一次整頁重繪通常不只一段；畫到一半的畫面
/// 若交出去，會同時有新頁的開頭與舊頁的結尾，Session 可能把它當成站方的回應。
///
/// 只服務一條連線：連線建立後組一份，連線結束時呼叫 ``finish()``。
internal actor ScreenPipeline {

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

	/// 一框更新的開頭標記。
	internal static let frameStart: PTTByte = .escape(Array("\u{1B}[?2026h".utf8))

	/// 一框更新的結尾標記。
	internal static let frameEnd: PTTByte = .escape(Array("\u{1B}[?2026l".utf8))

	/// 讀這些畫面、並經送鍵出口操作站方的 Session。
	internal nonisolated let session: PTTSession

	/// 讓 ``session`` 開始收畫面。
	///
	/// - Important: 要在第一次 ``feed(_:)`` 之前呼叫，否則積著的舊畫面會被當成第一次送鍵的回應。
	internal nonisolated func start() async {
		// 只有 Session 已經被關閉時才會丟錯，那時不必再收畫面。
		try? await session.startPump()
	}

	/// 畫一段解碼後的輸出；畫面有更新才交出快照：框內的更新等那一框畫完再交，其餘每段交一張。
	///
	/// - Note: 沒有框住的輸出以收到的每一段為單位：只有定位游標（`ESC[列;欄H`）的一段，
	///   或重畫到一半的一段，也會各交一張快照。
	internal func feed(_ tokens: [PTTByte]) async {
		var drawn: [PTTByte] = []
		drawn.reserveCapacity(tokens.count)
		for token in tokens {
			switch token {
			case Self.frameStart:
				// 開頭標記之前的內容不屬於這一框：先畫、先交，免得被這一框扣住。
				await draw(drawn)
				drawn.removeAll()
				isInsideFrame = true
			case Self.frameEnd:
				isInsideFrame = false
			default:
				drawn.append(token)
			}
		}
		await draw(drawn)
	}

	/// 結束快照流；正在等下一張畫面的操作會得知連線已結束，不必等到逾時。
	///
	/// 還沒畫完的一框不補交：那是半張畫面。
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

	/// 收到開頭標記、還沒收到結尾標記。
	private var isInsideFrame: Bool = false

	/// 畫面更新過、還沒交出快照。結尾標記可能自成一段，那一段本身不更新畫面，要靠這裡記住。
	private var hasPendingUpdate: Bool = false

	/// 畫到終端機上；畫面有更新、而且不在框內時才交出快照。
	///
	/// 沒有更新就不交：Session 把送鍵之後收到的每一張快照都當成站方的回應，
	/// 重送一張舊畫面會讓等待提早結束。重繪後內容與原本相同仍算更新，照樣交出。
	///
	/// - Important: 傳入的 token 不能含同步輸出標記：SwiftTerm 收到開頭標記會在主執行緒排一個逾時，
	///   到時會從 actor 之外改動終端機。
	private func draw(_ tokens: [PTTByte]) async {
		if await terminal.feed(tokens.serializeUTF8()) { hasPendingUpdate = true }
		guard
			hasPendingUpdate,
			!isInsideFrame
		else { return }
		hasPendingUpdate = false
		await snapshots.yield(terminal.screen)
	}
}
