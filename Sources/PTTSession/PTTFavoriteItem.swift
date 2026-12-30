//
//  PTTSession
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - PTTFavoriteItem

/// 「我的最愛」清單上的一列。
public enum PTTFavoriteItem: Equatable, Sendable {

	/// 看板。
	case board(PTTFavoriteBoard)

	/// 資料夾，連同裡面的項目。
	case folder(PTTFavoriteFolder)

	/// 使用者自己加的分隔線。
	case separator
}
