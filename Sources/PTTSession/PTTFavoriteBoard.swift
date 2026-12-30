//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - PTTFavoriteBoard

/// 「我的最愛」裡的一個看板。
///
/// 內容取自清單畫面，只有畫面上印得出來的部分：中文敘述會被站方截斷，投票中、樂透這類標籤
/// 由站方接在敘述後面，也一併在 ``title`` 裡。
public struct PTTFavoriteBoard: Equatable, Sendable {

	/// 看板名稱，可以直接用來進板。
	public let name: String

	/// 站方的看板類別（例如「綜合」）；進不去的看板沒有印，為空字串。
	public let category: String

	/// 中文敘述；進不去的看板沒有印，為空字串。
	public let title: String

	/// 有沒有新文章；站方只印有沒有，不印幾篇。
	///
	/// - Important: 使用者標記過的看板，站方把標記印在同一格、蓋掉新文章記號，這時一律是 `false`。
	public let hasUnread: Bool

	/// 目前的帳號有沒有權限進去；有權限的隱藏看板仍是 `true`。
	public let isAccessible: Bool

	/// 是不是看板群組：進去是另一份看板清單，不是文章。
	public let isGroup: Bool

	/// 逐欄建立。
	public init(
		name: String,
		category: String,
		title: String,
		hasUnread: Bool,
		isAccessible: Bool = true,
		isGroup: Bool = false
	) {
		self.name = name
		self.category = category
		self.title = title
		self.hasUnread = hasUnread
		self.isAccessible = isAccessible
		self.isGroup = isGroup
	}
}
