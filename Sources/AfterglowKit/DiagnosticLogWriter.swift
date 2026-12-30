//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import PTTBig5Codec
import PTTSession
import PTTTerminal

// MARK: - DiagnosticLogWriter

/// 把連線上發生的事逐一寫成 log 的行，並決定哪些內容不能寫。
///
/// 從送出第一個字到認出主功能表為止算登入期間，送出的內容與收到的畫面都不記。登入之後，畫面上
/// 一出現帳號或密碼就停記；不改成遮掉那幾個字，因為星號的數目與位置會透露長度和內容。
/// 帳號可能分好幾段才到齊，所以游標前的字像是帳號或密碼的開頭，或連結的網址還沒收完時，
/// 先扣著不寫，等確定不是才寫出。密碼欄回顯的星號會透露長度，也比照停記。
///
/// 停記之後，要等站方清除整個畫面才恢復：從空白畫面開始，重播出來的畫面才會完整，
/// 也不會和停記期間的內容拼在一起。
internal struct DiagnosticLogWriter {

	// MARK: Lifecycle

	/// 建立寫入器。
	///
	/// - Parameter destination: 收下每一行；行尾不含換行。
	internal init(destination: @escaping @Sendable (String) -> Void) {
		self.destination = destination
		self.encoder = .init()
		encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
	}

	// MARK: Internal

	/// 連線上發生的一件事。
	internal enum Occurrence {

		/// 連上了。
		case connected

		/// 收到一段資料。
		case received([UInt8])

		/// 送出一段資料。
		case sent([UInt8])

		/// 發生錯誤；帶著說明。
		case failed(String)

		/// 連線結束。
		case disconnected(DiagnosticLogEntry.DisconnectCause)
	}

	/// 寫下一件事。
	///
	/// - Parameters:
	///   - occurrence: 發生的事。
	///   - elapsed: 從開始連線到發生時經過的時間。
	internal mutating func write(_ occurrence: Occurrence, at elapsed: Duration) async {
		self.elapsed = elapsed
		switch occurrence {
		case .connected:
			emit(.connected)
		case let .received(bytes):
			await writeReceived(bytes)
		case let .sent(bytes):
			writeSent(bytes)
		case let .failed(description):
			let isSafe: Bool = !secrets.appear(in: Array(description.utf8))
			emit(.failed) { $0.reason = isSafe ? description : nil }
		case let .disconnected(cause):
			await writePiece(incompletePageStart)
			if isHolding { withhold() }
			emit(.disconnected) { $0.reason = cause.rawValue }
		}
	}

	// MARK: Private

	/// 登入進行到哪裡；只往前走。
	private enum Phase {

		/// 還沒送出任何文字。
		case beforeLogin

		/// 送過文字，還沒看到主功能表。
		case loggingIn

		/// 看過主功能表。
		case loggedIn
	}

	/// 認得的畫面，先列的先比對；登入提示排最後，讓同一畫面上的登入失敗訊息先被認出來。
	private static let screens: [PTTScreenTarget] = [
		PTTTargetTable.mainMenuExiting,
		PTTTargetTable.mainMenu,
		PTTTargetTable.inBoard,
		PTTTargetTable.emptyBoard,
		PTTTargetTable.articleContentPage,
		PTTTargetTable.articleContentPageScrolled
	] + PTTTargetTable.globals + [PTTTargetTable.loginPrompt]

	/// 清除整個畫面的控制序列。
	private static let clearScreen: [UInt8] = .init("\u{1B}[2J".utf8)

	/// 新的一頁可能的開頭，長的在前：站方清除畫面前會先送游標歸位，整頁重畫時外面還有一框更新的開頭標記。
	private static let pageStarts: [[UInt8]] = [
		.init("\u{1B}[?2026h\u{1B}[H\u{1B}[2J".utf8),
		.init("\u{1B}[H\u{1B}[2J".utf8),
		clearScreen
	]

	/// 連結序列（OSC）的開頭。
	private static let linkStart: [UInt8] = .init("\u{1B}]".utf8)

	/// 給人看的文字：去掉顏色，移動游標換成換行或空白。
	private static func readableText(_ tokens: [PTTByte]) -> String {
		var text: String = ""
		for token in tokens {
			switch token {
			case .ascii(0x0A), .ascii(0x0D):
				breakLine(&text)
			case let .ascii(byte) where (0x20 ... 0x7E).contains(byte):
				text.unicodeScalars.append(.init(byte))
			case .ascii:
				continue
			case let .big5Char(character):
				text.append(character)
			case .invalid:
				text.append("?")
			case let .escape(sequence):
				switch sequence.last {
				case 0x41, 0x42, 0x48, 0x66: breakLine(&text) // 上、下、定位
				case 0x43, 0x47: text.append(" ") // 右、定位到欄
				default: continue
				}
			}
		}
		return text
	}

	/// 換行；已經在行首就不重複換。
	private static func breakLine(_ text: inout String) {
		if !text.isEmpty, text.last != "\n" { text.append("\n") }
	}

