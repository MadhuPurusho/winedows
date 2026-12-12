import CryptoKit
import Foundation
import ImageIO

actor LibraryArtwork {
    static let shared = LibraryArtwork()
    private let session: URLSession
    private let cacheDirectory: URL
    private var missed: [String: Date] = [:]

    init(session: URLSession? = nil,
         cacheDirectory: URL = URL.cachesDirectory.appendingPathComponent("winedows/Library Artwork", isDirectory: true)) {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 9
        self.session = session ?? URLSession(configuration: config)
        self.cacheDirectory = cacheDirectory
    }

    func cover(for titles: [String], originalTitles: [String] = [], refresh: Bool) async -> Data? {
        guard let file = cacheFile(for: titles), !Task.isCancelled else { return nil }
        let key = file.lastPathComponent
        let cached = (try? Data(contentsOf: file)) ?? cacheFile(for: originalTitles).flatMap { try? Data(contentsOf: $0) }
        if !refresh {
            if let cached { return cached }
            if let lastMiss = missed[key], Date.now.timeIntervalSince(lastMiss) < 900 { return nil }
        }

        for title in titles {
            if Task.isCancelled { return nil }
            if let image = await steamCover(title), !Task.isCancelled {
                return save(image, to: file, key: key)
            }
            if Task.isCancelled { return nil }
            if let image = await gogCover(title), !Task.isCancelled {
                return save(image, to: file, key: key)
            }
            if Task.isCancelled { return nil }
            if let image = await epicCover(title), !Task.isCancelled {
                return save(image, to: file, key: key)
            }
        }

        if !Task.isCancelled { missed[key] = .now }
        return cached
    }

    private func cacheFile(for titles: [String]) -> URL? {
        guard !titles.isEmpty else { return nil }
        let key = SHA256.hash(data: Data(titles.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(key).appendingPathExtension("image")
    }

    private func save(_ image: Data, to file: URL, key: String) -> Data {
        if Task.isCancelled { return image }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? image.write(to: file, options: .atomic)
        missed[key] = nil
        return image
    }

    private func steamCover(_ title: String) async -> Data? {
        let request = request("https://store.steampowered.com/api/storesearch/",
                              ["term": title, "l": "english", "cc": "US"])
        guard let result: SteamSearch = await json(request),
              let app = result.items.first(where: { LibraryTitle.matches(title, $0.name) }) else { return nil }

        let payload = #"{"ids":[{"appid":\#(app.id)}],"context":{"language":"english","country_code":"US","steam_realm":1},"data_request":{"include_assets":true}}"#
        let assetRequest = self.request("https://api.steampowered.com/IStoreBrowseService/GetItems/v1/", ["input_json": payload])
        let resultAssets: SteamBrowse? = await json(assetRequest)
        let assets = resultAssets?.response.store_items.first?.assets
        let cdn = "https://shared.steamstatic.com/store_item_assets/"
        let base = cdn + "steam/apps/\(app.id)/"
        var urls: [String?] = []
        if let assets {
            for filename in [assets.library_capsule_2x, assets.library_capsule] {
                urls.append(filename.map { cdn + assets.asset_url_format.replacingOccurrences(of: "${FILENAME}", with: $0) })
            }
        }
        urls.append(base + "library_600x900.jpg")
        if let assets, let header = assets.header {
            urls.append(cdn + assets.asset_url_format.replacingOccurrences(of: "${FILENAME}", with: header))
        }
        urls += [base + "header.jpg", app.tiny_image]
        return await firstImage(urls)
    }

    private func gogCover(_ title: String) async -> Data? {
        let request = request("https://catalog.gog.com/v1/catalog",
                              ["query": "like:\(title)", "limit": "12", "locale": "en-US", "countryCode": "US",
                               "currencyCode": "USD", "productType": "in:game,pack"])
        guard let result: GOGSearch = await json(request),
              let product = result.products.first(where: { LibraryTitle.matches(title, $0.title) }) else { return nil }
        return await firstImage([product.coverVertical, product.coverHorizontal])
    }

    private func epicCover(_ title: String) async -> Data? {
        let query = """
            query BottleArtwork($keywords: String) {
              Catalog {
                searchStore(keywords: $keywords, country: "US", locale: "en-US",
                            category: "games/edition/base|software/edition/base", count: 12) {
                  elements { title keyImages { type url } }
                }
              }
            }
            """
        guard let body = try? JSONEncoder().encode(EpicQuery(query: query, variables: ["keywords": title])) else { return nil }
        var request = URLRequest(url: URL(string: "https://store.epicgames.com/graphql")!)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://store.epicgames.com", forHTTPHeaderField: "Origin")
        request.setValue("https://store.epicgames.com/en-US/browse", forHTTPHeaderField: "Referer")
        guard let result: EpicSearch = await json(request),
              let product = result.data.Catalog.searchStore.elements.first(where: { LibraryTitle.matches(title, $0.title) })
        else { return nil }

        let preferred = ["OfferImageTall", "DieselStoreFrontTall", "Thumbnail", "OfferImageWide", "DieselStoreFrontWide"]
        return await firstImage(preferred.map { kind in product.keyImages.first { $0.type == kind }?.url })
    }

    private func request(_ address: String, _ parameters: [String: String]) -> URLRequest? {
        var url = URLComponents(string: address)
        url?.queryItems = parameters.keys.sorted().map { URLQueryItem(name: $0, value: parameters[$0]) }
        let encodedQuery = url?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        url?.percentEncodedQuery = encodedQuery
        return url?.url.map { URLRequest(url: $0) }
    }

    private func json<T: Decodable>(_ request: URLRequest?) async -> T? {
        guard let request, let data = await response(request) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func firstImage(_ addresses: [String?]) async -> Data? {
        var seen = Set<URL>()
        for address in addresses.compactMap({ $0 }) {
            if Task.isCancelled { return nil }
            let secure = address.hasPrefix("//") ? "https:" + address : address
            guard let url = URL(string: secure), url.scheme == "https", seen.insert(url).inserted,
                  let data = await response(URLRequest(url: url)), data.count <= 10 * 1024 * 1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width >= 100, height >= 48, width <= 4096, height <= 4096
            else { continue }
            return data
        }
        return nil
    }

    private func response(_ request: URLRequest) async -> Data? {
        guard !Task.isCancelled, let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return data
    }
}

private struct SteamSearch: Decodable {
    struct Item: Decodable {
        let id: Int
        let name: String
        let tiny_image: String?
    }
    let items: [Item]
}

private struct SteamBrowse: Decodable {
    struct Response: Decodable {
        struct Item: Decodable {
            struct Assets: Decodable {
                let asset_url_format: String
                let library_capsule: String?
                let library_capsule_2x: String?
                let header: String?
            }
            let assets: Assets?
        }
        let store_items: [Item]
    }
    let response: Response
}

private struct GOGSearch: Decodable {
    struct Product: Decodable {
        let title: String
        let coverVertical: String?
        let coverHorizontal: String?
    }
    let products: [Product]
}

private struct EpicQuery: Encodable {
    let query: String
    let variables: [String: String]
}

private struct EpicSearch: Decodable {
    struct Payload: Decodable {
        struct Catalog: Decodable {
            struct Search: Decodable {
                struct Product: Decodable {
                    struct Image: Decodable {
                        let type: String
                        let url: String
                    }
                    let title: String
                    let keyImages: [Image]
                }
                let elements: [Product]
            }
            let searchStore: Search
        }
        let Catalog: Catalog
    }
    let data: Payload
}
