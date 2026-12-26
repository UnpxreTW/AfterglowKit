//
//  PTTBig5Codec
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - UAOEncodingError

/// 文字轉 Big5-UAO 的失敗。
public enum UAOEncodingError: Error, Equatable {

	/// 這個字在 Big5-UAO 沒有可逆的對應，例如 emoji。
	case unencodable(Unicode.Scalar)
}
