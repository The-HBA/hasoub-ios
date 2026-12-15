import Foundation
import HasoubCore

/// Posts one batch to hasoub's `POST /ingest`.
enum Sender {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral   // no cookies or cache on disk
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func send(pairing: Pairing, batch: [CapturedMessage]) async -> IngestOutcome {
        let built: IngestRequest
        do { built = try IngestRequest.make(pairing: pairing, batch: batch) }
        catch { return .retry(reason: "The batch could not be built.") }
        var request = URLRequest(url: built.url)
        request.httpMethod = "POST"
        request.httpBody = built.body
        for (name, value) in built.headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return IngestOutcome.from(status: status, body: data)
        } catch {
            return .retry(reason: IngestOutcome.explain(0))
        }
    }
}
