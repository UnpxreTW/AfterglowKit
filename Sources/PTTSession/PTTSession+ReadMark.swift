//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTTerminal

extension PTTSession {

	// MARK: Public

	/// 把看板裡到某一篇為止的文章標成已讀，包含那一篇。
	///
	/// 走的是站方文章清單的 `v`：站方以那一篇的發表時間為界，更早的一律算已讀，更晚的一律算未讀。
	///
	/// - Important: 那一篇之後的文章會變成未讀，先前看過的也一樣。要保留看過的記錄，就選看過的文章裡最新的一篇。
	///
	/// - Note: 站方的已讀記錄服務連不上時，會把所有文章都當成已讀；標記並標成解決、或貼上待處理標籤的文章，
	///   狀態記號看不出是不是已讀。這兩種情況確認不出有沒有設定成功。
	///
	/// - Parameters:
	///   - board: 看板名稱。
	///   - index: 當界線的文章編號，從 1 到 ``maximumStartingIndex``；七位數的編號在站方的清單上印不完整，
	///     認不出是哪一篇，會丟錯。
	/// - Throws: 找不到那一篇、站方不接受它當界線，或設定後它仍是未讀時，丟
	///   ``PTTSessionError/markAsReadFailed(board:index:)``；編號超出範圍時丟 ``PTTSessionError/invalidIndexRange``。
	public func markArticlesAsRead(inBoard board: String, through index: Int) async throws {
		try beginOperation()
		defer { endOperation() }
		guard (1 ... Self.maximumStartingIndex).contains(index) else { throw PTTSessionError.invalidIndexRange }
		let failure: PTTSessionError = .markAsReadFailed(board: board, index: index)
		try await goToBoard(board)
		// 站方以游標那一篇為界；先確認游標真的停在那裡，編號超過最後一篇時站方會停在別篇。
		let isReady: Bool = try await waitForSelection([.text(String(index)), .enter]) { $0.isAt(index) }
		guard isReady else { throw failure }
		try await answerReadMarkPrompt(orThrow: failure)
		let isRead: Bool = try await waitForSelection([]) { $0.isAt(index) && !$0.isUnread }
		guard isRead else { throw failure }
	}

	// MARK: Private

	/// 文章清單上游標停的那一列。
	private struct SelectedRow {

		/// 找出游標那一列；沒有游標，或游標停在沒有編號的置底文時回 `nil`。
		fileprivate init?(in screen: PTTScreen) {
			let rows: [String] = screen.rows
				.dropFirst(ArticleListingScanner.headerLineCount)
				.dropLast(ArticleListingScanner.footerLineCount)
				.map { PTTScreenText.text(of: $0, in: Self.columns) }
			let widths: [Int?] = rows.map { row in row.first.flatMap { Self.cursorWidths[$0] } }
			guard
				let offset: Int = widths.firstIndex(where: { $0 != nil }),
				let cursorWidth: Int = widths[offset]
			else { return nil }
			// 站方把 `●` 當兩欄、終端機只給一欄，後面可能跟著平移，所以照文字的先後切，不照欄號。
			let row: Substring = rows[offset].dropFirst()
			let digits: Substring = Self.number(in: row)
			guard !digits.isEmpty else { return nil }
			self.cursorWidth = cursorWidth
			self.digits = digits
			self.mark = row[digits.endIndex...].dropFirst().first.flatMap { PTTArticleMark(rawValue: $0) }
			self.neighbors = (
				previous: offset > 0 ? Self.number(in: rows[offset - 1][...]) : "",
				next: offset + 1 < rows.count ? Self.number(in: rows[offset + 1][...]) : ""
			)
		}

		/// 狀態記號是不是代表未讀。
		fileprivate var isUnread: Bool { mark.map(Self.unreadMarks.contains) == true }

		/// 是不是指定的那一篇。
		///
		/// 看得到的編號比指定的短，可能是前幾位被游標記號蓋掉，也可能是編號超過最後一篇、
		/// 站方停在最後一篇（沒有置底文時）。
		/// 只有編號長到碰得到游標、而且相鄰的列也對得上時，才當成被蓋掉。
		fileprivate func isAt(_ index: Int) -> Bool {
			let expected: String = .init(index)
			if digits == expected { return true }
			let isCovered: Bool = digits.count >= Self.numberWidth - cursorWidth
				&& expected.count - digits.count <= cursorWidth
				&& expected.hasSuffix(digits)
			return isCovered && (neighbors.previous == String(index - 1) || neighbors.next == String(index + 1))
		}

