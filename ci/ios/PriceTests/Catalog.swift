import Foundation
import StoreKit
import StoreKitTest
import XCTest

final class Catalog: XCTestCase {
    // Local StoreKit in Xcode. Do not buy or restore anything or query live storefront accounts.
    func testTurkishProductPrices() async throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "DLProducts", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: file)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.storefront = "TUR"
        session.locale = Locale(identifier: "tr_TR")
        defer { session.resetToDefaultState() }
        let prefix = "com.donerliman.oyun."
        let cents = ["diamonds20":1999, "diamonds60":4999, "diamonds150":9999, "diamonds400":19999,
                     "gold500":1999, "gold1500":4999, "gold4000":9999, "removeads":9999]
        let ids = Set(cents.keys.map { prefix + $0 })
        XCTAssertEqual(session.storefront, "TUR")
        guard session.storefront == "TUR" else { return }
        let products = try await Product.products(for: ids)
        XCTAssertEqual(Set(products.map { $0.id }), ids)
        XCTAssertEqual(products.count, 8)
        for product in products.sorted(by: { $0.id < $1.id }) {
            let key = String(product.id.dropFirst(prefix.count))
            let amount = try XCTUnwrap(cents[key])
            XCTAssertEqual(product.type, key == "removeads" ? .nonConsumable : .consumable)
            XCTAssertEqual(product.price * 100, Decimal(amount))
            XCTAssertEqual(product.priceFormatStyle.currencyCode, "TRY")
            XCTAssertFalse(product.displayPrice.isEmpty)
            print("STOREKIT_LOCAL \(key) \(product.displayPrice) \(product.priceFormatStyle.currencyCode)")
        }
    }
}
