//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTTerminal

// MARK: - FavoriteListScanner

/// 把「我的最愛」清單畫面判讀成一列一列的項目。
///
/// 版面取自站方原始碼印出每一列的格式（https://github.com/ptt/pttbbs 的 `mbbsd/board.c`：
/// `brdlist_renderer()`、`brdlist_folder()`、`brdlist_separator()`、`brdlist_hidden()`）。
///
/// 照文字的先後切，不照固定的欄切：新文章記號 `ˇ`、類別後的 `◎` 站方都當兩欄，終端機只給一欄，
/// 後面的欄位會不會跟著平移，要看站方這次是連著印還是重新定位，欄號因此不可靠。
internal enum FavoriteListScanner {

	// MARK: Internal

	/// 一列的內容；資料夾只有名稱，裡面的項目要進去才讀得到。
	internal enum Entry: Equatable {

		/// 看板。
		case board(PTTFavoriteBoard)

		/// 資料夾名稱。
		case folder(String)

		/// 分隔線。
		case separator

		/// 認出是哪一項用的名稱；不含新文章記號，它隨時會變。
		internal var label: String {
			switch self {
			case let .board(board): "看板 \(board.name)"
			case let .folder(title): "資料夾 \(title)"
			case .separator: "分隔線"
			}
		}
	}

	/// 一張清單畫面。
	internal struct Page: Equatable {

		/// 認得出來的列，以站方印的編號為鍵。
		internal let entries: [Int: Entry]

		/// 第一列的編號；空資料夾為 0。
		internal let firstNumber: Int

		/// 最後一列的編號，不論那一列認不認得出來；空資料夾為 0。
		internal let lastNumber: Int

		/// 下一頁第一列的編號；確定沒有下一頁時為 `nil`。
		internal let nextPageNumber: Int?

		/// 是不是這份清單的第一頁；不比新文章記號。沒有任何列的一頁不算。
		internal func isFirstPage(of list: [Int: Entry]) -> Bool {
			let firstPage: [Int: Entry] = list.filter { $0.key <= FavoriteListScanner.rowCount }
			return !entries.isEmpty && entries.mapValues(\.label) == firstPage.mapValues(\.label)
		}
	}

	/// 判讀整張畫面；空資料夾回沒有任何列的一頁。
	///
	/// - Returns: 還沒畫完、編號沒有連號，或一列都認不出來時回 `nil`，由呼叫端重取畫面。
	internal static func page(in screen: PTTScreen) -> Page? {
		let lines: [String] = PTTScreenText.lines(of: screen)
		// 站方由上往下畫，最後一列的功能列出現才算畫完。
		guard let footer: String = lines.last, !footer.isEmpty else { return nil }
		let rows: [String] = .init(lines.dropFirst(headerLineCount).dropLast(footerLineCount))
		let numbered: [Row] = rows.enumerated().compactMap { offset, row in
			numberedEntry(in: row).map { .init(offset: offset, number: $0.number, entry: $0.entry) }
		}
		guard let first: Int = numbered.first.map({ $0.number - $0.offset }) else {
			let isEmptyFolder: Bool = rows.first.map(PTTScreenText.trimmed)?.hasPrefix(emptyFolderNotice) == true
			return isEmptyFolder ? .init(entries: [:], firstNumber: 0, lastNumber: 0, nextPageNumber: nil) : nil
		}
		// 剛進清單時站方這一欄印的是編號，同一頁一定連號；對不起來就是混進了別頁留下來的列。
		guard numbered.allSatisfy({ $0.number == first + $0.offset }) else { return nil }
		let entries: [Int: Entry] = .init(uniqueKeysWithValues: numbered.map { ($0.number, $0.entry) })
		let lastOffset: Int = rows.lastIndex { !$0.isEmpty } ?? 0
		// 剛被刪掉的看板會留下一列空白，所以差一列就滿的也當成可能還有。
		return .init(
			entries: entries,
			firstNumber: first,
			lastNumber: first + lastOffset,
			nextPageNumber: lastOffset >= rowCount - 2 ? first + rowCount : nil
		)
	}

	// MARK: Private

	/// 判讀出來的一列。
	private struct Row {

		/// 在畫面上是第幾列，從 0 數起。
		fileprivate let offset: Int

