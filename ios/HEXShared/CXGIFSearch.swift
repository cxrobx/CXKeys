import Foundation

/// Commons accepts submitted searches, a starter topic and saved file titles.
enum CXGIFSearch {
    struct Result: Identifiable, Equatable {
        let url: URL
        let source: URL
        let title: String
        var id: URL { url }
        var item: CXGIFItem {
            CXGIFItem(id: title, provider: .commons, kind: .gif, title: title,
                      preview: url, original: url, source: source, credit: "")
        }
    }

    private struct Response: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct Info: Decodable {
                    let url: URL
                    let descriptionurl: URL
                    let size, width, height: Int
                    let mime: String
                    let duration: Double?
                }
                let title: String
                let imageinfo: [Info]?
            }
            let pages: [Page]
        }
        let query: Query?
        let error: Failure?
        struct Failure: Decodable { let code: String }
    }

    static func results(_ data: Data) throws -> [Result] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.error == nil else { throw URLError(.badServerResponse) }
        return (response.query?.pages ?? []).compactMap { page in
            guard let image = page.imageinfo?.first, image.mime == "image/gif",
                  image.url.scheme == "https", image.url.host == "upload.wikimedia.org",
                  image.descriptionurl.scheme == "https", image.descriptionurl.host == "commons.wikimedia.org",
                  (image.duration ?? 0) > 0, (1...CXGIFDecoder.maxBytes).contains(image.size),
                  (1...1600).contains(image.width), (1...1600).contains(image.height)
            else { return nil }
            return Result(url: image.url, source: image.descriptionurl,
                          title: String(page.title.dropFirst(5)))
        }
    }

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("CXKeys/1.0 (https://github.com/cxrobx/CXKeys)", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func search(_ query: String) async throws -> [Result] {
        let term = String(query.prefix(60)).lowercased()
        do {
            let matches = try await fetch(term)
            if !matches.isEmpty { return matches }
        } catch let error as URLError where error.code == .badServerResponse {
            // Commons can reject an expensive query. Retry once with a narrower title search.
            try await Task.sleep(for: .seconds(1))
        }
        try Task.checkCancellation()
        return try await fetch("intitle:" + term)
    }

    static func lookup(_ ids: [String]) async throws -> [Result] {
        let names = ids.filter { !$0.contains("|") }.prefix(50).map { "File:" + $0 }
        guard !names.isEmpty else { return [] }
        let entries = try await requestResults([("action", "query"), ("titles", names.joined(separator: "|")),
            ("prop","imageinfo"), ("iiprop","url|size|mime"), ("format","json"), ("formatversion","2")])
        return ids.compactMap { id in entries.first { $0.title == id } }
    }

    private static func fetch(_ term: String) async throws -> [Result] {
        let parameters = [("action","query"), ("generator","search"),
                          ("gsrsearch",term + " filemime:image/gif"), ("gsrnamespace","6"),
                          ("gsrlimit","30"), ("prop","imageinfo"), ("iiprop","url|size|mime"),
                          ("format","json"), ("formatversion","2")]
        return try await requestResults(parameters)
    }

    private static func requestResults(_ parameters: [(String, String)]) async throws -> [Result] {
        var url = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        url.percentEncodedQueryItems = parameters.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: allowed))
        }
        guard let address = url.url else { throw URLError(.badURL) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, _) = try await session.data(for: request(address))
        return try results(data)
    }
}
