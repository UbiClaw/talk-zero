import Foundation

/// Public destinations stay usable without access to the private source repository.
enum PublicReleaseLinks {
    static let homepage = URL(string: "https://ubiclaw.pages.dev/app/talk-zero")!
    static let email = "hoonably@unist.ac.kr"

    static func downloadURL(_ configured: String?) -> URL {
        guard let configured, let url = URL(string: configured), url.scheme == "https",
              url.host == homepage.host, url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil,
              url.absoluteString == homepage.absoluteString || url.absoluteString == homepage.absoluteString + "/" else { return homepage }
        return url
    }

    static func reportURL(_ configured: String?, title: String, body: String) -> URL? {
        guard var components = URLComponents(string: configured ?? "mailto:" + email),
              components.scheme == "mailto", components.path == email,
              components.host == nil, components.user == nil, components.password == nil,
              components.port == nil, components.query == nil, components.fragment == nil else { return homepage }
        components.queryItems = [URLQueryItem(name: "subject", value: "[Talk Zero · " + title + "]"),
                                 URLQueryItem(name: "body", value: body)]
        return components.url
    }
}
