//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - PTTFavoriteFolder

/// 「我的最愛」裡的一個資料夾；站方允許資料夾裡再放資料夾。
public struct PTTFavoriteFolder: Equatable, Sendable {

	/// 資料夾名稱。
	public let title: String

	/// 資料夾裡的項目，依站方的順序。
	public let items: [PTTFavoriteItem]

	/// 逐欄建立。
	public init(title: String, items: [PTTFavoriteItem]) {
		self.title = title
		self.items = items
	}
}
