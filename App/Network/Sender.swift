import Foundation
import HasoubCore

/// Posts one batch to hasoub's `POST /ingest`.
enum Sender {
    /// Refuses every redirect: URLSession would otherwise resend `X-Auth-Token` and the proxy
    /// headers to wherever the redirect points. A 3xx then counts as "keep the queue, retry".
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral   // no cookies or cache on disk
        config.timeoutIntervalForRequest = 25
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    /// One call of the export upload. A part takes hasoub a while to mask and store.
    static func post(_ built: IngestRequest) async throws -> (Int, Data?) {
        var request = URLRequest(url: built.url)
        request.httpMethod = "POST"
        request.httpBody = built.body
        request.timeoutInterval = 90
        for (name, value) in built.headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    static func send(pairing: Pairing, batch: [CapturedMessage]) async -> IngestOutcome {
        let built: IngestRequest
        do { built = try IngestRequest.make(pairing: pairing, batch: batch) }
        catch { return .retry(reason: K("The batch could not be built.")) }
        var request = URLRequest(url: built.url)
        request.httpMethod = "POST"
        request.httpBody = built.body
        for (name, value) in built.headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return IngestOutcome.from(status: status, body: data, sent: batch.count)
        } catch {
            return .retry(reason: IngestOutcome.explain(0))
        }
    }
}
