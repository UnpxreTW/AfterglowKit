//
//  PTTConnectionTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import PTTConnection
import Testing

/// [Y/n] prompt 掃描驗證：字元邊界比對、DBCS 誤中防護、跨 chunk、escape 穿插。
private final class DuplicateLoginPromptScannerTests {

	/// `[Y/n]` 的 ASCII bytes。
	private static let pattern: [UInt8] = Array("[Y/n]".utf8)

	/// 詢問的前文：「重複登入」（Big5）。
	private static let question: [UInt8] = [0xAD, 0xAB, 0xBD, 0xC6, 0xB5, 0x6E, 0xA4, 0x4A]

	/// 前文是重複登入的詢問就命中。
	@Test
	private func `detects plain prompt`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let hit = scanner.scan(Self.question + Self.pattern + [0x20])
		#expect(hit)
		#expect(scanner.detected)
	}

	/// Big5 中文前綴（雙位元組字）之後的 prompt 照樣命中。
	@Test
	private func `detects prompt after big5 text`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		// 「重複登入」與 prompt 之間的「的連線嗎？」以任意合法 Big5 pair 代表，長度與站方相同。
		let big5Text: [UInt8] = [0xB1, 0xA1, 0xB2, 0xA1, 0xB3, 0xA1, 0xB1, 0xA1, 0xB2, 0xA1]
		let hit = scanner.scan(Self.question + big5Text + Self.pattern)
		#expect(hit)
	}

	/// pattern 起頭的 `[` 是某雙位元組字的 trail（0xB3 0x5B 配對）→ 不可誤中。
	@Test
	private func `no match when bracket is dbcs trail`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		// raw byte 搜尋會從 0xB3 的 trail 開始誤中 [0x5B, 0x59, 0x2F, 0x6E, 0x5D]；DBCS 配對後 0x5B 已被 0xB3 吃掉。
		let bytes: [UInt8] = Self.question + [0xB3, 0x5B, 0x59, 0x2F, 0x6E, 0x5D]
		let hit = scanner.scan(bytes)
		#expect(!hit)
		#expect(!scanner.detected)
	}

	/// pattern 跨 chunk 邊界持有比對進度。
	@Test
	private func `detects pattern split across chunks`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let firstHalf = scanner.scan(Self.question + [0x5B, 0x59]) // "[Y"
		#expect(!firstHalf)
		let secondHalf = scanner.scan([0x2F, 0x6E, 0x5D]) // "/n]"
		#expect(secondHalf)
	}

	/// OSC 不論以 BEL 或 `ESC \` 收尾，後面的 prompt 都照樣命中；序列裡的內容不參與比對。
	/// 漏掉收尾時從下一個 escape 序列恢復，不會一路略過到連線結束。收尾切在兩段之間也一樣，每個切點都跑一次。
	@Test(arguments: ["\u{07}", "\u{1B}\\", "\u{1B}[m"])
	private func `detects prompt after osc`(terminator: String) {
		let link: [UInt8] = Array("\u{1B}]8;;https://example.com/[Y/n]\(terminator)".utf8)
		for split in 0 ... link.count {
			var scanner: DuplicateLoginPromptScanner = .init()
			let isEarlyHit: Bool = scanner.scan(Array(link.prefix(split)))
			let isHit: Bool = scanner.scan(Array(link.dropFirst(split)) + Self.question + Self.pattern)
			#expect(!isEarlyHit, "切在 \(split)")
			#expect(isHit, "切在 \(split)")
		}
	}

	/// OSC 裡的內容不參與比對：網址裡有 `[Y/n]`、後面沒有 prompt 時不命中。
	@Test
	private func `pattern inside osc is ignored`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let link: [UInt8] = Array("\u{1B}]8;;https://example.com/[Y/n]\u{1B}\\link".utf8)
		let hit: Bool = scanner.scan(Self.question + link)
		#expect(!hit)
	}

	/// OSC 漏掉收尾時，接著的 `ESC [Y` 是一個 CSI，不能拆開來湊成 prompt；
	/// prompt 中間夾一個完整的 OSC 則不打斷比對。
	@Test
	private func `escape after osc is parsed as a new sequence`() {
		var unterminated: DuplicateLoginPromptScanner = .init()
		let isFalseHit: Bool = unterminated.scan(Self.question + Array("\u{1B}]8;;x\u{1B}[Y/n]".utf8))
		#expect(!isFalseHit)
		var interrupted: DuplicateLoginPromptScanner = .init()
		let isHit: Bool = interrupted.scan(Self.question + Array("[Y\u{1B}]8;;\u{1B}\\/n]".utf8))
		#expect(isHit)
	}

	/// 別的詢問或文章內文裡的 `[Y/n]` 不應答；之後真的問到重複登入時仍會命中。
	@Test
	private func `other questions are not answered`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let other: [UInt8] = [0xB1, 0xA1, 0xB2, 0xA1, 0x3F, 0x20]
		let isOtherHit: Bool = scanner.scan(other + Self.pattern + [0x20])
		#expect(!isOtherHit)
		// 「重複登入」離得太遠，是前面別段文字的內容。
		let isFarHit: Bool = scanner.scan(Self.question + Array(repeating: 0x2E, count: 32) + Self.pattern + [0x20])
		#expect(!isFarHit)
		let isHit: Bool = scanner.scan(Self.question + Self.pattern)
		#expect(isHit)
	}

	/// escape 序列穿插在 pattern 之間：略過、不打斷比對。
	@Test
	private func `escape sequence does not break match`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let sgr: [UInt8] = [0x1B, 0x5B, 0x31, 0x6D] // ESC[1m
		let hit = scanner.scan(Self.question + [0x5B, 0x59] + sgr + [0x2F, 0x6E, 0x5D])
		#expect(hit)
	}

	/// escape 內的 `[Y/n]` 樣式 bytes（OSC 承載）不觸發（escape 全程略過）。
	@Test
	private func `bytes inside escape are ignored`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let osc: [UInt8] = [0x1B, 0x5D] + Self.pattern + [0x07] // OSC … BEL
		let hit = scanner.scan(Self.question + osc)
		#expect(!hit)
	}

	/// 一條連線只命中一次：命中後續掃不再回報。
	@Test
	private func `detects only once`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let first = scanner.scan(Self.question + Self.pattern)
		#expect(first)
		let second = scanner.scan(Self.question + Self.pattern)
		#expect(!second)
		#expect(scanner.detected)
	}

	/// mismatch 後可用當前 byte 重新起頭（`[[Y/n]` 這類前綴重疊）。
	@Test
	private func `restarts match on repeated prefix byte`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		let hit = scanner.scan(Self.question + [0x5B] + Self.pattern) // "[[Y/n]"
		#expect(hit)
	}

	/// UAO 使用者定義區 lead（0x81–0xA0）開頭的雙位元組字，其 trail 恰為 `[` 時
	/// 不可被拆開、跟後續真實 ASCII `Y/n]` 誤配成完整 prompt。
	@Test
	private func `no false match when uao lead trail forms bracket`() {
		var scanner: DuplicateLoginPromptScanner = .init()
		// 0x81 為 UAO 使用者定義區 lead（合法範圍 0x81–0xA0）、trail 0x5B 恰為 pattern[0]；
		// 若 lead 未被辨識，0x5B 會落回邊界比對、接上後續 "Y/n]" 誤湊成完整 [Y/n]。
		let bytes: [UInt8] = Self.question + [0x81, 0x5B, 0x59, 0x2F, 0x6E, 0x5D]
		let hit = scanner.scan(bytes)
		#expect(!hit)
		#expect(!scanner.detected)
	}
}
