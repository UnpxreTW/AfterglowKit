//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

extension PTTTargetTable {

	/// 在文章清單按 `v` 之後的詢問：全部未讀、全部已讀，或以游標那一篇為界。
	///
	/// 詢問出現時清單的功能列已經被清掉，不會同時命中 ``inBoard``。
	internal static let readMarkPrompt: PTTScreenTarget = .init(
		name: "設定已讀未讀記錄",
		patterns: ["設定所有文章", "前已讀後未讀"],
		outcome: .arrived
	)

	/// 站方不接受游標那一篇當界線：檔名裡沒有可用的發表時間，例如已被刪除的文章。
	///
	/// - Important: 等待時要放進目標裡，否則這句後面的「按任意鍵繼續」會被全域攔截表按掉，看不出沒有設定成。
	internal static let readMarkRefused: PTTScreenTarget = .init(
		name: "不能當已讀界線的文章",
		patterns: ["請改用其它文章設定當參考點"],
		outcome: .arrived
	)
}
