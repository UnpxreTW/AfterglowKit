//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import Foundation

// MARK: - DiagnosticLogEntry

/// 診斷 log 的一行：一件事一個 JSON 物件，沒有值的欄位不寫出來。
///
/// 欄位依名稱排序輸出，時間與事件種類因此固定在行首，不解析也能直接閱讀與搜尋。
internal struct DiagnosticLogEntry: Codable, Equatable {

	/// 事件種類。
	internal enum Event: String, Codable {

		/// 連線建立完成。
		case connected

		/// 收到一段資料；內容在 ``text`` 與 ``wireBytes``。
		case received

		/// 收到資料但不記內容：正在登入，或畫面上有帳號、密碼。連續多段只記一次。
		case withheld

		/// 認出是哪個畫面；名稱在 ``DiagnosticLogEntry/screen``，同一個畫面不重複記。
		case screen

		/// 送出按鍵；類別在 ``keys``。
		case sent

		/// 發生錯誤；說明在 ``reason``。
		case failed

		/// 連線結束；原因在 ``reason``。
		case disconnected
	}

	/// 連線結束的原因。
	internal enum DisconnectCause: String {

		/// 我方關閉。
		case local

		/// 站方結束連線。
		case remote

		/// 讀取時發生錯誤；錯誤本身另記一行 ``Event/failed``。
		case failure
	}

	/// 從開始連線起算的秒數，取到毫秒。
	internal var elapsed: TimeInterval

	/// 事件種類。
	internal var event: Event

	/// 送出的按鍵類別，依送出順序。
	internal var keys: [SentKey.Category]?

	/// 錯誤說明，或連線結束的原因。
	internal var reason: String?

	/// 認出的畫面名稱。
	internal var screen: String?

	/// 收到的文字：已轉碼、去掉控制序列，給人看的。
	internal var text: String?

	/// 收到的原始位元組（JSON 裡是 base64），重播用。
	internal var wireBytes: Data?
}