		/// 站方印的編號。
		fileprivate let number: Int

		/// 這一列的內容。
		fileprivate let entry: Entry
	}

	/// 表頭列數。
	private static let headerLineCount: Int = 3

	/// 底部功能列的列數。
	private static let footerLineCount: Int = 1

	/// 一頁最多幾列。
	private static let rowCount: Int = PTTTerminal.rows - headerLineCount - footerLineCount

	/// 敘述欄的寬度，以站方的欄計。
	private static let titleWidth: Int = 34

	/// 空資料夾時站方印的字；沒有基本權限的帳號看到的是另一句，不在這裡認。
	private static let emptyFolderNotice: String = "--- 空目錄"

	/// 有新文章的記號。
	private static let unreadMark: Character = "ˇ"

	/// 類別後面的符號：一般看板、看板群組、看板連結。
	private static let boardSymbols: Set<Character> = ["◎", "Σ", "＠"]

	/// 看板群組的符號。
	private static let groupSymbol: Character = "Σ"

	/// 進不去的看板印在類別欄的字。
	private static let inaccessibleMarks: [String] = ["[隱板]", "[禁入]"]

	/// 判讀一列；沒有編號、或編號後面不是任何一種項目時回 `nil`。
	private static func numberedEntry(in line: String) -> (number: Int, entry: Entry)? {
		let fromNumber: Substring = line.drop { !isDigit($0) }
		let digits: Substring = fromNumber.prefix(while: isDigit)
		// 編號前面只會有空白與游標記號。
		guard
			line.prefix(while: { !isDigit($0) }).allSatisfy({ $0 == " " || $0 == ">" || $0 == "●" }),
			let number: Int = .init(digits)
		else { return nil }
		// 編號後面緊接一個字：看板的隱藏狀態，或空白。
		let marked: Substring = fromNumber.dropFirst(digits.count + 1).drop { $0 == " " }
		let hasUnread: Bool = marked.first == unreadMark
		let isTagged: Bool = marked.hasPrefix("D ")
		let content: Substring = marked.dropFirst(hasUnread || isTagged ? 1 : 0).drop { $0 == " " }
		if content.hasPrefix("------------") { return (number, .separator) }
		if content.hasPrefix("MyFavFolder"), let mark: Substring.Index = content.firstIndex(of: "□") {
			return (number, .folder(PTTScreenText.trimmed(String(content[content.index(after: mark)...]))))
		}
		return board(in: content, hasUnread: hasUnread).map { (number, .board($0)) }
	}

	/// 判讀看板那一列編號之後的部分：板名、類別、符號、敘述，後面的人氣與板主不取。
	private static func board(in content: Substring, hasUnread: Bool) -> PTTFavoriteBoard? {
		let name: String = .init(content.prefix { $0 != " " })
		guard BoardName.isValid(name) else { return nil }
		let rest: Substring = content.dropFirst(name.count).drop { $0 == " " }
		if inaccessibleMarks.contains(where: { rest.hasPrefix($0) }) {
			return .init(name: name, category: "", title: "", hasUnread: false, isAccessible: false)
		}
		guard let symbol: Substring.Index = rest.firstIndex(where: { boardSymbols.contains($0) }) else { return nil }
		let title: Substring = rest[rest.index(after: symbol)...]
		// 符號後面重新定位時會多空出一格，那一格不佔敘述的寬度。
		// 敘述自己以空白開頭時分不出來，會多收一欄；少收會切掉最後一個字，所以取前者。
		let width: Int = title.first == " " ? titleWidth + 1 : titleWidth
		return .init(
			name: name,
			category: PTTScreenText.trimmed(String(rest[..<symbol])),
			title: PTTScreenText.trimmed(prefix(of: title, width: width)),
			hasUnread: hasUnread,
			isGroup: rest[symbol] == groupSymbol
		)
	}

	/// 取前面幾欄的文字；站方把 ASCII 以外的字都當兩欄。
	private static func prefix(of text: Substring, width: Int) -> String {
		var remaining: Int = width
		return String(text.prefix { character in
			remaining -= character.isASCII ? 1 : 2
			return remaining >= 0
		})
	}

	/// ASCII 數字。
	private static func isDigit(_ character: Character) -> Bool {
		character.isASCII && character.isNumber
	}
}
