import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import HasoubCore

/// The upload against a real hasoub with an empty database, only when one is named:
/// `HASOUB_URL=http://127.0.0.1:PORT/ingest HASOUB_TOKEN=... swift test --filter LiveServerTests`.
final class LiveServerTests: XCTestCase {
    private func send(_ built: IngestRequest) async throws -> (Int, Data?) {
        var request = URLRequest(url: built.url)
        request.httpMethod = "POST"
        request.httpBody = built.body
        for (name, value) in built.headers { request.setValue(value, forHTTPHeaderField: name) }
        final class NoRedirects: NSObject, URLSessionTaskDelegate {
            func urlSession(_ session: URLSession, task: URLSessionTask,
                            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                            completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
        }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        return try await withCheckedThrowingContinuation { done in
            session.dataTask(with: request) { data, response, error in
                if let error { done.resume(throwing: error) }
                else { done.resume(returning: ((response as? HTTPURLResponse)?.statusCode ?? 0, data)) }
                session.finishTasksAndInvalidate()
            }.resume()
        }
    }

    private func pairing(_ token: String? = nil) throws -> Pairing {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["HASOUB_URL"].flatMap(URL.init(string:)), let real = env["HASOUB_TOKEN"] else {
            throw XCTSkip("no server named")
        }
        return Pairing(url: url, token: token ?? real)
    }

    private var messages: [ExportMessage] {
        let start = Date(timeIntervalSince1970: 1_767_225_600)      // 2026-01-01 00:00:00 UTC
        var list: [ExportMessage] = []
        for i in 0..<1600 {
            let amount = String(i % 90 + 1)
            let arabic = i % 4 == 0
            var text: String = arabic ? "شراء " : "Purchase of SAR "
            text += amount
            text += arabic ? ".50 ر.س من متجر المثال رقم \(i)" : ".00 at \"Example/Shop\"\nBalance \(5000 - i).00"
            let chat: String = arabic ? "مصرف المثال" : "Example Bank"
            list.append(ExportMessage(date: start.addingTimeInterval(Double(i) * 3600.25), chat: chat, text: text))
        }
        list.append(ExportMessage(date: start.addingTimeInterval(9_000_000), chat: "Example Bank", text: ""))
        let longChat = String(repeating: "n", count: 2000), longText = String(repeating: "😀", count: 100_010)
        list.append(ExportMessage(date: start.addingTimeInterval(9_000_001), chat: longChat, text: longText))
        return list
    }

    func testAnUploadThatBreaksOffGoesOnAndArrivesOnce() async throws {
        let pairing = try pairing()
        let plan = UploadPlan(messages: messages)
        var sent = 0
        do {
            _ = try await Uploader(pairing: pairing) { request in
                if request.url.lastPathComponent == "part" {
                    if sent == 2 { throw URLError(.networkConnectionLost) }
                    sent += 1
                }
                return try await self.send(request)
            }.upload(plan) { _, _ in }
            XCTFail("it should have broken off")
        } catch {
            XCTAssertEqual(error as? UploadFailure, .offline)
        }

        var calls: [String] = []
        var arrived = 0
        let record: Uploader.Send = { request in
            let answer = try await self.send(request)
            let name = request.url.lastPathComponent
            calls.append(name)
            print("LIVE", name, answer.0, String(decoding: (answer.1 ?? Data()).prefix(200), as: UTF8.self))
            if name == "finish", let body = answer.1,
               let reply = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                arrived = reply["messages"] as? Int ?? 0
            }
            return answer
        }
        _ = try await Uploader(pairing: pairing, send: record).upload(plan) { _, _ in }
        XCTAssertEqual(calls, ["begin"] + Array(repeating: "part", count: plan.parts.count - 2) + ["finish"])
        XCTAssertEqual(arrived, plan.count)

        calls = []
        _ = try await Uploader(pairing: pairing, send: record).upload(plan) { _, _ in }
        XCTAssertEqual(calls, ["begin"])
    }

    func testThreeExportsWaiting() async throws {
        let pairing = try pairing()
        var failure: UploadFailure?
        var taken = 0
        while failure == nil && taken < 4 {
            let one = ExportMessage(date: Date(timeIntervalSince1970: 1_767_225_600), chat: "Example Bank",
                                    text: "waiting \(taken)")
            do {
                _ = try await Uploader(pairing: pairing, send: send).upload(UploadPlan(messages: [one])) { _, _ in }
                taken += 1
            } catch {
                failure = error as? UploadFailure
            }
        }
        XCTAssertEqual(failure, .tooManyWaiting, "after \(taken)")
    }

    func testAWrongToken() async throws {
        let pairing = try pairing("not-the-token")
        do {
            _ = try await Uploader(pairing: pairing, send: send).upload(UploadPlan(messages: messages)) { _, _ in }
            XCTFail()
        } catch {
            XCTAssertEqual(error as? UploadFailure, .wrongToken)
        }
    }

    /// Against a hasoub without the upload addresses.
    func testAnOlderServer() async throws {
        guard let old = ProcessInfo.processInfo.environment["HASOUB_OLD_URL"].flatMap(URL.init(string:)) else {
            throw XCTSkip("no older server named")
        }
        do {
            _ = try await Uploader(pairing: Pairing(url: old, token: "x")) { request in
                let answer = try await self.send(request)
                print("OLD", answer.0)
                return answer
            }.upload(UploadPlan(messages: messages)) { _, _ in }
            XCTFail()
        } catch {
            XCTAssertEqual(error as? UploadFailure, .serverTooOld)
        }
    }
}
