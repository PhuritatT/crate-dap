import Foundation

/// Intercept every request in this session. No DNS lookup, real artist or external catalogue.
private final class CatalogueStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.scheme == "https", url.host == "itunes.apple.com",
            url.path == "/search",
            let pairs = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            pairs.count == 4, pairs.contains(URLQueryItem(name: "entity", value: "album")),
            pairs.contains(URLQueryItem(name: "country", value: "JP")),
            pairs.contains(URLQueryItem(name: "limit", value: "100")),
            let term = pairs.first(where: { $0.name == "term" })?.value
        else {
            client?.urlProtocol(self, didFailWithError: CheckFailure("Bad catalogue request"))
            return
        }
        let payload = Data(
            #"{"results":[{"artistName":"Brass Orchard","collectionName":"Sidewalk Radio","collectionId":1}]}"#
                .utf8)
        let code = term == "Test & 日本" || term == "Large" ? 200 : 503
        let response = HTTPURLResponse(
            url: url, statusCode: code, httpVersion: nil,
            headerFields: ["Content-Length": String(term == "Large" ? 2_000_001 : payload.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }
}

func testCatalogue() async throws {
    let options = URLSessionConfiguration.ephemeral
    options.protocolClasses = [CatalogueStub.self]
    let client = URLSession(configuration: options)
    defer { client.invalidateAndCancel() }
    let catalogue = Discovery(client: client)
    let request = " Test & 日本 "
    let albums = try await catalogue.albums(request, country: "JP")
    try check(
        albums.count == 1 && albums.first?.lookup == testAlbum.lookup, "Decode the expected catalogue fields")
    let repeated = try await catalogue.albums(request, country: "JP")
    try check(repeated.first?.id == 1, "Memoized query")
    do {
        _ = try await catalogue.albums("Too soon", country: "JP")
        throw CheckFailure("Throttle repeated requests")
    } catch let error as Issue {
        try check(error.localizedDescription.contains("three seconds"), "Lookup throttle")
    }
    for name in ["Large", "Service down"] {
        do {
            _ = try await Discovery(client: client).albums(name, country: "JP")
            throw CheckFailure("Reject unavailable and oversized replies")
        } catch let error as Issue {
            try check(error.localizedDescription.contains("unavailable"), "Unusable response")
        }
    }
}
