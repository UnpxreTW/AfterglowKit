//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - LoginSecrets

/// 不能寫進 log 的帳號與密碼，只留在記憶體裡比對用。
///
/// 登入時輸入的每一行都算，不分哪一行是帳號、哪一行是密碼：打錯重來時順序會變，猜錯就會漏。
/// 帳號另外以主功能表顯示的為準。比對一律不分大小寫，站方顯示的是註冊時的寫法。
internal struct LoginSecrets {

	// MARK: Lifecycle

	/// 一行都還沒輸入。
	internal init() {}

	// MARK: Internal

	/// 知不知道要擋什麼：不知道時，登入之後的內容一律不能記。
	internal var isComplete: Bool { hasAccount && !isUncertain }

	/// 記下登入期間送出的按鍵。
	internal mutating func take(_ keys: [SentKey]) {
		for key in keys {
			switch key {
			case let .text(bytes):
				line += bytes
			case .enter:
				finishLine()
			case .redraw:
				break
			case .erase, .arrow, .control, .other:
				// 改過的內容推不準：站方對超出長度的字、游標位置各有處理方式。
				if !line.allSatisfy({ $0 == Self.space }) { isUncertain = true }
			}
		}
	}

	/// 從主功能表的「我是 帳號」取得帳號；找不到就當成不知道要擋什麼。
	internal mutating func takeAccount(fromMainMenu text: String) {
		guard let label: Range<String.Index> = text.ranges(of: "我是").last else { return }
		let account: [UInt8] = text[label.upperBound...]
			.utf8
			.map(Self.lowercased)
			.drop { $0 == Self.space }
			.prefix { (0x61 ... 0x7A).contains($0) || (0x30 ... 0x39).contains($0) }
			.map(\.self)
		guard account.count > 1 else { return }
		secrets.append(account)
		hasAccount = true
	}

	/// 帳號或密碼有沒有出現在這段內容裡。
	internal func appear(in bytes: some Sequence<UInt8>) -> Bool {
		let lowercased: [UInt8] = bytes.map(Self.lowercased)
		return secrets.contains { lowercased.contains($0) }
	}

	/// 這段內容的結尾是不是帳號或密碼的開頭，接下來可能補成完整的。
	internal func mayBegin(atEndOf text: String) -> Bool {
		let lowercased: [UInt8] = text.utf8.map(Self.lowercased)
		return secrets.contains { secret in
			(1 ..< secret.count).contains { lowercased.suffix($0).elementsEqual(secret.prefix($0)) }
		}
	}

	// MARK: Private

	/// 半形空白。
	private static let space: UInt8 = 0x20

	/// 每一行只比對前幾個字：站方會截斷太長的密碼，截斷後的寫法也要擋得住。
	private static let comparedLength: Int = 8

	/// 英文字母轉小寫，其餘不變。
	private static func lowercased(_ byte: UInt8) -> UInt8 {
		(0x41 ... 0x5A).contains(byte) ? byte + 0x20 : byte
	}

	/// 要擋的內容，一律小寫。
	private var secrets: [[UInt8]] = []

	/// 還沒按 Enter 的這一行。
	private var line: [UInt8] = []

	/// 已經從主功能表取得帳號。
	private var hasAccount: Bool = false

	/// 有一行推不出最後送出的內容。
	private var isUncertain: Bool = false

	/// 收下一行；只有一個字的行是回答站方的詢問（例如 `y`），不算。
	private mutating func finishLine() {
		var typed: ArraySlice<UInt8> = line.drop { $0 == Self.space }
		while typed.last == Self.space {
			typed.removeLast()
		}
		line = []
		guard typed.count > 1 else { return }
		if !typed.allSatisfy({ (0x20 ... 0x7E).contains($0) }) { isUncertain = true }
		secrets.append(typed.prefix(Self.comparedLength).map(Self.lowercased))
	}
}
