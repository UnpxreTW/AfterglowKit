//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

// MARK: - SentKey

/// 從送出的位元組認出的按鍵。
///
/// 只用來分類與找出登入時輸入的帳號密碼；帶著內容的 ``text(_:)`` 不寫進 log，log 只寫 ``Category``。
internal enum SentKey: Equatable {

	/// 一段連續的文字。
	case text([UInt8])

	/// 退格或刪除。
	case erase

	/// Enter。
	case enter

	/// 方向鍵。
	case arrow

	/// Ctrl 組合。
	case control(UInt8)

	/// 其餘完整的控制序列，例如終端機對站方查詢的回覆。
	case other

	// MARK: Internal

	/// 寫進 log 的按鍵類別。
	internal enum Category: String, Codable {

		/// 文字，含打字途中的退格；連續輸入只記一次，看不出長度。
		case text

		/// Enter。
		case enter

		/// 方向鍵。
		case arrow

		/// Ctrl 組合。
		case control

		/// 其餘控制序列。
		case other

		/// 登入期間送出的任何內容。
		case loginInput
	}

	/// Ctrl+L：要求站方重畫。
	internal static let redraw: SentKey = .control(0x0C)

	/// 把送出的位元組拆成按鍵。
	///
	/// 認不出來的控制序列當成文字：送出文字就算開始登入，之後收到的內容不記，最保守。
	internal static func parse(_ bytes: [UInt8]) -> [SentKey] {
		var keys: [SentKey] = []
		var rest: ArraySlice<UInt8> = bytes[...]
		while let byte: UInt8 = rest.first {
			if let (key, length): (SentKey, Int) = escapeSequence(at: rest) {
				keys.append(key)
				rest = rest.dropFirst(length)
				continue
			}
			rest = rest.dropFirst()
			switch byte {
			case 0x0D:
				keys.append(.enter)
			case 0x08, 0x7F:
				keys.append(.erase)
			case 0x00 ..< 0x1B, 0x1C ..< 0x20:
				keys.append(.control(byte))
			default:
				if case let .text(typed) = keys.last {
					keys[keys.count - 1] = .text(typed + [byte])
				} else {
					keys.append(.text([byte]))
				}
			}
		}
		return keys
	}

	/// 寫進 log 的類別。
	internal var category: Category {
		switch self {
		case .text, .erase: .text
		case .enter: .enter
		case .arrow: .arrow
		case .control: .control
		case .other: .other
		}
	}

	/// 是不是文字。
	internal var isText: Bool {
		if case .text = self { return true }
		return false
	}

	// MARK: Private

	/// 方向鍵的最後一個位元組：`A` 到 `D`。
	private static let arrowFinals: ClosedRange<UInt8> = 0x41 ... 0x44

	/// 開頭是完整的控制序列時，回傳對應的按鍵與長度；不是就回 `nil`。
	private static func escapeSequence(at bytes: ArraySlice<UInt8>) -> (SentKey, Int)? {
		let sequence: [UInt8] = .init(bytes.prefix(3))
		guard sequence.count == 3, sequence[0] == 0x1B else { return nil }
		if sequence[1] == 0x4F { // ESC O：只有方向鍵
			return arrowFinals.contains(sequence[2]) ? (.arrow, 3) : nil
		}
		guard sequence[1] == 0x5B else { return nil } // ESC [：參數之後接一個結尾位元組
		let parameters: ArraySlice<UInt8> = bytes.dropFirst(2).prefix { (0x20 ... 0x3F).contains($0) }
		guard
			let final: UInt8 = bytes.dropFirst(2 + parameters.count).first,
			(0x40 ... 0x7E).contains(final)
		else { return nil }
		let isArrow: Bool = parameters.isEmpty && arrowFinals.contains(final)
		return (isArrow ? .arrow : .other, 3 + parameters.count)
	}
}
