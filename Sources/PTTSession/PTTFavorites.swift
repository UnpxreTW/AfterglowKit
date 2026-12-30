//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - PTTFavorites

/// 「我的最愛」的讀取結果。
public struct PTTFavorites: Equatable, Sendable {

	/// 最上層的項目，依站方的順序；沒有任何項目時為空。
	public let items: [PTTFavoriteItem]

	/// 是不是每一列、每個資料夾都讀到了。
	///
	/// `false` 時 ``items`` 仍是讀到的部分：可能少了認不出來的列，或有資料夾沒讀到、項目是空的。
	///
	/// - Note: 資料夾的第一頁和外面某一層的第一頁相同時也算沒讀到，因為畫面上分不出是不是真的進去了。
	///   清單最後的列剛好在這時被刪除、只留下空白時分不出來，仍算讀到。
	public let isComplete: Bool

	/// 逐欄建立。
	public init(items: [PTTFavoriteItem], isComplete: Bool) {
		self.items = items
		self.isComplete = isComplete
	}
}