		/// 站方的兩種游標記號，與它們在站方的版面上蓋掉幾欄。
		private static let cursorWidths: [Character: Int] = [">": 1, "●": 2]

		/// 編號欄的欄數。
		private static let numberWidth: Int = 7

		/// 編號與狀態記號所在的欄。
		private static let columns: Range<Int> = 0 ..< 10

		/// 代表未讀的狀態記號。
		private static let unreadMarks: Set<PTTArticleMark> = [.unread, .unreadDigest, .markedUnread, .solvedUnread]

		/// 一列開頭的編號；開頭不是編號時回空字串。
		private static func number(in row: Substring) -> Substring {
			row.drop { $0 == " " }.prefix { $0.isASCII && $0.isNumber }
		}

		/// 游標記號蓋掉幾欄。
		private let cursorWidth: Int

		/// 看得到的編號，留著開頭的零。
		private let digits: Substring

		/// 狀態記號。
		private let mark: PTTArticleMark?

		/// 上下兩列的編號；沒有編號時為空字串。
		private let neighbors: (previous: Substring, next: Substring)
	}

	/// 送鍵並等文章清單，直到游標那一列符合條件。
	///
	/// - Parameters:
	///   - keys: 要送的鍵；只送一次，重取時不重送。
	///   - isExpected: 游標那一列要符合的條件。
	/// - Returns: 重取幾次仍不符合，或看板沒有文章時回 `false`。
	private func waitForSelection(
		_ keys: [PTTKey],
		until isExpected: (SelectedRow) -> Bool
	) async throws -> Bool {
		var keys: [PTTKey] = keys
		for _ in 0 ... Self.parseRetryLimit {
			let target: PTTScreenTarget = try await performSend(
				keys,
				awaiting: [PTTTargetTable.emptyBoard, PTTTargetTable.inBoard],
				timeout: Self.standardTimeout
			)
			if target == PTTTargetTable.emptyBoard { return false }
			if let row: SelectedRow = currentScreen.flatMap(SelectedRow.init(in:)), isExpected(row) { return true }
			keys = []
		}
		return false
	}

	/// 送鍵並等畫面，還是上一步的畫面就重取。
	///
	/// - Parameters:
	///   - keys: 要送的鍵；只送一次，重取時不重送。
	///   - targets: 這一步要等的畫面。
	///   - previous: 上一步的畫面。晚到的那一張也要認得，否則裡面的文章標題可能剛好命中全域攔截表。
	/// - Returns: 重取幾次仍是上一步的畫面時回 `nil`。
	private func send(
		_ keys: [PTTKey],
		awaiting targets: [PTTScreenTarget],
		leaving previous: PTTScreenTarget
	) async throws -> PTTScreenTarget? {
		var keys: [PTTKey] = keys
		for _ in 0 ... Self.parseRetryLimit {
			let target: PTTScreenTarget = try await performSend(
				keys,
				awaiting: targets + [previous],
				timeout: Self.standardTimeout
			)
			if target != previous { return target }
			keys = []
		}
		return nil
	}

	/// 叫出已讀設定，選「前已讀後未讀」。
	///
	/// 看到詢問才送 `w`：在文章清單上，`w` 是傳訊息給作者。
	///
	/// - Parameter failure: 沒看到詢問，或站方不接受游標那一篇當界線時丟的錯。
	private func answerReadMarkPrompt(orThrow failure: PTTSessionError) async throws {
		let prompt: PTTScreenTarget = PTTTargetTable.readMarkPrompt
		let list: PTTScreenTarget = PTTTargetTable.inBoard
		do {
			guard try await send([.text("v")], awaiting: [prompt], leaving: list) != nil else { throw failure }
			let answered: PTTScreenTarget? = try await send(
				[.text("w"), .enter],
				awaiting: [PTTTargetTable.readMarkRefused, list],
				leaving: prompt
			)
			guard answered == list else { throw failure }
		} catch {
			// 詢問可能還開著，會把下一個操作的按鍵吃掉；用新的 Task 送，這個操作被取消時也送得出去。
			// 送出前照樣要過節流閘，剛遇到資源上限時會等到退避結束；送不出去代表連線已經斷了，詢問也跟著消失。
			await Task { _ = try? await sendKeys([.interrupt]) }.value
			throw error
		}
	}
}
