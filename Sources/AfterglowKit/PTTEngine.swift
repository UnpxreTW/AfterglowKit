//
//  AfterglowKit
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

import PTTBig5Codec
import PTTConnection
import PTTSession

// MARK: - PTTEngine

/// 對外的引擎入口：把連線與轉碼接成一條管線，呼叫端只面對解碼後的輸出，以及按鍵或原始位元組的輸入。
///
/// 輸出是給終端機看的位元組流：Big5-UAO 已轉成 UTF-8、ANSI 控制序列的內容不變，
/// 可以直接寫進終端機。輸入有兩種：``send(_:)`` 收按鍵與文字、負責轉碼；
/// ``sendRaw(_:)`` 收原始位元組、原樣送出。
///
/// 一個引擎對應一條連線、只用一次：結束後要重新連線請建立新的引擎。同一個行程裡的引擎
/// 共用連線配額與登入頻率限制，所以重建引擎不會繞過重新登入的最短間隔。
///
/// - Important: 用完要呼叫 ``close()``。連線不會因為引擎被釋放而關閉，會繼續佔用配額。
public actor PTTEngine {

	// MARK: Public

	/// 解碼後的輸出（UTF-8 與 ANSI 控制序列），依站方送出的順序；夾在一個 Big5 字中間的
	/// 顏色序列例外，會移到該字之後。站方開頭送的 HTTP 前導已剝除。
	///
	/// 一個字不會被切在兩段之間。連線結束或呼叫 ``close()`` 之後，這條流跟著結束。
	///
	/// - Important: 只支援一個讀取者；兩處同時讀會各拿到一部分。讀取的 task 被取消後
	///   這條流就不能再讀，但連線仍在，不再需要時照樣要呼叫 ``close()``。
	public nonisolated let decoded: AsyncStream<[UInt8]>

	/// 連線並開始輸出。
	///
	/// 需要時會先等到登入頻率限制放行。連線失敗時丟出連線層的錯誤，引擎回到未連線、可以再試。
	public func connect() async throws {
		switch phase {
		case .idle:
			break
		case .connecting, .connected:
			throw PTTEngineError.alreadyConnected
		case .closed:
			throw PTTEngineError.closed
		}
		let attempt: Task<PTTConnection, any Error> = .init { [connections, role, diagnosticLog] in
			try await connections.connect(role: role) { connector in
				guard let diagnosticLog else { return connector }
				return LoggingTransportConnector(base: connector, destination: diagnosticLog)
			}
		}
		phase = .connecting(attempt)
		let result: Result<PTTConnection, any Error> = await withTaskCancellationHandler {
			await attempt.result
		} onCancel: {
			attempt.cancel()
		}
		// 等待期間可能已被關閉：取消來不及攔下的連線沒有人會用，當場關掉、不留著佔配額。
		guard case .connecting = phase else {
			if case let .success(connection) = result { await connection.close() }
			throw PTTEngineError.closed
		}
		switch result {
		case let .success(connection):
			phase = .connected(connection)
			if tracksScreen { screen = makeScreenPipeline() }
			Task { await self.forward(connection) }
		case let .failure(error):
			phase = .idle
			throw error
		}
	}

	/// 送出一串按鍵；文字轉成 Big5-UAO，其餘按鍵送固定的控制序列。
	///
	/// 整串轉好才一次送出。有字沒有可逆的對應時丟 `UAOEncodingError`，整串都不送，
	/// 站方不會只收到前半段。文字裡的控制字元（例如 CR）原樣送出。
	public func send(_ keys: [PTTKey]) async throws {
		let bytes: [UInt8] = try keys.flatMap { try $0.encoded() }
		try await sendRaw(bytes)
	}

	/// 送出站方收的位元組（按鍵與 Big5-UAO 文字），原樣上行。
	public func sendRaw(_ bytes: [UInt8]) async throws {
		switch phase {
		case .idle, .connecting:
			throw PTTEngineError.notConnected
		case .closed:
			throw PTTEngineError.closed
		case let .connected(connection):
			do {
				try await connection.send(bytes)
			} catch PTTConnectionError.connectionClosed {
				// 連線層先一步得知斷線：對呼叫端與「引擎已結束」是同一件事。
				throw PTTEngineError.closed
			} catch {
				// 送到一半引擎結束了：底層丟什麼錯都是關閉造成的。
				if case .closed = phase { throw PTTEngineError.closed }
				throw error
			}
		}
	}

	/// 關閉連線並結束輸出；可重複呼叫。還在等待連線時會取消等待。
	public func close() async {
		let previous: Phase = phase
		phase = .closed
		switch previous {
		case .idle:
			output.finish()
		case let .connecting(attempt):
			attempt.cancel()
			output.finish()
		case let .connected(connection):
			await connection.close() // 輸出由轉送迴圈在讀完剩餘資料後結束
		case .closed:
			break // 先前那次關閉或轉送迴圈會結束輸出；這裡搶先結束會截掉還沒轉送的資料
		}
	}

	/// 建立引擎，尚未連線。
	///
	/// 配額已滿時再連線，會關掉同一個行程裡最久沒有流量的那條連線來讓位。
	///
	/// 給了 `diagnosticLog` 就把這條連線發生的事寫成文字 log：每件事一行 JSON，含經過秒數、事件種類
	/// 與內容；收到的資料同時有給人看的文字與原始位元組，可以離線重播。送出的按鍵只記類別。
	///
	/// - Important: 登入期間只記發生過什麼與認出的畫面名稱，不記內容。登入之後，畫面上出現帳號、
	///   登入時輸入過的內容或密碼欄的星號就停記，到站方清除整個畫面為止；送出 `PTTKey.formFeed`
	///   會讓站方清除並重畫。登入時用退格或方向鍵改過輸入的字，就推不準要擋什麼，這條連線之後
	///   收到的內容一律不記。
	///
	///   其餘畫面照記，信件與私人看板也在內，請當成私人資料保存。
	///
	/// - Parameters:
	///   - deviceIdentifier: 區分裝置的識別字串。
	///   - diagnosticLog: 收下 log 的每一行（不含換行），依發生順序逐行呼叫；`nil`（預設）表示不記錄。
	///     存到哪裡由呼叫端決定。
	public init(deviceIdentifier: String, diagnosticLog: (@Sendable (String) -> Void)? = nil) {
		self.init(
			deviceIdentifier: deviceIdentifier,
			connections: Self.sharedConnections,
			diagnosticLog: diagnosticLog
		)
	}

	// MARK: Lifecycle

	/// 以指定的連線引擎建立（測試注入假傳輸用）。
	///
	/// - Parameters:
	///   - deviceIdentifier: 區分裝置的識別字串。
	///   - connections: 負責配額與登入頻率限制的連線引擎。
	///   - tracksScreen: 連上後要不要由引擎維護畫面並提供 ``session``。開啟時解碼後的輸出改畫進
	///     引擎自己的終端機，站方對終端機的查詢也由引擎回覆；``decoded`` 不會有內容，連線結束時照樣結束。
	///   - diagnosticLog: 收下診斷 log 的每一行；`nil` 表示不記錄。
	internal init(
		deviceIdentifier: String,
		connections: PTTConnectionEngine,
		tracksScreen: Bool = false,
		diagnosticLog: (@Sendable (String) -> Void)? = nil
	) {
		self.role = .foreground(deviceIdentifier: deviceIdentifier)
		self.connections = connections
		self.tracksScreen = tracksScreen
		self.diagnosticLog = diagnosticLog
		(self.decoded, self.output) = AsyncStream.makeStream(of: [UInt8].self)
	}

	// MARK: Internal

	/// 操作站方畫面的 Session；還沒連上，或引擎沒有維護畫面時為 `nil`。
	internal var session: PTTSession? { screen?.session }

	// MARK: Private

	/// 引擎所處階段；只往前走，唯一的回頭是連線失敗後由連線中回到未連線。
	private enum Phase {

		/// 尚未連線。
		case idle

		/// 等待連線完成；帶著連線工作，關閉時才取消得了。
		case connecting(Task<PTTConnection, any Error>)

		/// 已連上。
		case connected(PTTConnection)

		/// 已結束。
		case closed
	}

	/// 整個行程共用的連線引擎：配額與登入頻率以帳號計，各引擎自備一份就管不住。
	private static let sharedConnections: PTTConnectionEngine = .init()

	/// 負責配額與登入頻率限制的連線引擎。
	private let connections: PTTConnectionEngine

	/// 本連線在配額仲裁中的角色。
	private let role: PTTConnectionRole

	/// 連上後要不要維護畫面。
	private let tracksScreen: Bool

	/// 收下診斷 log 的每一行；`nil` 時連線不經過記錄那一層。
	private let diagnosticLog: (@Sendable (String) -> Void)?

	/// ``decoded`` 的寫入端。
	private let output: AsyncStream<[UInt8]>.Continuation

	/// 目前階段。
	private var phase: Phase = .idle

	/// 畫面側的管線；連上時建立，不維護畫面時一直是 `nil`。
	private var screen: ScreenPipeline?

	/// 組出畫面側的管線，送鍵與終端機的回覆都經由本引擎送出。
	///
	/// 兩個出口都弱參照引擎：引擎持有管線，強參照會讓兩邊互相留住。
	private func makeScreenPipeline() -> ScreenPipeline {
		.init(
			keySink: .init { [weak self] keys in
				guard let self else { throw PTTEngineError.closed }
				try await send(keys)
			},
			reply: { [weak self] bytes in
				// 沒有呼叫端可以接這個錯誤；連線若已結束，由轉送迴圈收尾。
				try? await self?.sendRaw(bytes)
			}
		)
	}

	/// 轉送迴圈：讀到連線結束為止，逐段轉碼後輸出。
	private func forward(_ connection: PTTConnection) async {
		var transcoder: StreamTranscoder = .init()
		await screen?.start()
		do {
			for try await chunk in connection.inbound {
				await emit(transcoder.feed(chunk))
			}
		} catch {
			// 連線層把失敗記在連線狀態裡、讀流只會正常結束；真的丟錯時也同樣收尾。
		}
		await emit(transcoder.finish())
		phase = .closed // 先改階段再結束輸出：讀到流結束的呼叫端，接著送資料一定得到「已結束」
		output.finish()
		await screen?.finish()
	}

	/// 輸出一段轉碼結果；整段都還在等後續位元組時沒有東西可送，不送空段。
	///
	/// 維護畫面時只畫上去、不寫進 ``decoded``：那時沒有人讀它，寫進去會一直積在記憶體裡。
	private func emit(_ tokens: [PTTByte]) async {
		guard !tokens.isEmpty else { return }
		if let screen {
			await screen.feed(tokens)
		} else {
			output.yield(tokens.serializeUTF8())
		}
	}
}
