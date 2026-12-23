//
//  PTTSessionTests
//
//  Copyright © 2026 Unpxre (GitHub: UnpxreTW)
//  Licensed under the Apache License 2.0. See LICENSE for details.
//
//  SPDX-License-Identifier: Apache-2.0

@testable import PTTSession
import Testing

private final class PTTSessionOverallTimeoutTests {

	/// 上限在進板期間就用完時，不再送跳號，回空清單並標成不完整。
	///
	/// 空清單配不完整才分得出「還沒讀」與「這裡沒有文章」。進板畫面到之前先把假時鐘推過上限。
	@Test
	private func `an overall timeout spent on entering the board yields an incomplete empty listing`() async throws {
		let harness: SessionHarness = .init()
		let result: ResultBox<PTTArticleListing> = .init()
		let task: Task<Void, any Error> = harness.run { session in
			let page: PTTArticleListing = try await session.articles(
				inBoard: "Test",
				from: 1000,
				through: 1024,
				overallTimeout: .milliseconds(100)
			)
			result.set(page)
		}
		#expect(await harness.waitForSend(count: 1))
		harness.clock.advance(by: .milliseconds(200))
		harness.yield(TestScreens.inBoard)
		#expect(await harness.waitForCompletion())
		try await task.value
		#expect(result.value?.articles.isEmpty == true)
		#expect(result.value?.isComplete == false)
		#expect(harness.sink.count == 1)
		harness.finish()
	}

	/// 翻頁途中到了上限就停手：已收到的部分照樣附上、標成不完整，且停在翻頁次數用盡之前。
	///
	/// 兩次送鍵至少隔 ``SendThrottle/minimumInterval``，上限取其三十倍，翻不到四十頁就會到。
	@Test
	private func `reaching the overall timeout keeps what was collected`() async throws {
		let harness: SessionHarness = .init()
		let result: ResultBox<PTTArticleListing> = .init()
		let task: Task<Void, any Error> = harness.run { session in
			let page: PTTArticleListing = try await session.articles(
				inBoard: "Test",
				from: 1000,
				through: 9999,
				overallTimeout: SendThrottle.minimumInterval * 30
			)
			result.set(page)
		}
		#expect(await harness.waitForSend(count: 1))
		harness.yield(TestScreens.inBoard)
		var pages: Int = 0
		while pages < PTTSession.maximumListingPages, await harness.waitForSend(count: pages + 2) {
			let lower: Int = 1000 + pages * 6
			harness.yield(TestScreens.articleListing(from: lower, through: lower + 5))
			pages += 1
		}
		#expect(await harness.waitForCompletion())
		try await task.value
		#expect(pages > 0)
		#expect(pages < PTTSession.maximumListingPages)
		#expect(result.value?.articles.map(\.index) == Array(1000 ..< 1000 + pages * 6))
		#expect(result.value?.isComplete == false)
		harness.finish()
	}

	/// 上限還沒到就讀完時，結果與不設上限相同。
	@Test
	private func `an unspent overall timeout leaves the listing complete`() async throws {
		let harness: SessionHarness = .init()
		let result: ResultBox<PTTArticleListing> = .init()
		let task: Task<Void, any Error> = harness.run { session in
			let page: PTTArticleListing = try await session.articles(
				inBoard: "Test",
				from: 1000,
				through: 1011,
				overallTimeout: .seconds(3600)
			)
			result.set(page)
		}
		#expect(await harness.waitForSend(count: 1))
		harness.yield(TestScreens.inBoard)
		#expect(await harness.waitForSend(count: 2))
		harness.yield(TestScreens.articleListing(from: 1000, through: 1005))
		#expect(await harness.waitForSend(count: 3))
		harness.yield(TestScreens.articleListing(from: 1006, through: 1011))
		#expect(await harness.waitForCompletion())
		try await task.value
		#expect(result.value?.articles.map(\.index) == Array(1000 ... 1011))
		#expect(result.value?.isComplete == true)
		harness.finish()
	}
}
