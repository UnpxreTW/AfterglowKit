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

// MARK: - FavoriteListScannerTests

private final class FavoriteListScannerTests {

	/// 判讀清單列組成的一頁。
	private static func entries(_ rows: [String]) -> [Int: FavoriteListScanner.Entry]? {
		FavoriteListScanner.page(in: makeScreen(FavoriteScreens.page(rows)))?.entries
	}

	/// 看板、群組、資料夾、分隔線與進不去的看板各自認得出來，新文章記號也是。
	@Test
	private func `every kind of row is recognised`() throws {
		let entries: [Int: FavoriteListScanner.Entry] = try #require(Self.entries([
			"●     1 ˇGossiping     綜合 ◎[八卦] 今天也要快樂                  爆!SomeMod",
			"      2   C_Chat       閒談 ◎[希洽] 養成好習慣                 56 ",
			"      3   ------------      ------------------------------------------",
			"      4   MyFavFolder  目錄 □科技",
			"      5X  SecretBoard  [隱板]  <目前無法進入此看板>",
			"      6   LiveGroup    群組 Σ 直播看板",
			"      7 D Tagged       測試 ◎ 被標記的看板"
		]))
		#expect(entries == [
			1: .board(.init(name: "Gossiping", category: "綜合", title: "[八卦] 今天也要快樂", hasUnread: true)),
			2: .board(.init(name: "C_Chat", category: "閒談", title: "[希洽] 養成好習慣", hasUnread: false)),
			3: .separator,
			4: .folder("科技"),
			5: .board(.init(name: "SecretBoard", category: "", title: "", hasUnread: false, isAccessible: false)),
			6: .board(.init(name: "LiveGroup", category: "群組", title: "直播看板", hasUnread: false, isGroup: true)),
			7: .board(.init(name: "Tagged", category: "測試", title: "被標記的看板", hasUnread: false))
		])
	}

	/// 敘述印滿整欄時不會把後面的人氣與板主收進來；兩個記號讓後面的欄位平移或沒有平移，結果都一樣。
	@Test(arguments: ["", " "], ["", " "])
	private func `title stops at its column`(shift: String, titleShift: String) throws {
		let title: String = "一二三四五六七八九十甲乙丙丁戊己庚"
		let row: String = "      1 ˇ\(shift)Test         測試 ◎\(titleShift)\(title)99 SomeMod"
		let entry: FavoriteListScanner.Entry = try #require(Self.entries([row])?[1])
		#expect(entry == .board(.init(name: "Test", category: "測試", title: title, hasUnread: true)))
	}

	/// 板名寫滿十二個字、敘述裡也有同樣的符號時照樣切對。
	@Test
	private func `longest name and symbol in title`() {
		let entry: FavoriteListScanner.Entry? = Self.entries(["      1   ABCDEFGHIJKL 測試 ◎◎敘述◎"])?[1]
		#expect(entry == .board(.init(name: "ABCDEFGHIJKL", category: "測試", title: "◎敘述◎", hasUnread: false)))
	}

	/// 認不出來的列略過、編號留下空缺；編號沒有連號的畫面不採用。
	@Test
	private func `unreadable rows and pages`() {
		let gap: [Int: FavoriteListScanner.Entry]? = Self.entries([
			"      1   Alpha        測試 ◎ 甲",
			"      2   亂碼",
			"      3   Gamma        測試 ◎ 丙"
		])
		#expect(gap?.keys.sorted() == [1, 3])
		#expect(Self.entries((1 ... 5).map { "      \($0 * 2)   Board\($0)       測試 ◎ 甲" }) == nil)
		#expect(Self.entries(["亂碼"]) == nil)
		// 最後兩列還是上一頁的內容。
		let mixed: [String] = (21 ... 38).map { FavoriteScreens.board($0, "Board\($0)") }
			+ (19 ... 20).map { FavoriteScreens.board($0, "Board\($0)") }
		#expect(Self.entries(mixed) == nil)
	}

	/// 功能列還沒畫出來的畫面不採用；空資料夾是沒有任何列的一頁。
	@Test
	private func `unfinished screen and empty folder`() {
		let unfinished: [String] = FavoriteScreens.page(["      1   Alpha        測試 ◎ 甲"]).dropLast() + [""]
		#expect(FavoriteListScanner.page(in: makeScreen(unfinished)) == nil)
		let empty: FavoriteListScanner.Page? = FavoriteListScanner.page(in: makeScreen(FavoriteScreens.empty))
		#expect(empty == .init(entries: [:], firstNumber: 0, lastNumber: 0, nextPageNumber: nil))
	}

	/// 資料夾名稱裡有站方空資料夾的那句話，不會讓整頁被當成空的。
	@Test
	private func `empty folder notice inside a name is not a notice`() {
		#expect(Self.entries([FavoriteScreens.folder(1, "--- 空目錄")]) == [1: .folder("--- 空目錄")])
	}

	/// 最後一列認不出來也算進最後的編號；只差一列就滿時，也當成後面可能還有。
	@Test(arguments: [(2, nil), (18, nil), (19, 21), (20, 21)] as [(Int, Int?)])
	private func `last number counts unreadable rows`(count: Int, nextPageNumber: Int?) throws {
		let rows: [String] = (1 ..< count).map { FavoriteScreens.board($0, "Board\($0)") } + ["      \(count)   亂碼"]
		let screen: PTTScreen = makeScreen(FavoriteScreens.page(rows))
		let page: FavoriteListScanner.Page = try #require(FavoriteListScanner.page(in: screen))
		#expect(page.entries.count == count - 1)
		#expect(page.lastNumber == count)
		#expect(page.nextPageNumber == nextPageNumber)
	}
}