	/// 在每次清除畫面之前切開；沒有清除畫面就只有一段。
	private static func splitBeforePages(_ bytes: [UInt8]) -> [ArraySlice<UInt8>] {
		var pieces: [ArraySlice<UInt8>] = []
		var rest: ArraySlice<UInt8> = bytes[...]
		for clear in bytes.ranges(of: clearScreen) {
			let throughClear: ArraySlice<UInt8> = rest[..<clear.upperBound]
			let length: Int = pageStarts.first { throughClear.suffix($0.count).elementsEqual($0) }?.count ?? clear.count
			let start: Int = clear.upperBound - length
			if start > rest.startIndex { pieces.append(rest[..<start]) }
			rest = rest[start...]
		}
		return pieces + [rest]
	}

	/// 段尾有幾個位元組可能是新的一頁的開頭，要等下一段才知道。
	private static func incompletePageStartLength(in bytes: [UInt8]) -> Int {
		let lengths: [Int] = pageStarts.compactMap { start in
			(1 ..< start.count).last { bytes.suffix($0).elementsEqual(start.prefix($0)) }
		}
		return lengths.max() ?? 0
	}

	/// 結尾是不是停在還沒收完的連結序列裡；網址不會畫到畫面上，收完才知道有沒有帳號。
	///
	/// 太長的不算：站方每段至多 1024 位元組，超過就是漏了結尾，不能一直等。
	private static func endsInsideLink(_ bytes: [UInt8]) -> Bool {
		guard let start: Int = bytes.ranges(of: linkStart).last?.upperBound else { return false }
		let content: ArraySlice<UInt8> = bytes[start...]
		return content.count <= 1024 && !content.contains(0x07) && !content.contains(Array("\u{1B}\\".utf8))
	}

	/// 有沒有一列是冒號後面只接星號：密碼欄的回顯，星號數就是長度。
	private static func showsMaskedInput(_ text: String) -> Bool {
		text.split(separator: "\n").contains { line in
			guard let colon: String.Index = line.lastIndex(where: { $0 == ":" || $0 == "：" }) else { return false }
			let field: Substring = line[line.index(after: colon)...]
			return field.contains("*") && field.allSatisfy { $0 == "*" || $0.isWhitespace }
		}
	}

	/// 收下每一行。
	private let destination: @Sendable (String) -> Void

	/// 每一行的編碼器。
	private let encoder: JSONEncoder

	/// 畫出目前的畫面，用來認畫面與檢查有沒有帳號密碼。
	private let terminal: PTTTerminal = .init()

	/// 收到的資料的轉碼狀態。
	private var transcoder: StreamTranscoder = .init()

	/// 登入進行到哪裡。
	private var phase: Phase = .beforeLogin

	/// 登入時輸入過的帳號與密碼。
	private var secrets: LoginSecrets = .init()

	/// 正在處理的這件事的時間。
	private var elapsed: Duration = .zero

	/// 收到的內容暫停記錄中。
	private var isWithholding: Bool = false

	/// 上次記下送出或恢復記錄之後，已經寫過一行停記。
	private var hasNotedWithheld: Bool = false

	/// 上一次送出的最後一個鍵是文字。
	private var endedWithText: Bool = false

	/// 站方的一框畫面還沒畫完。
	private var isInsideFrame: Bool = false

	/// 上一次認出的畫面名稱。
	private var lastScreen: String?

	/// 登入期間已經記過一次輸入。
	private var hasNotedLogin: Bool = false

	/// 最後收到的內容可能是帳號或密碼的開頭，扣著等下一段。
	private var isHolding: Bool = false

	/// 登入之後收到的段尾若只收到新頁開頭的前半，留到下一段一起處理，才認得出來。
	private var incompletePageStart: [UInt8] = []

	/// 還沒寫出的行。
	private var pending: [DiagnosticLogEntry] = []

	/// 記一段收到的資料；登入之後在清除畫面的地方切開，前一頁停記才不會連累後一頁。
	private mutating func writeReceived(_ bytes: [UInt8]) async {
		guard phase == .loggedIn else {
			await writePiece(bytes)
			return
		}
		var complete: [UInt8] = incompletePageStart + bytes
		let tailLength: Int = Self.incompletePageStartLength(in: complete)
		incompletePageStart = complete.suffix(tailLength)
		complete.removeLast(tailLength)
		for piece in Self.splitBeforePages(complete) {
			await writePiece(Array(piece))
		}
	}

