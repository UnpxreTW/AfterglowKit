//
//  AfterglowKitTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import AfterglowKit
import Foundation
import PTTBig5Codec
import PTTConnection
import Synchronization

// MARK: - LogCollector

/// 收下診斷 log 的每一行。
internal final class LogCollector: Sendable {

	internal var lines: [String] { collected.withLock { $0 } }

	internal var entries: [DiagnosticLogEntry] {
		get throws { try lines.map { try JSONDecoder().decode(DiagnosticLogEntry.self, from: Data($0.utf8)) } }
	}

	internal func append(_ line: String) {
		collected.withLock { $0.append(line) }
	}

	/// 找出洩漏了內容的行：不分大小寫比對整行與還原後的位元組，也比對三種對齊方式的 base64。
	internal func leaks(of secret: String) -> [String] {
		let encoded: [String] = (0 ..< 3).map { offset in
			let padded: String = Data(Array(repeating: 0, count: offset) + Array(secret.utf8)).base64EncodedString()
			// 頭尾的字元混著相鄰的位元組，只比對完全由這段內容決定的部分。
			return String(padded.dropFirst(offset == 0 ? 0 : offset + 1).prefix { $0 != "=" }.dropLast())
		}
		return lines.filter { line in
			// 解不開的行沒有位元組可還原，仍會比對整行文字。
			let bytes: Data? = (try? JSONDecoder().decode(DiagnosticLogEntry.self, from: Data(line.utf8)))?.wireBytes
			let forms: [String] = [line, bytes.map { String(bytes: $0, encoding: .isoLatin1) ?? "" } ?? ""]
			return forms.contains { $0.lowercased().contains(secret.lowercased()) } || encoded.contains { line.contains($0) }
		}
	}

	private let collected: Mutex<[String]> = .init([])
}

// MARK: - ReplayTransport

/// 重播用的假連線：依 log 的順序送出當時收到的資料，不等當時的間隔；送完就結束，上行一律丟棄。
///
/// 只需要 log 的文字，任何一份存下來的 log 都能直接餵進來。
internal final class ReplayTransport: PTTTransport {

	internal init(log: String) throws {
		let (inbound, continuation): (
			AsyncThrowingStream<[UInt8], any Error>,
			AsyncThrowingStream<[UInt8], any Error>.Continuation
		) = AsyncThrowingStream.makeStream()
		self.inbound = inbound
		self.continuation = continuation
		for line in log.split(separator: "\n") {
			let entry: DiagnosticLogEntry = try JSONDecoder().decode(DiagnosticLogEntry.self, from: Data(line.utf8))
			if let bytes: Data = entry.wireBytes { continuation.yield(Array(bytes)) }
		}
		continuation.finish()
	}

	internal let inbound: AsyncThrowingStream<[UInt8], any Error>

	internal func send(_ bytes: [UInt8]) async throws {}

	internal func close() async {
		continuation.finish()
	}

	private let continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation
}

// MARK: - FixedConnector

/// 每次都交出同一條傳輸的連線工廠。
internal struct FixedConnector: PTTTransportConnector {

	internal let transport: any PTTTransport

	internal func connect(to endpoint: PTTEndpoint) async throws -> any PTTTransport {
		transport
	}
}

// MARK: - LogFixture

/// 登入流程用到的站方畫面。
internal enum LogFixture {

	/// 清除畫面後畫出主功能表，帳號以註冊時的小寫顯示。
	internal static func mainMenu() throws -> [UInt8] {
		try Array("\u{1B}[H\u{1B}[2J".utf8) + UAO.encode("(G)oodbye 離開，再見\r\n人, 我是 someuser [呼叫器]打開")
	}
}
