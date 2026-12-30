//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

extension PTTTargetTable {

	/// 「我的最愛」清單，任何一層資料夾都是這個畫面。
	///
	/// 站方在這份清單與全部看板的清單用同一個標題，只有「增加看板」這個功能是我的最愛才有。
	internal static let favorites: PTTScreenTarget = .init(
		name: "我的最愛",
		patterns: ["【看板列表】", "增加看板"],
		outcome: .arrived
	)

	/// 有清單的標題、還沒看到「增加看板」：可能只是還沒畫完，也可能站方列的不是我的最愛。
	///
	/// - Important: 讀我的最愛時要放在等待的目標裡，否則全域攔截表會把這個畫面推回主功能表。
	internal static let unconfirmedFavorites: PTTScreenTarget = .init(
		name: "看板列表（未確認是我的最愛）",
		patterns: ["【看板列表】"],
		outcome: .arrived
	)
}
