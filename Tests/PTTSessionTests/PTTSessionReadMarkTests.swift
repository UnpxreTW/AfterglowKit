//
//  PTTSessionTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import PTTSession
import PTTTerminal
import Testing

// MARK: - PTTSessionReadMarkTests

private final class PTTSessionReadMarkTests {

	/// 站方詢問已讀設定的畫面；清單的功能列已經清掉。
	private static let prompt: [String] = TestScreens.boardHeader + [
		"設定已讀未讀記錄 (注意: 文章設為已讀後不會再出現修改記號 '~')",
		"設定所有文章 (U)未讀 (V)已讀 (W)前已讀後未讀 (Q)取消？[Q] "
	]

	/// 站方不接受這篇當界線。
	private static let refusal: [String] = TestScreens.boardHeader + ["◆ 請改用其它文章設定當參考點 [按任意鍵繼續]"]

	/// 設定失敗的錯誤。
	private static let failure: PTTSessionError = .markAsReadFailed(board: "Test", index: 1003)

	/// 編號連號的清單，游標停在其中一列。
	///
	/// - Parameters:
	///   - numbers: 畫面上的編號。
	///   - selected: 游標停的那一篇。
	///   - cursor: 游標那一列開頭印的字。
	///   - covered: 游標記號蓋掉幾欄。
	///   - mark: 游標那一篇與更早文章的狀態記號；之後的一律未讀。
	private static func listing(
		_ numbers: ClosedRange<Int> = 1001 ... 1005,
		selecting selected: Int = 1003,
		cursor: String = ">",
		covering covered: Int = 1,
		mark: Character = "+"
	) -> [String] {
		let rows: [String] = numbers.map { number in
			let row: String = TestScreens.articleRow(index: number, mark: number > selected ? "+" : mark)
			return number == selected ? cursor + row.dropFirst(covered) : row
		}
		return TestScreens.boardHeader + rows + TestScreens.boardFooter
	}

	/// 標記已讀，依序在每次送鍵之後餵一張畫面。
	///
	/// - Parameters:
	///   - index: 當界線的文章編號。
	///   - screens: 每次送鍵之後的畫面。
	///   - isClosing: 最後會不會再送一次關掉詢問的鍵。
	/// - Returns: 每次送出的按鍵。
	@discardableResult
	private static func mark(
		through index: Int = 1003,
		answering screens: [[String]],
		thenClosing isClosing: Bool = false
	) async throws -> [[PTTKey]] {
		let harness: SessionHarness = .init()
		let task: Task<Void, any Error> = harness.run { try await $0.markArticlesAsRead(inBoard: "Test", through: index) }
		for (offset, screen) in screens.enumerated() {
			#expect(await harness.waitForSend(count: offset + 1))
			harness.yield(screen)
		}
		#expect(await harness.waitForCompletion())
		harness.finish()
		#expect(harness.sink.count == screens.count + (isClosing ? 1 : 0))
		try await task.value
		return harness.sink.batches
	}

	/// 先跳到那一篇，看到詢問才選「前已讀後未讀」，最後重取清單確認。
	@Test
	private func `boundary is set on the selected article`() async throws {
		let batches: [[PTTKey]] = try await Self.mark(
			answering: [
				TestScreens.inBoard,
				Self.listing(),
				Self.prompt,
				Self.listing(mark: " "),
				Self.listing(mark: " ")
			]
		)
		let expected: [[PTTKey]] = [
			[.text("1003"), .enter, .formFeed],
			[.text("v"), .formFeed],
			[.text("w"), .enter, .formFeed],
			[.formFeed]
		]
		#expect(Array(batches.dropFirst()) == expected)
	}

	/// 編號的前幾位被游標記號蓋掉時，照樣認得出是哪一篇；`●` 後面的欄位有沒有平移都一樣。
	@Test(arguments: [(">", 1), ("● ", 2), ("●", 2)], [123_403, 100_503, 23_403, 3])
	private func `cursor may cover leading digits`(cursor: (text: String, width: Int), index: Int) async throws {
		let numbers: ClosedRange<Int> = index - 2 ... index + 2
		let marks: [Character] = ["+", " "]
		let screens: [[String]] = marks.map { mark in
			Self.listing(numbers, selecting: index, cursor: cursor.text, covering: cursor.width, mark: mark)
		}
		_ = try await Self.mark(
			through: index,
			answering: [TestScreens.inBoard, screens[0], Self.prompt, screens[1], screens[1]]
		)
	}

