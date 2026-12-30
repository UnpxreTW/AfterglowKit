//
//  PTTSessionTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import PTTSession
import PTTTerminal
import Synchronization
import Testing

// MARK: - PTTSessionFavoritesTests

private final class PTTSessionFavoritesTests {

	/// 假站方的看板列判讀後的項目。
	private static func board(_ name: String) -> PTTFavoriteItem {
		.board(.init(name: name, category: "測試", title: "敘述", hasUnread: false))
	}

	/// 連號的看板。
	private static func boards(_ numbers: ClosedRange<Int>) -> [FakeFavoriteSite.Node] {
		numbers.map { .board("Board\($0)") }
	}

	/// 照站方順序讀完，資料夾裡的資料夾也讀到；不進任何看板，也只送移動用的鍵。
	@Test
	private func `nested folders are read in place`() async throws {
		let site: FakeFavoriteSite = .init(
			root: [
				.board("Alpha"),
				.folder("科技", [.board("Soft_Job"), .folder("更裡面", [.board("Swift")]), .board("MacShop")]),
				.separator,
				.folder("空的", []),
				.board("Beta")
			]
		)
		let favorites: PTTFavorites = try await site.favorites()
		let deepest: PTTFavoriteItem = .folder(.init(title: "更裡面", items: [Self.board("Swift")]))
		let expected: [PTTFavoriteItem] = [
			Self.board("Alpha"),
			.folder(.init(title: "科技", items: [Self.board("Soft_Job"), deepest, Self.board("MacShop")])),
			.separator,
			.folder(.init(title: "空的", items: [])),
			Self.board("Beta")
		]
		#expect(favorites == .init(items: expected, isComplete: true))
		#expect(site.enteredBoards.isEmpty)
		let texts: [String] = site.batches.joined().compactMap { key in
			if case let .text(text) = key, Int(text) == nil { return text }
			return nil
		}
		#expect(Set(texts) == [" ", "f"])
	}

	/// 不論最後一頁滿不滿、差一列、還是剛好整頁，都讀到底而且算完整。
	@Test(arguments: [1, 18, 19, 20, 21, 40, 45])
	private func `every page is read`(count: Int) async throws {
		let favorites: PTTFavorites = try await FakeFavoriteSite(root: Self.boards(1 ... count)).favorites()
		#expect(favorites == .init(items: (1 ... count).map { Self.board("Board\($0)") }, isComplete: true))
	}

	/// 沒有任何項目是正常結果。
	@Test
	private func `empty favorites are complete`() async throws {
		let favorites: PTTFavorites = try await FakeFavoriteSite(root: []).favorites()
		#expect(favorites == .init(items: [], isComplete: true))
	}

	/// 有列認不出來時，不論在中間、最後，或一頁的最後一列，其餘都照樣讀到並標成不完整。
	@Test(arguments: [FakeFavoriteSite.Node.garbled, .blank], [2, 3, 20])
	private func `unreadable row makes the result incomplete`(node: FakeFavoriteSite.Node, number: Int) async throws {
		var nodes: [FakeFavoriteSite.Node] = Self.boards(1 ... 25)
		nodes[number - 1] = node
		let favorites: PTTFavorites = try await FakeFavoriteSite(root: nodes).favorites()
		let readable: [PTTFavoriteItem] = (1 ... 25).filter { $0 != number }.map { Self.board("Board\($0)") }
		#expect(favorites == .init(items: readable, isComplete: false))
	}

	/// 清單最後一列認不出來時也不算完整。
	@Test
	private func `unreadable last row makes the result incomplete`() async throws {
		let favorites: PTTFavorites = try await FakeFavoriteSite(root: [.board("Alpha"), .garbled]).favorites()
		#expect(favorites == .init(items: [Self.board("Alpha")], isComplete: false))
	}

	/// 偶爾一張畫面認不出來會重取；下一頁一直認不出來時，回傳讀到的部分並標成不完整。
	@Test
	private func `garbled screens are retried`() async throws {
		// 第 1 次送鍵回主功能表，第 2 次是第一頁；第 2 次與第 4 次認不出來時，第 3 次重取第一頁、第 5 次重取第二頁。
		let retried: FakeFavoriteSite = .init(root: Self.boards(1 ... 25), garbledSends: [2, 4])
		#expect(try await retried.favorites().isComplete)
		// 第一頁一次就認出來時，第 3 次起是第二頁。
		let failed: FakeFavoriteSite = .init(root: Self.boards(1 ... 25), garbledSends: [3, 4, 5])
		#expect(try await failed.favorites() == .init(items: (1 ... 20).map { Self.board("Board\($0)") }, isComplete: false))
	}

	/// 資料夾進不去時項目是空的並標成不完整；後面的資料夾照樣讀到自己的內容。
	@Test
	private func `folder that does not open is reported`() async throws {
		let site: FakeFavoriteSite = .init(root: [.lockedFolder("壞的"), .folder("好的", [.board("Swift")])])
		let favorites: PTTFavorites = try await site.favorites()
		let expected: [PTTFavoriteItem] = [
			.folder(.init(title: "壞的", items: [])),
			.folder(.init(title: "好的", items: [Self.board("Swift")]))
		]
		#expect(favorites == .init(items: expected, isComplete: false))
	}

