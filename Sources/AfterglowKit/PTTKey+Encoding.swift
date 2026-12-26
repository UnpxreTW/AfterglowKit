//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTBig5Codec
import PTTSession

extension PTTKey {

	/// 站方收的位元組：文字轉成 Big5-UAO，其餘按鍵取固定的控制序列。
	///
	/// - Throws: 文字裡有字沒有可逆的對應時，丟 `UAOEncodingError`。
	internal func encoded() throws -> [UInt8] {
		if case let .text(text) = self { return try UAO.encode(text) }
		guard let controlBytes else { preconditionFailure("文字以外的按鍵都有固定的控制序列") }
		return controlBytes
	}
}
