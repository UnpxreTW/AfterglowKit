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
import Testing

// MARK: - DiagnosticLogWriterTests

private final class DiagnosticLogWriterTests {

	/// 已經登入、停在主功能表的寫入器。
	private static func loggedInWriter(
		log: LogCollector,
		typing typed: String = "SomeUser\rhunter42\r"
	) async throws -> DiagnosticLogWriter {
		var writer: DiagnosticLogWriter = .init(destination: log.append)
		await writer.write(.sent(Array(typed.utf8)), at: .zero)
		try await writer.write(.received(LogFixture.mainMenu()), at: .zero)
		return writer
	}

	/// 檢查洩漏的工具本身測得出來：文字、位元組、各種對齊的 base64 都要抓到。
	@Test
	private func `leak check finds every form`() {
		for line in [
			#"{"elapsed":0,"event":"received","text":"x SOMEUSER"}"#,
			#"{"elapsed":0,"event":"received","wireBytes":"\#(Data("abSomeUser".utf8).base64EncodedString())"}"#,
			#"{"elapsed":0,"event":"failed","reason":"\#(Data("aSomeUser".utf8).base64EncodedString())"}"#
		] {
			let log: LogCollector = .init()
			log.append(line)
			#expect(!log.leaks(of: "SomeUser").isEmpty)
		}
	}

	/// 逐字輸入、逐字回顯時，log 的行數與內容都不隨帳號密碼的長度改變；用方向鍵移動也一樣。
	@Test
	private func `typed credentials do not reveal their length`() async throws {
		var logs: [[DiagnosticLogEntry]] = []
		for (account, password) in [("bob", "pass"), ("longaccount1", "password")] {
			let log: LogCollector = .init()
			var writer: DiagnosticLogWriter = .init(destination: log.append)
			var keys: [[UInt8]] = account.utf8.map { [$0] }
			keys += Array(repeating: Array("\u{1B}[D".utf8), count: account.count)
			keys += "\r\(password)\r".utf8.map { [$0] }
			for key in keys {
				await writer.write(.sent(key), at: .zero)
				await writer.write(.received(key), at: .zero)
			}
			#expect(log.leaks(of: account).isEmpty)
			#expect(log.leaks(of: password).isEmpty)
			try logs.append(log.entries)
		}
		#expect(logs[0] == logs[1])
		#expect(logs[0].map(\.event) == [.sent, .withheld, .sent, .withheld, .sent, .withheld])
	}

