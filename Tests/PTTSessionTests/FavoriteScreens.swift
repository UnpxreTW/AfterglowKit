//
//  PTTSessionTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - FavoriteScreens

/// 測試用的「我的最愛」畫面。
internal enum FavoriteScreens {

	/// 沒有任何項目的資料夾。
	internal static let empty: [String] = page(["          --- 空目錄，請按 a 新增或用 y 列出全部看板後按 z 增刪 ---"])

	/// 沒有基本權限的帳號看到的清單：功能列沒有「增加看板」。
	internal static let withoutPermission: [String] = page([board(1, "Alpha")]).dropLast() + [" 看板列表  (s)找看板"]

	/// 表頭、指定的列、底部功能列組成一頁；列數不足補空白。
	internal static func page(_ rows: [String]) -> [String] {
		[
			"【看板列表】              批踢踢實業坊                      看板《Test》",
			"[←]回上層 [→]進入 [/]搜尋 [h]求助",
			"   編號   看  板       類別   中   文   敘   述               人氣 板   主"
		] + rows + Array(repeating: "", count: 20 - rows.count) + [" 我的最愛  (a)增加看板 (d)刪除 (v)已讀/未讀"]
	}

	/// 一列看板。
	internal static func board(_ number: Int, _ name: String) -> String {
		"\(padded(number))   \(name)\(String(repeating: " ", count: 13 - name.count))測試 ◎ 敘述"
	}

	/// 一列資料夾。
	internal static func folder(_ number: Int, _ title: String) -> String {
		"\(padded(number))   MyFavFolder  目錄 □\(title)"
	}

	/// 一列分隔線。
	internal static func separator(_ number: Int) -> String {
		"\(padded(number))   ------------      ------------------------------------------"
	}

	/// 編號靠右對齊七欄。
	private static func padded(_ number: Int) -> String {
		String(repeating: " ", count: 7 - "\(number)".count) + "\(number)"
	}
}
