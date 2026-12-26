//
//  PTTBig5CodecTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTBig5Codec
import Testing

private final class UAOTextEncodingTests {

	/// ASCII 佔一個位元組，中文與 UAO 擴充字各佔兩個，順序與輸入相同。
	@Test
	private func `ascii and two byte characters are mixed in order`() throws {
		let bytes: [UInt8] = try UAO.encode("A許\u{00DC}1\r")
		#expect(bytes == [0x41, 0xB3, 0x5C, 0xA0, 0xBA, 0x31, 0x0D])
	}

	/// 只有近似替代的字當成沒有對應，不悄悄換成別的字。
	@Test
	private func `best fit only character is rejected`() {
		#expect(throws: UAOEncodingError.unencodable("\u{00A6}")) { try UAO.encode("a\u{00A6}") }
	}

	/// 碼位超過十六位元的字沒有對應，錯誤帶著那個字。
	@Test
	private func `character beyond sixteen bits is rejected`() {
		#expect(throws: UAOEncodingError.unencodable("\u{1F600}")) { try UAO.encode("許\u{1F600}") }
	}
}