	/// 編號超過最後一篇、又沒有置底文時，站方停在最後一篇；就算它剛好是指定編號的結尾，也不當成那一篇。
	@Test(arguments: [(3, 13), (1003, 11_003), (23_403, 123_403), (123_403, 223_403)], [(">", 1), ("● ", 2)])
	private func `last article is not mistaken for a longer index`(
		numbers: (last: Int, requested: Int),
		cursor: (text: String, width: Int)
	) async {
		let screen: [String] = Self.listing(
			numbers.last - 2 ... numbers.last,
			selecting: numbers.last,
			cursor: cursor.text,
			covering: cursor.width
		)
		let screens: [[String]] = [TestScreens.inBoard] + Array(repeating: screen, count: 3)
		await #expect(throws: PTTSessionError.markAsReadFailed(board: "Test", index: numbers.requested)) {
			try await Self.mark(through: numbers.requested, answering: screens)
		}
	}

	/// 跳號、叫出設定或設定之後先拿到舊畫面時會重取，不重送；舊畫面的標題像站方提示也一樣。
	@Test
	private func `late screens are fetched again`() async throws {
		let misleading: [String] = Self.listing().map { $0.replacing("測試標題", with: "請按任意鍵繼續") }
		// 詢問只清掉畫面底部，上面的文章列還在。
		let latePrompt: [String] = Array(misleading.dropLast(TestScreens.boardFooter.count)) + Array(Self.prompt.suffix(2))
		let batches: [[PTTKey]] = try await Self.mark(
			answering: [
				TestScreens.inBoard,
				Self.listing(selecting: 1001),
				Self.listing(),
				misleading,
				latePrompt,
				latePrompt,
				Self.listing(),
				Self.listing(),
				Self.listing(mark: "m")
			]
		)
		#expect(batches[2] == [.formFeed])
		#expect(batches[4] == [.formFeed])
		#expect(batches[6] == [.formFeed])
		#expect(batches[8] == [.formFeed])
	}

	/// 游標沒有停在那一篇時不叫出設定，以免用別篇當界線。
	@Test
	private func `wrong selection never opens the prompt`() async {
		let harness: SessionHarness = .init()
		let task: Task<Void, any Error> = harness.run { try await $0.markArticlesAsRead(inBoard: "Test", through: 1003) }
		// 停在前一篇、沒有游標、停在最後一篇。
		let others: [[String]] = [Self.listing(selecting: 1002), TestScreens.inBoard, Self.listing(selecting: 1005)]
		for (offset, screen) in ([TestScreens.inBoard] + others).enumerated() {
			#expect(await harness.waitForSend(count: offset + 1))
			harness.yield(screen)
		}
		#expect(await harness.waitForCompletion())
		await #expect(throws: Self.failure) { try await task.value }
		#expect(!harness.sink.batches.joined().contains(.text("v")))
		harness.finish()
	}

	/// 看板沒有文章，或站方不接受這篇當界線時丟錯。
	@Test
	private func `unusable boundary is reported`() async {
		await #expect(throws: Self.failure) {
			try await Self.mark(answering: [TestScreens.inBoard, TestScreens.emptyBoard])
		}
		await #expect(throws: Self.failure) {
			try await Self.mark(
				answering: [TestScreens.inBoard, Self.listing(), Self.prompt, Self.refusal],
				thenClosing: true
			)
		}
	}

	/// 一直看不到詢問時不送 `w`，關掉可能還開著的詢問再丟錯。
	@Test
	private func `answer is never sent without the prompt`() async {
		let harness: SessionHarness = .init()
		let task: Task<Void, any Error> = harness.run { try await $0.markArticlesAsRead(inBoard: "Test", through: 1003) }
		let screens: [[String]] = [TestScreens.inBoard] + Array(repeating: Self.listing(), count: 4)
		for (offset, screen) in screens.enumerated() {
			#expect(await harness.waitForSend(count: offset + 1))
			harness.yield(screen)
		}
		#expect(await harness.waitForCompletion())
		await #expect(throws: Self.failure) { try await task.value }
		#expect(harness.sink.count == screens.count + 1)
		#expect(harness.sink.batches.last == [.interrupt, .formFeed])
		#expect(!harness.sink.batches.joined().contains(.text("w")))
		harness.finish()
	}

	/// 設定後重取幾次仍是未讀時丟錯；四種代表未讀的記號都算。
	@Test(arguments: ["+", "#", "M", "S"] as [Character])
	private func `article left unread is reported`(mark: Character) async {
		let opening: [[String]] = [TestScreens.inBoard, Self.listing(), Self.prompt]
		let unread: [[String]] = .init(repeating: Self.listing(mark: mark), count: 4)
		await #expect(throws: Self.failure) { try await Self.mark(answering: opening + unread) }
	}

	/// 送出 `v` 或 `w` 之後被取消、或一直等不到畫面時，先關掉詢問再結束。
	@Test(arguments: [false, true], [false, true])
	private func `unanswered prompt is closed`(isPrompted: Bool, isCancelled: Bool) async {
		let harness: SessionHarness = .init()
		let task: Task<Void, any Error> = harness.run { try await $0.markArticlesAsRead(inBoard: "Test", through: 1003) }
		let screens: [[String]] = [TestScreens.inBoard, Self.listing()] + (isPrompted ? [Self.prompt] : [])
		for (offset, screen) in screens.enumerated() {
			#expect(await harness.waitForSend(count: offset + 1))
			harness.yield(screen)
		}
		#expect(await harness.waitForSend(count: screens.count + 1))
		if isCancelled { task.cancel() }
		#expect(await harness.waitForCompletion())
		#expect(harness.sink.count == screens.count + 2)
		#expect(harness.sink.batches.last == [.interrupt, .formFeed])
		if isCancelled {
			await #expect(throws: CancellationError.self) { try await task.value }
		} else {
			await #expect(throws: PTTSessionError.timedOut) { try await task.value }
		}
		harness.finish()
	}

	/// 站方跳號欄位放不下的編號不送出。
	@Test(arguments: [0, PTTSession.maximumStartingIndex + 1])
	private func `index out of range is refused`(index: Int) async {
		await #expect(throws: PTTSessionError.invalidIndexRange) { try await Self.mark(through: index, answering: []) }
	}
}
