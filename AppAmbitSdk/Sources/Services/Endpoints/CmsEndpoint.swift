import Foundation

class CmsEndpoint: BaseEndpoint {

    init(contentType: String, queryItems: [(String, String)] = [], isSearch: Bool = false) {
        super.init()
        self.baseUrl = self.baseUrlCms
        self.method = .get

        let segment = Self.encode(contentType)
        let path = isSearch ? "/\(segment)/search" : "/\(segment)"
        let query = Self.query(from: queryItems)
        self.url = query.isEmpty ? path : "\(path)?\(query)"
    }

    init(contentType: String) {
        super.init()
        self.baseUrl = self.baseUrlCms
        self.url = "/\(Self.encode(contentType))"
        self.method = .get
    }

    // The CMS ignores filter names with percent-encoded brackets.
    static func query(from items: [(String, String)]) -> String {
        items.map { name, value in
            let encodedName = encode(name)
                .replacingOccurrences(of: "%5B", with: "[")
                .replacingOccurrences(of: "%5D", with: "]")
            return "\(encodedName)=\(encode(value))"
        }.joined(separator: "&")
    }

    private static let unreserved = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}
