import XCTest
@testable import Silvics

/// issue #123：新建剪藏的抓取任务必须真的可取消。
///
/// 主审提的问题：`startImport` / `handleDrop` 没留 Task 句柄，`cancelAndClose` / `onDisappear`
/// 只让代次作废，请求本身还在跑。这里用 `NewClipSheet` 共用的 `ClipIngestTaskRunner`
/// 验证：取消 / 新一次 / 关闭真的停掉在跑的抓取，旧请求不再探测静态页、不写回结果；
/// 保存任务不登记在句柄里，不会被关面板连带取消。
@MainActor
final class ClipIngestCancellationTests: XCTestCase {

    private final class Flag {
        var value = false
    }

    /// 取消句柄后，在跑的抓取立刻收到取消，不会跑完再写结果。
    func testCancelStopsRunningIngestBeforeItFinishes() async {
        let runner = ClipIngestTaskRunner()
        let started = expectation(description: "ingest started")
        let cancelled = expectation(description: "ingest cancelled")
        let finished = Flag()

        runner.launch {
            started.fulfill()
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                finished.value = true
            } catch is CancellationError {
                cancelled.fulfill()
            } catch {
                XCTFail("意外错误：\(error)")
            }
        }
        await fulfillment(of: [started], timeout: 2)
        runner.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        XCTAssertFalse(finished.value, "取消后的抓取不许跑完再写结果")
    }

    /// 开始新一次抓取时，旧的一次必须被取消，不能两边一起跑。
    func testLaunchingNewIngestCancelsPreviousRun() async {
        let runner = ClipIngestTaskRunner()
        let firstStarted = expectation(description: "first started")
        let firstCancelled = expectation(description: "first cancelled")
        let secondFinished = expectation(description: "second finished")

        runner.launch {
            firstStarted.fulfill()
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch is CancellationError {
                firstCancelled.fulfill()
            } catch {
                XCTFail("意外错误：\(error)")
            }
        }
        await fulfillment(of: [firstStarted], timeout: 2)
        runner.launch {
            secondFinished.fulfill()
        }
        await fulfillment(of: [firstCancelled, secondFinished], timeout: 2)
    }

    /// 取消抓取不能连带取消保存：保存任务不走这个句柄，关面板后照常完成。
    func testCancelIngestDoesNotCancelSeparateSaveTask() async {
        let runner = ClipIngestTaskRunner()
        let ingestCancelled = expectation(description: "ingest cancelled")
        runner.launch {
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch is CancellationError {
                ingestCancelled.fulfill()
            } catch {
                XCTFail("意外错误：\(error)")
            }
        }

        let saveStarted = expectation(description: "save started")
        let saveFinished = expectation(description: "save finished")
        let saveTask = Task { @MainActor in
            saveStarted.fulfill()
            try? await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertFalse(Task.isCancelled, "保存任务不能被抓取取消连带取消")
            saveFinished.fulfill()
        }
        await fulfillment(of: [saveStarted], timeout: 2)
        runner.cancel()
        await fulfillment(of: [saveFinished], timeout: 2)
        await fulfillment(of: [ingestCancelled], timeout: 2)
        _ = await saveTask.result
    }

    /// 取消后 `ClipPageFetch` 不再探测静态页，调用方也拿不到 outcome（不会写 warnings）。
    func testCancelledRunnerStopsPageFetchAndNeverFallsBackToStatic() async {
        let runner = ClipIngestTaskRunner()
        let renderStarted = expectation(description: "render started")
        let renderCancelled = expectation(description: "render cancelled")
        let staticProbes = Flag()
        let wroteOutcome = Flag()
        let raw = "https://x.com/noahatwhere/status/2138227345550901429"

        runner.launch {
            do {
                _ = try await ClipPageFetch.load(
                    raw: raw,
                    settings: ClipSettings(),
                    render: { _, _ in
                        renderStarted.fulfill()
                        do {
                            try await Task.sleep(nanoseconds: 3_000_000_000)
                        } catch {
                            renderCancelled.fulfill()
                            throw error
                        }
                        throw ClipWebCaptureError.timedOut
                    },
                    fetch: { _, _ in
                        staticProbes.value = true
                        return .failure(.offline)
                    }
                )
                wroteOutcome.value = true
            } catch is CancellationError {
                // 取消要传成 CancellationError，调用方据此直接返回、不写 warnings
            } catch {
                XCTFail("取消应传成 CancellationError，实际：\(error)")
            }
        }
        await fulfillment(of: [renderStarted], timeout: 2)
        runner.cancel()
        await fulfillment(of: [renderCancelled], timeout: 2)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(staticProbes.value, "取消后不能再探测静态页")
        XCTAssertFalse(wroteOutcome.value, "取消后的旧请求不许产出 outcome")
    }
}