	/// 記其中一段，然後看看是不是換了畫面。
	private mutating func writePiece(_ bytes: [UInt8]) async {
		guard !bytes.isEmpty else { return }
		let startsBlank: Bool = Self.pageStarts.contains { bytes.starts(with: $0) }
		if startsBlank, phase == .loggedIn, secrets.isComplete { isWithholding = false }
		let tokens: [PTTByte] = transcoder.feed(bytes)
		let text: String = Self.readableText(tokens)
		let screen: PTTScreen = await draw(tokens)
		let screenText: String = PTTScreenText.flattened(screen)
		let cursor: PTTCursor = screen.cursor
		let beforeCursor: String = PTTScreenText.text(of: screen.rows[cursor.row], in: 0 ..< cursor.column)
		// 三處都要看：分次補畫的帳號只有畫面看得到，畫完又被蓋掉的只有文字或位元組看得到。
		// 文字與位元組要接上扣著的內容一起看，帳號可能跨在兩段之間。
		let recentText: String = pending.compactMap(\.text).joined() + text
		let recentBytes: [UInt8] = pending.compactMap(\.wireBytes).flatMap { Array($0) } + bytes
		let showsSecret: Bool = secrets.appear(in: recentBytes)
			|| secrets.appear(in: recentText.utf8)
			|| secrets.appear(in: screenText.utf8)
			|| (phase == .loggedIn && (Self.showsMaskedInput(recentText) || Self.showsMaskedInput(screenText)))
		if showsSecret { isWithholding = true }
		if isWithholding {
			withhold()
		} else {
			hasNotedWithheld = false
			isHolding = secrets.mayBegin(atEndOf: beforeCursor) || Self.endsInsideLink(recentBytes)
			emit(.received) {
				$0.text = text
				$0.wireBytes = Data(bytes)
			}
		}
		noteScreen(screenText)
	}

	/// 記一次送出的按鍵；接著上一次繼續打的文字不另記一行，行數才不會透露長度。
	private mutating func writeSent(_ bytes: [UInt8]) {
		let keys: [SentKey] = SentKey.parse(bytes)
		guard let last: SentKey = keys.last else { return }
		if phase == .beforeLogin, keys.contains(where: \.isText) {
			phase = .loggingIn
			isWithholding = true
		}
		if phase == .loggingIn { secrets.take(keys) }
		// 登入期間只在按下 Enter 時再記一行：連方向鍵的次數都會透露輸入了幾個字。
		let isContinued: Bool = phase == .loggingIn
			? hasNotedLogin && !keys.contains(.enter)
			: endedWithText && keys.allSatisfy { $0.category == .text }
		endedWithText = last.category == .text
		guard !isContinued else { return }
		hasNotedLogin = phase == .loggingIn
		hasNotedWithheld = false
		var categories: [SentKey.Category] = []
		for category in keys.map(\.category) where category != .text || categories.last != .text {
			categories.append(category)
		}
		if phase == .loggingIn { categories = [.loginInput] }
		emit(.sent) { $0.keys = categories }
	}

	/// 丟掉扣著的內容，記下「收到資料但不記內容」；記下送出或恢復記錄之前只寫一行，段數也會透露輸入的長度。
	private mutating func withhold() {
		pending.removeAll { $0.event == .received }
		isHolding = false
		guard !hasNotedWithheld else { return }
		hasNotedWithheld = true
		emit(.withheld)
	}

	/// 認出畫面並在換畫面時記一行；看到主功能表代表登入完成。畫到一半的畫面不認。
	private mutating func noteScreen(_ screenText: String) {
		guard !isInsideFrame else { return }
		let target: PTTScreenTarget? = Self.screens.first { $0.matches(screenText) }
		if let target, target.name != lastScreen { emit(.screen) { $0.screen = target.name } }
		lastScreen = target?.name
		if phase == .loggingIn, target == PTTTargetTable.mainMenu {
			phase = .loggedIn
			secrets.takeAccount(fromMainMenu: screenText)
		}
	}

	/// 畫到終端機上，回傳畫完後的畫面。
	///
	/// 同步輸出標記不餵給終端機，理由見 ``ScreenPipeline``。
	private mutating func draw(_ tokens: [PTTByte]) async -> PTTScreen {
		var drawn: [PTTByte] = []
		for token in tokens {
			switch token {
			case ScreenPipeline.frameStart: isInsideFrame = true
			case ScreenPipeline.frameEnd: isInsideFrame = false
			default: drawn.append(token)
			}
		}
		await terminal.feed(drawn.serializeUTF8())
		return await terminal.screen
	}

	/// 記一行；有內容扣著時一起等，順序才不會亂。
	///
	/// - Parameters:
	///   - event: 事件種類。
	///   - fill: 填上這種事件專屬的欄位；預設不填。
	private mutating func emit(
		_ event: DiagnosticLogEntry.Event,
		filling fill: (inout DiagnosticLogEntry) -> Void = { _ in }
	) {
		let milliseconds: Double = (elapsed / .milliseconds(1)).rounded()
		var entry: DiagnosticLogEntry = .init(elapsed: milliseconds / 1000, event: event)
		fill(&entry)
		pending.append(entry)
		guard !isHolding else { return }
		pending.forEach(output)
		pending.removeAll()
	}

	/// 寫出一行。
	private func output(_ entry: DiagnosticLogEntry) {
		// 只有非有限的浮點數會編碼失敗，經過的時間不會是；真的失敗也只少一行，不影響連線。
		guard
			let encoded: Data = try? encoder.encode(entry),
			let line: String = .init(bytes: encoded, encoding: .utf8)
		else { return }
		destination(line)
	}
}
