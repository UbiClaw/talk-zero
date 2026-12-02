import Foundation

@main
struct PublicReleaseLinksChecks {
    static func main() {
        let home = PublicReleaseLinks.homepage
        assert(PublicReleaseLinks.downloadURL(nil) == home)
        assert(PublicReleaseLinks.downloadURL(home.absoluteString + "/").host == home.host)
        for value in ["https://github.com/hoonably/talk-zero/releases/latest", "http://ubiclaw.pages.dev/app/talk-zero",
                      "https://ubiclaw.pages.dev.evil.test/app/talk-zero", "https://user@ubiclaw.pages.dev/app/talk-zero",
                      "https://ubiclaw.pages.dev/app/talk-zero?token=private", "https://ubiclaw.pages.dev:443/app/talk-zero",
                      "https://ubiclaw.pages.dev/app/talk-zero/downloads/other.dmg"] {
            assert(PublicReleaseLinks.downloadURL(value) == home)
        }
        let report = PublicReleaseLinks.reportURL("mailto:hoonably@unist.ac.kr", title: "버그", body: "문제 & details")!
        let fields = URLComponents(url: report, resolvingAgainstBaseURL: false)!
        assert(fields.scheme == "mailto" && fields.path == PublicReleaseLinks.email)
        assert(fields.queryItems?.first(where: { $0.name == "body" })?.value == "문제 & details")
        for invalid in ["mailto:attacker@example.com", "https://github.com/hoonably/talk-zero/issues/new",
                        "mailto:hoonably@unist.ac.kr?bcc=attacker@example.com"] {
            assert(PublicReleaseLinks.reportURL(invalid, title: "", body: "") == home)
        }
        print("Public release links passed: own homepage, verified support address and no private/authenticated endpoints")
    }
}