	/// 資料夾內容和外層相同、分不出有沒有進去時，不影響後面的資料夾，也不把別人的內容當成它的。
	@Test
	private func `folder identical to its parent does not mislead others`() async throws {
		let inner: [FakeFavoriteSite.Node] = [.folder("A", [.board("Wrong")]), .folder("B", [.board("Wrong")])]
		let site: FakeFavoriteSite = .init(root: [.folder("A", inner), .folder("B", [.board("Right")])])
		let favorites: PTTFavorites = try await site.favorites()
		let expected: [PTTFavoriteItem] = [
			.folder(.init(title: "A", items: [])),
			.folder(.init(title: "B", items: [Self.board("Right")]))
		]
		#expect(favorites == .init(items: expected, isComplete: false))
	}

	/// 站方先送來進資料夾之前的畫面時會重取，不把外層的列當成資料夾的內容；外層的第一頁、第二頁都一樣。
	@Test(arguments: [2, 25])
	private func `screen from before opening is not the folder`(number: Int) async throws {
		var nodes: [FakeFavoriteSite.Node] = Self.boards(1 ... 25)
		nodes[number - 1] = .folder("科技", [.board("Swift")])
		// 前四次送鍵依序是主功能表、第一頁、第二頁、再回主功能表，第五次才走進資料夾。
		let site: FakeFavoriteSite = .init(root: nodes, lateSends: [5])
		let favorites: PTTFavorites = try await site.favorites()
		#expect(favorites.isComplete)
		#expect(favorites.items[number - 1] == .folder(.init(title: "科技", items: [Self.board("Swift")])))
		#expect(site.enteredBoards.isEmpty)
	}

	/// 站方允許的最深一層也讀得到。
	@Test
	private func `deepest folder is read`() async throws {
		var nodes: [FakeFavoriteSite.Node] = [.board("Swift")]
		var expected: [PTTFavoriteItem] = [Self.board("Swift")]
		for level in 1 ... 4 {
			nodes = [.folder("第\(level)層", nodes)]
			expected = [.folder(.init(title: "第\(level)層", items: expected))]
		}
		let favorites: PTTFavorites = try await FakeFavoriteSite(root: nodes).favorites()
		#expect(favorites == .init(items: expected, isComplete: true))
	}

	/// 資料夾的第一列和外層的第一列相同是常有的事，照樣算讀到。
	@Test
	private func `folder sharing its first row with the parent is read`() async throws {
		let site: FakeFavoriteSite = .init(root: [.board("Alpha"), .folder("常看", [.board("Alpha")])])
		let favorites: PTTFavorites = try await site.favorites()
		let expected: [PTTFavoriteItem] = [
			Self.board("Alpha"),
			.folder(.init(title: "常看", items: [Self.board("Alpha")]))
		]
		#expect(favorites == .init(items: expected, isComplete: true))
	}

	/// 站方列的不是我的最愛時丟錯；一直認不出任何一列也丟錯。
	@Test
	private func `unusable lists throw`() async throws {
		let garbled: FakeFavoriteSite = .init(root: Self.boards(1 ... 3), garbledSends: [2, 3, 4])
		await #expect(throws: PTTSessionError.favoritesParseFailed) { try await garbled.favorites() }
		let harness: SessionHarness = .init()
		let task: Task<Void, any Error> = harness.run { _ = try await $0.favorites() }
		#expect(await harness.waitForSend(count: 1))
		harness.yield(TestScreens.mainMenu)
		for count in 2 ... 4 {
			#expect(await harness.waitForSend(count: count))
			harness.yield(FavoriteScreens.withoutPermission)
		}
		#expect(await harness.waitForCompletion())
		await #expect(throws: PTTSessionError.favoritesUnavailable) { try await task.value }
		#expect(harness.sink.batches.last == [.formFeed])
		harness.finish()
	}
}

// MARK: - 測試輔助

/// 照按鍵維護真實層級的假站方：主功能表、我的最愛與裡面的資料夾，每送一次鍵回一張畫面。
private final class FakeFavoriteSite: Sendable {

	// MARK: Lifecycle

	/// 建立假站方。
	///
	/// - Parameters:
	///   - root: 最上層的列。
	///   - garbledSends: 第幾次送鍵的回應是認不出來的畫面，從 1 數起。
	///   - lateSends: 第幾次送鍵的回應是進最後一個資料夾之前的畫面，從 1 數起。
	fileprivate init(root: [Node], garbledSends: Set<Int> = [], lateSends: Set<Int> = []) {
		self.root = root
		self.garbledSends = garbledSends
		self.lateSends = lateSends
		(self.screens, self.continuation) = AsyncStream.makeStream()
	}

	// MARK: Internal

	/// 清單上的一列。
	fileprivate enum Node: Sendable {

		/// 看板；進去之後不再是清單。
		case board(String)

		/// 資料夾。
		case folder(String, [Node])

		/// 進不去的資料夾。
		case lockedFolder(String)

		/// 分隔線。
		case separator

		/// 有編號、但認不出內容的列。
		case garbled

		/// 一個字都沒印的列。
		case blank
	}