	/// 登入之後不論帳號密碼怎麼畫上去，連前半段都不進 log；清除畫面之後恢復。
	@Test(arguments: [
		["by SomeUser"],
		["so\u{1B}[1mmeuser"],
		["\u{1B}[5;1Hsomeuse", "r"],
		["s", "o", "m", "e", "u", "s", "e", "r"],
		["\u{1B}[5;1Hsomeuser\u{1B}[5;1Hsomebody", "\u{1B}[5;5Huser"],
		["to: someuse", "r\u{1B}[2;1H\u{1B}[Kinbox"],
		["to: some\u{1B}[1muse", "r\u{1B}[2;1H\u{1B}[Kinbox"],
		["see \u{1B}]8;;https://example.com/someu", "ser\u{1B}\\link"],
		["see \u{1B}]8;;https://example.com/so", "meu", "ser\u{1B}\\link"],
		["the password is hunter42"],
		["hunter4", "2"],
		["someuse"]
	])
	private func `account on screen is withheld`(pieces: [String]) async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let before: Int = log.lines.count
		for piece in ["\u{1B}[H\u{1B}[2Jfirst page\r\n"] + pieces {
			await writer.write(.received(Array(piece.utf8)), at: .zero)
		}
		if pieces != ["someuse"] {
			await writer.write(.received(Array("tail\u{1B}[H\u{1B}[2Jfresh page".utf8)), at: .zero)
		}
		await writer.write(.disconnected(.remote), at: .zero)
		let entries: [DiagnosticLogEntry] = try Array(log.entries.dropFirst(before))
		let expected: [String] = pieces == ["someuse"] ? ["first page\n"] : ["first page\n", "fresh page"]
		#expect(entries.compactMap(\.text) == expected)
		#expect(entries.count(where: { $0.event == .withheld }) == 1)
		for secret in ["someu", "hunter"] {
			#expect(log.leaks(of: secret).isEmpty)
		}
	}

	/// 站方把提示與帳號或密碼切成兩段送來、畫完又把那一列蓋掉時，不論切在哪裡，記下的內容都只到提示為止，
	/// 帳號或密碼的前半與後半都不進 log；中間夾著顏色時也一樣。
	@Test(arguments: ["someuser", "hunter42"], ["", "\u{1B}[31m"])
	private func `secret split across two chunks is withheld`(secret: String, color: String) async throws {
		let prompt: String = "請輸入代號: "
		let message: [UInt8] = try UAO.encode("\(prompt)\(secret.prefix(4))\(color)\(secret.dropFirst(4))")
			+ Array(" ok\u{1B}[2;1H\u{1B}[Kdone".utf8)
		for split in 1 ..< message.count {
			let log: LogCollector = .init()
			var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
			await writer.write(.received(Array("\u{1B}[H\u{1B}[2Jfirst page\r\n".utf8)), at: .zero)
			await writer.write(.received(Array(message.prefix(split))), at: .zero)
			await writer.write(.received(Array(message.dropFirst(split))), at: .zero)
			await writer.write(.disconnected(.remote), at: .zero)
			let recorded: String = try log.entries.compactMap(\.text).joined()
			#expect(recorded.hasPrefix("first page\n"), "切在 \(split)")
			#expect("first page\n\(prompt)".hasPrefix(recorded), "切在 \(split)：\(recorded)")
			#expect(log.leaks(of: String(secret.prefix(4))).isEmpty, "切在 \(split)")
			#expect(log.leaks(of: String(secret.suffix(4))).isEmpty, "切在 \(split)")
		}
	}

	/// 登入時輸入的內容分兩次送、回顯也分兩段時，不論切在哪裡，之後出現帳號或密碼都擋得住。
	@Test
	private func `login input split across two sends never leaks`() async throws {
		let input: [UInt8] = .init("someuser\rhunter42\r".utf8)
		for split in 1 ..< input.count {
			let log: LogCollector = .init()
			var writer: DiagnosticLogWriter = .init(destination: log.append)
			for piece in [input.prefix(split), input.dropFirst(split)] {
				await writer.write(.sent(Array(piece)), at: .zero)
				await writer.write(.received(Array(piece)), at: .zero)
			}
			try await writer.write(.received(LogFixture.mainMenu()), at: .zero)
			for text in ["by someuser", "is hunter42", "fresh page"] {
				await writer.write(.received(Array("\u{1B}[H\u{1B}[2J\(text)".utf8)), at: .zero)
			}
			#expect(try log.entries.compactMap(\.text) == ["fresh page"], "切在 \(split)")
			for part in ["some", "user", "hunt", "er42"] {
				#expect(log.leaks(of: part).isEmpty, "切在 \(split)")
			}
		}
	}

	/// 站方只補畫有變動的字、在畫面上湊出帳號時也停記：每一段單獨看都沒有帳號。
	@Test
	private func `account completed by a partial redraw is withheld`() async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let before: Int = log.lines.count
		for piece in ["\u{1B}[H\u{1B}[2Jsomebody", "\u{1B}[1;5Huser"] {
			await writer.write(.received(Array(piece.utf8)), at: .zero)
		}
		let entries: [DiagnosticLogEntry] = try Array(log.entries.dropFirst(before))
		let events: [DiagnosticLogEntry.Event] = entries.map(\.event)
		#expect(events == [.received, .withheld])
		#expect(entries.compactMap(\.text) == ["somebody"])
	}

	/// 登入後在密碼欄打字，站方逐字回顯、按 Enter 後才回顯或整頁重畫時都停記，log 看不出打了幾個字。
	@Test(arguments: [3, 7])
	private func `masked input after login does not reveal its length`(length: Int) async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let before: Int = log.lines.count
		let prompt: String = "\u{1B}[H\u{1B}[2Jpassword: "
		let stars: String = .init(repeating: "*", count: length)
		await writer.write(.received(Array(prompt.utf8)), at: .zero)
		for _ in 0 ..< length {
			await writer.write(.sent([0x78]), at: .zero)
			await writer.write(.received([0x2A]), at: .zero)
		}
		await writer.write(.sent([0x0C]), at: .zero)
		await writer.write(.received(Array("\(prompt)\(stars)".utf8)), at: .zero)
		await writer.write(.sent([0x78, 0x0D]), at: .zero)
		await writer.write(.received(Array("\(prompt)\(stars)   \u{1B}[1;1H\u{1B}[Kdone".utf8)), at: .zero)
		let events: [DiagnosticLogEntry.Event] = try log.entries.dropFirst(before).map(\.event)
		#expect(events == [.received, .sent, .withheld, .sent, .withheld, .sent, .withheld])
	}

	/// 整頁重畫的開頭不論切在哪裡，停記都會恢復，那一頁連同一框更新的開頭標記完整記下。
	@Test(arguments: 1 ..< 18)
	private func `recording resumes when the page start is split`(length: Int) async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let page: [UInt8] = Array("\u{1B}[?2026h\u{1B}[H\u{1B}[2Jfresh page\u{1B}[?2026l".utf8)
		await writer.write(.received(Array(page.prefix(length))), at: .zero)
		await writer.write(.received(Array(page.dropFirst(length))), at: .zero)
		let entries: [DiagnosticLogEntry] = try log.entries
		let recorded: [UInt8] = entries.compactMap(\.wireBytes).flatMap { Array($0) }
		#expect(entries.compactMap(\.text).joined() == "fresh page")
		#expect(recorded == page)
	}

	/// 控制序列的結尾字母碰巧是密碼的第一個字時，內容不會被扣著。
	@Test
	private func `control sequences are not mistaken for secrets`() async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		await writer.write(.received(Array("\u{1B}[H\u{1B}[2Jpage\u{1B}[24;5H".utf8)), at: .zero)
		#expect(try log.entries.compactMap(\.text) == ["page\n"])
	}

	/// 只是碰巧與帳號開頭相同的內容，確定不是之後照原順序補寫，原始位元組一個不少。
	@Test
	private func `held content is written once it proves harmless`() async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let before: Int = log.lines.count
		await writer.write(.received(Array("\u{1B}[H\u{1B}[2Jsome".utf8)), at: .zero)
		await writer.write(.sent([0x0D]), at: .zero)
		#expect(log.lines.count == before)
		await writer.write(.received(Array("thing".utf8)), at: .zero)
		let entries: [DiagnosticLogEntry] = try Array(log.entries.dropFirst(before))
		let events: [DiagnosticLogEntry.Event] = entries.map(\.event)
		#expect(events == [.received, .sent, .received])
		#expect(entries.compactMap(\.text) == ["some", "thing"])
	}

	/// 打錯帳號、密碼留空再重來，帳號仍以主功能表為準；輸入途中改過字就推不準，登入之後一律不記。
	@Test(arguments: [
		("someusr\r\rsomeuser\rhunter42\r", true),
		("someuser\rwrongpass\rsomeuser\rhunter42\r", true),
		("someuserxxxxxxx\u{8}\u{8}\u{8}\u{8}\rhunter42\r", false),
		("someusr\u{1B}[De\rhunter42\r", false),
		("user\u{1B}OHsome\rhunter42\r", false)
	])
	private func `retried or edited login never leaks`(typed: String, isRecorded: Bool) async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log, typing: typed)
		for text in ["by SomeUser", "hunter42", "fresh page"] {
			await writer.write(.received(Array("\u{1B}[H\u{1B}[2J\(text)".utf8)), at: .zero)
		}
		#expect(log.leaks(of: "SomeUser").isEmpty)
		#expect(log.leaks(of: "hunter42").isEmpty)
		#expect(try log.entries.compactMap(\.text) == (isRecorded ? ["fresh page"] : []))
	}

	/// 登入後送出的按鍵只記類別；連續打的字併成一筆，分幾次送都看不出長度。
	@Test
	private func `sent keys are logged by category`() async throws {
		let log: LogCollector = .init()
		var writer: DiagnosticLogWriter = try await Self.loggedInWriter(log: log)
		let before: Int = log.lines.count
		let payloads: [[UInt8]] = try [
			UAO.encode("許功蓋"), [0x61], [0x7F], [0x62], [0x0D],
			[0x73, 0x0D, 0x1B, 0x4F, 0x44, 0x1B, 0x5B, 0x41, 0x0C], Array("\u{1B}[1;1R".utf8)
		]
		for payload in payloads {
			await writer.write(.sent(payload), at: .milliseconds(1234))
		}
		let lines: [String] = .init(log.lines.dropFirst(before))
		#expect(lines == [
			#"{"elapsed":1.234,"event":"sent","keys":["text"]}"#,
			#"{"elapsed":1.234,"event":"sent","keys":["enter"]}"#,
			#"{"elapsed":1.234,"event":"sent","keys":["text","enter","arrow","arrow","control"]}"#,
			#"{"elapsed":1.234,"event":"sent","keys":["other"]}"#
		])
	}
}
