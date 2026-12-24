//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - PTTEngineError

/// ``PTTEngine`` 自己的使用順序錯誤；連線過程的失敗原因由連線層原樣丟出、不包進這裡。
public enum PTTEngineError: Error, Equatable {

	/// 已經在連線中或已連上，不重複連線。
	case alreadyConnected

	/// 還沒連上就送資料。
	case notConnected

	/// 引擎已結束（主動關閉、站方斷線，或因配額讓位）；要重新連線請建立新的引擎。
	case closed
}
