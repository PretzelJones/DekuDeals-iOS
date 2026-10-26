import XCTest

final class FormatURLTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: "https://www.dekudeals.com" + s)! }

    func testListsUseFilterFormat() {
        XCTAssertEqual(FormatURL.setting(.physical, on: url("/games?sort=hottest&page=3")).absoluteString,
                       "https://www.dekudeals.com/games?sort=hottest&filter%5Bformat%5D=physical&include%5Ball_platforms%5D=true&include%5Ball_formats%5D=true")
        XCTAssertEqual(FormatURL.format(of: url("/games?filter%5Bformat%5D=digital")), .digital)
        XCTAssertEqual(FormatURL.format(of: url("/games")), .all)
    }

    func testGamePagesUsePlainFormat() {
        XCTAssertEqual(FormatURL.setting(.digital, on: url("/items/returnal")).absoluteString,
                       "https://www.dekudeals.com/items/returnal?format=digital")
        XCTAssertEqual(FormatURL.setting(.all, on: url("/items/returnal?format=physical")).absoluteString,
                       "https://www.dekudeals.com/items/returnal")
    }

    func testOtherPagesAreLeftAlone() {
        XCTAssertNil(FormatURL.format(of: url("/account")))
        XCTAssertEqual(FormatURL.setting(.physical, on: url("/account")), url("/account"))
        XCTAssertNil(FormatURL.redirect(url("/account"), chosen: .physical))
    }

    func testRedirectAddsTheChosenFormatOnlyWhenMissing() {
        XCTAssertEqual(FormatURL.redirect(url("/games?sort=hottest"), chosen: .physical)?.absoluteString,
                       "https://www.dekudeals.com/games?sort=hottest&filter%5Bformat%5D=physical&include%5Ball_platforms%5D=true&include%5Ball_formats%5D=true")
        let done = "&include%5Ball_platforms%5D=true&include%5Ball_formats%5D=true"
        XCTAssertNil(FormatURL.redirect(url("/games?filter%5Bformat%5D=digital" + done), chosen: .physical))
        XCTAssertNil(FormatURL.redirect(url("/hottest?" + String(done.dropFirst())), chosen: .all))
        XCTAssertEqual(FormatURL.redirect(url("/hottest"), chosen: .all)?.absoluteString,
                       "https://www.dekudeals.com/hottest?include%5Ball_platforms%5D=true&include%5Ball_formats%5D=true")
        XCTAssertNil(FormatURL.redirect(url("/wishlist"), chosen: .all))
    }

    func testSearchShowsEveryFormat() {
        XCTAssertNil(FormatURL.redirect(url("/search?q=the+quarry"), chosen: .physical))
        XCTAssertEqual(FormatURL.setting(.physical, on: url("/search?q=x")), url("/search?q=x"))
    }
}
