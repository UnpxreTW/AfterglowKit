// swift-tools-version: 6.2

import PackageDescription

let package = Package(
	name: "AfterglowKit",
	platforms: [
		.iOS(.v26),
		.macOS(.v26),
	],
	products: [
		.library(name: "AfterglowKit", targets: ["AfterglowKit"]),
		.library(name: "PTTBig5Codec", targets: ["PTTBig5Codec"]),
		.library(name: "PTTConnection", targets: ["PTTConnection"]),
		.library(name: "PTTTerminal", targets: ["PTTTerminal"]),
		.library(name: "PTTSession", targets: ["PTTSession"]),
		.executable(name: "afterglowdata", targets: ["afterglowdata"]),
	],
	dependencies: [
		.package(url: "https://github.com/UnpxreTW/SwiftStyleKit.git", from: "2.0.0"),
		// SSH 依賴走 exact pin：transport 對演算法組合與 delegate API 敏感、升版須人工重驗。
		.package(url: "https://github.com/apple/swift-nio.git", exact: "2.101.2"),
		.package(url: "https://github.com/apple/swift-nio-ssh.git", exact: "0.14.0"),
		// swift-crypto 僅測試用（in-process SSH server 的 host key 生成）；
		// 本就是 swift-nio-ssh 的 transitive 依賴、exact pin 與既解析版本一致。
		.package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.0"),
		// 終端渲染引擎（D-003 拍板）：exact pin，VT100/xterm 狀態機與 delegate API 敏感、升版須人工重驗。
		.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.13.0"),
	],
	targets: [
		// Big5-UAO codec：對照表 blob + loader + 串流轉碼器（零外部 dep、可孤立編譯）。
		.target(
			name: "PTTBig5Codec",
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		// SSH 連線引擎：slot 配額仲裁、登入頻率閘、[Y/n] 應答、keepalive、顯式 close，
		// 以及架在官方 swift-nio-ssh 上的薄 transport（PTY 位元組管道）。
		.target(
			name: "PTTConnection",
			dependencies: [
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOPosix", package: "swift-nio"),
				.product(name: "NIOSSH", package: "swift-nio-ssh"),
			],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		// 終端 headless grid 引擎：內部跑 SwiftTerm VT100/xterm 狀態機，對外只吐與渲染機制無關的
		// PTTScreen 快照（cell 矩陣 + 游標）；不依賴 PTTBig5Codec / PTTConnection（上下游在本模組外組裝）。
		.target(
			name: "PTTTerminal",
			dependencies: [
				.product(name: "SwiftTerm", package: "SwiftTerm"),
			],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		// 畫面狀態機：等畫面原語 + 目標畫面表 + 全域送鍵節流，操作層以 async 函數組合。
		// 只依賴 PTTTerminal 的畫面快照值型別，不依賴 PTTConnection（送鍵與編碼由組裝層接線）。
		.target(
			name: "PTTSession",
			dependencies: ["PTTTerminal"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		// 對外的引擎入口：組裝連線、轉碼、終端機與畫面狀態機，對外給解碼後的輸出，輸入收按鍵或原始位元組。
		.target(
			name: "AfterglowKit",
			dependencies: ["PTTBig5Codec", "PTTConnection", "PTTSession", "PTTTerminal"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		// dev-time 資料 / 表產生器。
		.executableTarget(
			name: "afterglowdata",
			dependencies: ["PTTBig5Codec"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		.testTarget(
			name: "AfterglowKitTests",
			dependencies: ["AfterglowKit", "PTTBig5Codec", "PTTConnection", "PTTSession", "PTTTerminal"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		.testTarget(
			name: "PTTBig5CodecTests",
			dependencies: ["PTTBig5Codec"],
			// golden 輸入：真實登入畫面 raw byte 捕獲（StreamTranscoder 整段過機驗收）。
			resources: [.copy("Captures")],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		.testTarget(
			name: "PTTConnectionTests",
			dependencies: [
				"PTTConnection",
				.product(name: "Crypto", package: "swift-crypto"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOEmbedded", package: "swift-nio"),
				.product(name: "NIOSSH", package: "swift-nio-ssh"),
			],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		.testTarget(
			name: "PTTTerminalTests",
			// 欄寬釘樁測試餵的是真 Big5 位元組，需走完整條轉碼管線；正式 target 的分層未受影響。
			dependencies: ["PTTBig5Codec", "PTTTerminal"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
		.testTarget(
			name: "PTTSessionTests",
			dependencies: ["PTTSession", "PTTTerminal"],
			plugins: [
				.plugin(name: "SwiftStyleLint", package: "SwiftStyleKit"),
			]
		),
	]
)
