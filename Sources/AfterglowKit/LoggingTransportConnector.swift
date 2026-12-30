//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTConnection

// MARK: - LoggingTransportConnector

/// 包在真正的連線工廠外面，每次連線各記一份診斷 log。
internal struct LoggingTransportConnector: PTTTransportConnector {

	/// 真正的連線工廠。
	internal let base: any PTTTransportConnector

	/// 收下每一行；行尾不含換行。
	internal let destination: @Sendable (String) -> Void

	/// 連線，並把連上的傳輸包起來記錄；連不上時記下錯誤再原樣丟出。
	internal func connect(to endpoint: PTTEndpoint) async throws -> any PTTTransport {
		let recorder: DiagnosticLogRecorder = .init(destination: destination)
		do {
			let transport: any PTTTransport = try await base.connect(to: endpoint)
			recorder.record(.connected)
			return LoggingTransport(base: transport, recorder: recorder)
		} catch {
			recorder.record(.failed(String(describing: error)))
			await recorder.finish()
			throw error
		}
	}
}
