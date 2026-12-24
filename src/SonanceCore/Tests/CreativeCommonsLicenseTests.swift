import XCTest
@testable import SonanceCore

final class CreativeCommonsLicenseTests: XCTestCase {
    private func name(_ url: String) -> String? {
        return CreativeCommonsLicense(url: url)?.name
    }

    func testTheUsualAddresses() {
        XCTAssertEqual(name("http://creativecommons.org/licenses/by-nc-nd/3.0/"), "CC BY-NC-ND 3.0")
        XCTAssertEqual(name("https://creativecommons.org/licenses/by-sa/4.0"), "CC BY-SA 4.0")
        XCTAssertEqual(name(" https://www.creativecommons.org/licenses/by/2.5/it/deed.it "), "CC BY 2.5 IT")
        XCTAssertEqual(name("http://creativecommons.org/licenses/by-nc/3.0/deed.en"), "CC BY-NC 3.0")
        XCTAssertEqual(name("http://creativecommons.org/publicdomain/zero/1.0/"), "CC0 1.0")
        XCTAssertEqual(name("http://creativecommons.org/publicdomain/mark/1.0/"), "Public Domain Mark 1.0")
        XCTAssertEqual(name("http://creativecommons.org/licenses/publicdomain/"), "Public Domain")
        XCTAssertEqual(name("http://creativecommons.org/licenses/sampling+/1.0/"), "CC Sampling+ 1.0")
    }

    func testVersionOneKeepsItsAddressAndReadsInTodaysOrder() {
        let license: CreativeCommonsLicense? = CreativeCommonsLicense(
            url: "http://creativecommons.org/licenses/by-nd-nc/1.0/")
        XCTAssertEqual(license?.name, "CC BY-NC-ND 1.0")
        XCTAssertEqual(license?.url, "https://creativecommons.org/licenses/by-nd-nc/1.0/")
    }

    func testTheAddressIsAlwaysHTTPSAndReadsBack() {
        for url: String in [
            "http://creativecommons.org/licenses/by-nc-sa/3.0/de/", "http://creativecommons.org/publicdomain/zero/1.0/",
            "http://creativecommons.org/licenses/publicdomain/",
        ] {
            let license: CreativeCommonsLicense? = CreativeCommonsLicense(url: url)
            XCTAssertEqual(license?.url, url.replacingOccurrences(of: "http://", with: "https://"))
            XCTAssertEqual(CreativeCommonsLicense(url: license?.url ?? ""), license)
        }
    }

    func testAnythingElseIsNoLicence() {
        for url: String in [
            "", "all rights reserved", "https://example.org/licenses/by/4.0/",
            "https://creativecommons.org.example.org/licenses/by/4.0/",
            "https://example.org/creativecommons.org/licenses/by/4.0/", "https://creativecommons.org/",
            "https://creativecommons.org/licenses/by/", "https://creativecommons.org/licenses/by-nd-sa/4.0/",
            "https://creativecommons.org/licenses/nc/4.0/", "https://creativecommons.org/licenses/sampling/1.0/",
            "https://creativecommons.org/licenses/by-xx/4.0/", "https://creativecommons.org/publicdomain/zero/",
        ] {
            XCTAssertNil(CreativeCommonsLicense(url: url), url)
        }
    }
}