	/// 進過的看板；讀清單時不該有。
	fileprivate var enteredBoards: [String] { state.withLock { $0.enteredBoards } }

	/// 每次送出的按鍵。
	fileprivate var batches: [[PTTKey]] { state.withLock { $0.batches } }

	/// 跑一次讀取我的最愛。
	fileprivate func favorites() async throws -> PTTFavorites {
		let clock: TestClock = .init()
		let sink: PTTKeySink = .init { [self] keys in press(keys) }
		let session: PTTSession = .init(screens: screens, keySink: sink, clock: clock.sessionClock)
		let done: CompletionFlag = .init()
		let reading: Task<PTTFavorites, any Error> = .init {
			defer { done.set() }
			return try await session.favorites()
		}
		_ = await advanceUntil(clock, limit: 4_000) { done.isSet }
		reading.cancel()
		continuation.finish()
		return try await reading.value
	}

	// MARK: Private

	/// 站方目前的狀態。
	private struct State {

		/// 從最上層開始，每一層的列；空的代表在主功能表。
		fileprivate var layers: [[Node]] = []

		/// 每一層游標停在第幾列，從 0 數起。
		fileprivate var cursors: [Int] = []

		/// 上次離開最上層時游標的位置；站方會記住。
		fileprivate var rootCursor: Int = 0

		/// 跳號輸入到一半的數字。
		fileprivate var typedNumber: String = ""

		/// 進過的看板。
		fileprivate var enteredBoards: [String] = []

		/// 每次送出的按鍵。
		fileprivate var batches: [[PTTKey]] = []
	}

	/// 最上層的列。
	private let root: [Node]

	/// 要回認不出來的畫面的送鍵序號。
	private let garbledSends: Set<Int>

	/// 要回進資料夾之前的畫面的送鍵序號。
	private let lateSends: Set<Int>

	/// 畫面流。
	private let screens: AsyncStream<PTTScreen>

	/// 畫面流的寫入端。
	private let continuation: AsyncStream<PTTScreen>.Continuation

	/// 目前狀態。
	private let state: Mutex<State> = .init(.init())

	/// 畫出目前的畫面。
	private static func lines(of state: State) -> [String] {
		guard
			let layer: [Node] = state.layers.last,
			let cursor: Int = state.cursors.last
		else { return TestScreens.mainMenu }
		if layer.isEmpty { return FavoriteScreens.empty }
		let first: Int = cursor / 20 * 20
		let rows: [String] = (first ..< min(first + 20, layer.count)).map { index in
			switch layer[index] {
			case let .board(name): FavoriteScreens.board(index + 1, name)
			case let .folder(title, _), let .lockedFolder(title): FavoriteScreens.folder(index + 1, title)
			case .separator: FavoriteScreens.separator(index + 1)
			case .garbled: "\(index + 1)   亂碼"
			case .blank: ""
			}
		}
		return FavoriteScreens.page(rows)
	}

	/// 收下一次送鍵，處理完回一張畫面。
	private func press(_ keys: [PTTKey]) {
		let lines: [String] = state.withLock { state in
			state.batches.append(keys)
			let number: Int = state.batches.count
			var beforeOpening: [String]?
			for key in keys {
				if key == .arrowRight { beforeOpening = Self.lines(of: state) }
				press(key, on: &state)
			}
			if garbledSends.contains(number) { return FavoriteScreens.page(["亂碼"]) }
			if lateSends.contains(number), let beforeOpening { return beforeOpening }
			return Self.lines(of: state)
		}
		continuation.yield(makeScreen(lines))
	}

	/// 處理一個鍵。
	private func press(_ key: PTTKey, on state: inout State) {
		switch key {
		case .text("f") where state.layers.isEmpty:
			state.typedNumber = "f"
		case let .text(text) where Int(text) != nil && !state.layers.isEmpty:
			state.typedNumber = text
		case .enter where state.typedNumber == "f":
			state.layers = [root]
			state.cursors = [min(state.rootCursor, max(root.count - 1, 0))]
			state.typedNumber = ""
		case .enter:
			if let number: Int = .init(state.typedNumber), let layer: [Node] = state.layers.last, !layer.isEmpty {
				state.cursors[state.cursors.count - 1] = min(number, layer.count) - 1
			}
			state.typedNumber = ""
		case .arrowRight:
			open(&state)
		case .arrowLeft where !state.layers.isEmpty:
			if state.layers.count == 1 { state.rootCursor = state.cursors[0] }
			state.layers.removeLast()
			state.cursors.removeLast()
		default:
			break
		}
	}

	/// 進入游標所在的那一列。
	private func open(_ state: inout State) {
		guard
			let layer: [Node] = state.layers.last,
			let cursor: Int = state.cursors.last,
			!layer.isEmpty
		else { return }
		switch layer[cursor] {
		case let .board(name):
			state.enteredBoards.append(name)
		case let .folder(_, nodes):
			state.layers.append(nodes)
			state.cursors.append(0)
		case .lockedFolder, .separator, .garbled, .blank:
			break
		}
	}
}
