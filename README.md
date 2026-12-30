# AfterglowKit

Afterglow（跨 Apple 平台原生 PTT client）的引擎套件。
支援 iOS / iPadOS 26+、macOS 26+。

> ⚠️ 狀態：Early WIP — 實作尚未合入主幹，暫不可用。

## 套件結構

| Target | 角色 |
|---|---|
| `PTTBig5Codec` | Big5-UAO codec：解碼表 + loader + ESC-aware 串流轉碼器（零外部 dep）|
| `afterglowdata` | dev-time 資料 / 表產生器（executable）|

## 診斷 log

建立引擎時傳入 `diagnosticLog`，就會逐行收到這條連線發生的事；不傳就不記錄。

```swift
let engine: PTTEngine = .init(deviceIdentifier: "my-device") { line in
	print(line)
}
```

每行是一個 JSON 物件：`elapsed`（從開始連線起算的秒數）、`event`（事件種類）與該事件的內容。
收到的資料同時有轉碼後的文字（`text`）與原始位元組（`wireBytes`，base64）。送出的按鍵只記類別；
登入期間的內容，以及出現帳號或密碼的畫面內容不會寫進去，只記 `withheld` 與畫面名稱；其餘畫面都會寫進去，
請當成私人資料保存。什麼時候停記、怎麼恢復，見 `PTTEngine.init(deviceIdentifier:diagnosticLog:)` 的說明。

## 開發

```sh
swift build
swift test
```

### 重新產生 UAO 對照表

對照表（`Sources/PTTBig5Codec/Generated/UAOTable.swift`）已產生並提交；consumer build 永不連網重生。
原始表不隨 repo 散布——重新產生時，產生器自 MozTW 官方 repo 的 commit-pinned URL 下載
b2u 原始表並驗證 SHA-256（不符即 hard-fail）；離線環境可將表放到套件根目錄
`uao250-b2u.txt` 作本機 override（同樣驗 SHA）。於套件根目錄執行：

```sh
swift run afterglowdata generate
```

產生器會在寫檔前自行驗證滿格、全表 round-trip 與 spot-check，任一不符即 hard-fail、不寫檔。

## 授權

本專案原始碼採 Apache-2.0（見 [LICENSE](LICENSE)）。
UAO 對照資料的出處與授權說明見 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
