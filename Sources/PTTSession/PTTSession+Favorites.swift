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

	/// 讀取「我的最愛」，照站方的順序，包含資料夾裡的項目與分隔線。
	///
	/// 只看清單，不打開文章，所以不影響已讀記錄。每一層都從主功能表重新走進去：清單畫面上看不出
	/// 現在在哪一層，從確定的起點走，某個資料夾沒進去成也不會讓後面的操作落在錯的一層。
	///
	/// - Returns: 沒有任何項目時回空的結果；有列或資料夾沒讀到時，``PTTFavorites/isComplete`` 為 `false`。
	public func favorites() async throws -> PTTFavorites {
		try beginOperation()
		defer { endOperation() }
		guard let layer: FavoriteLayer = try await readFavoriteLayer(path: [], ancestors: []) else {
			throw PTTSessionError.favoritesParseFailed
		}
		return try await favorites(from: layer, path: [], ancestors: [])
	}

	// MARK: Private

	/// 一層的所有列，以編號為鍵。
	private typealias FavoriteEntries = [Int: FavoriteListScanner.Entry]

	/// 一層讀到的列，與是不是每一列都讀到了。
	private typealias FavoriteLayer = (entries: FavoriteEntries, isComplete: Bool)

	/// 最多幾層，含最上層（站方 `include/fav.h` 的 `FAV_MAXDEPTH`）。
	private static let maximumFavoriteDepth: Int = 5

	/// 一層最多讀幾頁；站方一份最愛的看板、資料夾與分隔線合計至多 1024 項，一頁 20 列。
	private static let maximumFavoritePages: Int = 60

	/// 送鍵並等清單畫面；重取幾次仍不是我的最愛時丟錯。
	private func sendInFavorites(_ keys: [PTTKey]) async throws {
		var keys: [PTTKey] = keys
		for _ in 0 ... Self.parseRetryLimit {
			let target: PTTScreenTarget = try await performSend(
				keys,
				awaiting: [PTTTargetTable.favorites, PTTTargetTable.unconfirmedFavorites],
				timeout: Self.standardTimeout
			)
			if target == PTTTargetTable.favorites { return }
			keys = [] // 可能還沒畫完：只重取，不重送
		}
		throw PTTSessionError.favoritesUnavailable
	}

	/// 從主功能表走到指定的那一層，逐頁讀完。
	///
	/// - Parameters:
	///   - path: 從最上層開始，每一層要進的資料夾編號。
	///   - ancestors: 外面每一層的列；第一頁和其中一層的第一頁相同，就當成沒進去。
	/// - Returns: 沒進去成時回 `nil`。
	private func readFavoriteLayer(path: [Int], ancestors: [FavoriteEntries]) async throws -> FavoriteLayer? {
		// 先確認在主功能表：站方在別的選單裡，`f` 是別的功能。
		_ = try await performSend(PTTKey.mainMenuReset, awaiting: [PTTTargetTable.mainMenu], timeout: Self.standardTimeout)
		var keys: [PTTKey] = [.text("f"), .enter]
		for number in path {
			keys += [.text(String(number)), .enter, .arrowRight]
		}
		var entries: FavoriteEntries = [:]
		var next: Int = 1
		var last: Int = 0
		var failures: Int = 0
		for _ in 0 ..< Self.maximumFavoritePages * (Self.parseRetryLimit + 1) {
			try await sendInFavorites(keys + [.text(String(next)), .enter])
			keys = []
			let candidate: FavoriteListScanner.Page? = currentScreen.flatMap { FavoriteListScanner.page(in: $0) }
			let isAncestor: Bool = next == 1 && ancestors.contains { candidate?.isFirstPage(of: $0) == true }
			guard
				let page: FavoriteListScanner.Page = candidate,
				!isAncestor,
				page.entries.isEmpty || (page.firstNumber ... page.lastNumber).contains(next)
			else {
				// 認不出來，或還是前一個畫面：重取一次多半就好。
				failures += 1
				if failures <= Self.parseRetryLimit { continue }
				if entries.isEmpty { return nil }
				// 認得出來、卻一直跳不到下一個編號，就是已經到底了。
				return (entries, candidate != nil && entries.count == last)
			}
			failures = 0
			entries.merge(page.entries) { _, latest in latest }
			// 編號從 1 開始連號，讀到的列數和最後的編號不同，就是有列認不出來。
			last = page.lastNumber
			guard let number: Int = page.nextPageNumber else { return (entries, entries.count == last) }
			next = number
		}
		return (entries, false)
	}

	/// 把一層的列組成結果，遇到資料夾就進去讀。
	///
	/// - Parameters:
	///   - layer: 這一層讀到的列。
	///   - path: 從最上層走到這一層，每一層要進的資料夾編號。
	///   - ancestors: 外面每一層的列，不含這一層。
	private func favorites(
		from layer: FavoriteLayer,
		path: [Int],
		ancestors: [FavoriteEntries]
	) async throws -> PTTFavorites {
		var items: [PTTFavoriteItem] = []
		var isComplete: Bool = layer.isComplete
		for (number, entry) in layer.entries.sorted(by: { $0.key < $1.key }) {
			switch entry {
			case let .board(board):
				items.append(.board(board))
			case .separator:
				items.append(.separator)
			case let .folder(title):
				let contents: PTTFavorites? = try await folderContents(
					path: path + [number],
					ancestors: ancestors + [layer.entries]
				)
				items.append(.folder(.init(title: title, items: contents?.items ?? [])))
				if contents?.isComplete != true { isComplete = false }
			}
		}
		return .init(items: items, isComplete: isComplete)
	}

	/// 讀一個資料夾。
	///
	/// - Parameters:
	///   - path: 從最上層走到這個資料夾，每一層要進的資料夾編號。
	///   - ancestors: 外面每一層的列。
	/// - Returns: 沒進去成，或已經超過站方允許的層數時回 `nil`。
	private func folderContents(path: [Int], ancestors: [FavoriteEntries]) async throws -> PTTFavorites? {
		guard
			path.count < Self.maximumFavoriteDepth,
			let layer: FavoriteLayer = try await readFavoriteLayer(path: path, ancestors: ancestors)
		else { return nil }
		return try await favorites(from: layer, path: path, ancestors: ancestors)
	}
}
