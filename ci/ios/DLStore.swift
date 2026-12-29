import Foundation
import StoreKit
import Network
#if DL_REVIEW && targetEnvironment(simulator)
import StoreKitTest
#endif

/// StoreKit is the authority. Never synthesize a purchase from product IDs,
/// cached prices, an ad callback or a client-supplied transaction identifier.
@MainActor @objc(DLStore) final class DLStore: NSObject {
    typealias Tx = StoreKit.Transaction
    private let prefix = "com.donerliman.oyun."
    private let monitor = NWPathMonitor()
    private var catalog = Set<String>()
    private var products = [String: Product]()
    private var uncommitted = [String: Tx]()
    private var reply: ((NSDictionary) -> Void)?
    private var enabled = false
    private var updating = false
    private var charging = false
    private var connected = false
    private var lastLookup: Date?
    private var listener: Task<Void, Never>?
    #if DL_REVIEW && targetEnvironment(simulator)
    private var reviewSession: SKTestSession?
    #endif

    @objc(start:reply:)
    func start(_ keys: [String], reply: @escaping (NSDictionary) -> Void) {
        guard listener == nil else { return }
        self.reply = reply
        enabled = Bundle.main.object(forInfoDictionaryKey: "DLVerifiedCatalog") as? Bool == true
        catalog = Set(keys.map { prefix + $0 })
        #if targetEnvironment(simulator)
        #if DL_REVIEW
        // Built only for the separate simulator target. Keep the Xcode test
        // session alive while the *normal* query and price formatting run.
        guard ProcessInfo.processInfo.environment["DL_PRICE_REVIEW"] == "1",
              ProcessInfo.processInfo.environment["DONER_QA"] == nil,
              let file = Bundle.main.url(forResource:"DLProducts", withExtension:"storekit"),
              let session = try? SKTestSession(contentsOf: file) else {
            NSLog("DL_REVIEW session unavailable")
            return
        }
        reviewSession = session
        session.resetToDefaultState()
        session.disableDialogs = true
        session.storefront = "TUR"
        session.locale = Locale(identifier: "tr_TR")
        guard session.storefront == "TUR" else { NSLog("DL_REVIEW storefront unavailable"); return }
        connected = true
        reply(["event":"online","value":true])
        Task { await query() }
        return
        #endif
        // Never contact the storefront in the offline scenario.
        if ProcessInfo.processInfo.environment["DONER_QA"] != nil {
            reply(["event":"online","value":false])
            return
        }
        #endif
        listener = Task { [weak self] in
            for await result in Tx.updates {
                guard let self = self else { return }
                self.receive(result)
            }
        }
        Task { await recover() }
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self = self else { return }
                self.connected = path.status == .satisfied
                self.reply?(["event":"online", "value":self.connected])
                if self.connected { await self.query() }
                else { self.products.removeAll(); self.lastLookup = nil }
            }
        }
        monitor.start(queue: DispatchQueue(label:"liman.connectivity"))
    }

    private func status(_ sku: String, _ value: String) {
        reply?(["event":"purchase", "sku":sku, "value":value])
    }

    private func allowed(_ id: String, _ type: Product.ProductType) -> Bool {
        catalog.contains(id) && type == (id == prefix + "removeads" ? .nonConsumable : .consumable)
    }

    private func query() async {
        guard connected, !updating, enabled else { return }
        if let time = lastLookup, Date().timeIntervalSince(time) < 4 { return }
        lastLookup = Date()
        updating = true
        defer { updating = false }
        do {
            let list = try await Product.products(for: Array(catalog))
            products.removeAll()
            guard connected else { return }
            for product in list where allowed(product.id, product.type) && !product.displayPrice.isEmpty {
                products[String(product.id.dropFirst(prefix.count))] = product
            }
            #if DL_REVIEW && targetEnvironment(simulator)
            guard list.count == 8, products.count == 8,
                  list.allSatisfy({ $0.priceFormatStyle.currencyCode == "TRY" }) else {
                NSLog("DL_REVIEW StoreKit returned %d products", list.count)
                return
            }
            NSLog("DL_REVIEW validated eight StoreKit products in TRY")
            #endif
            reply?(["event":"prices", "prices":products.mapValues { $0.displayPrice }])
        } catch {
            products.removeAll()
            reply?(["event":"prices", "prices":[String:String]()])
            status("", "STORE_ERROR")
        }
    }

    @discardableResult
    private func receive(_ result: VerificationResult<Tx>, expected: String = "") -> Bool {
        guard case .verified(let tx) = result, allowed(tx.productID, tx.productType),
              tx.appBundleID == Bundle.main.bundleIdentifier,
              expected.isEmpty || tx.productID == prefix + expected else {
            status(expected, "INVALID_ORDER")
            return false
        }
        let id = String(tx.id)
        let sku = String(tx.productID.dropFirst(prefix.count))
        uncommitted[id] = tx
        reply?(["event":"verified", "id":id, "sku":sku, "revoked":tx.revocationDate != nil])
        return true
    }

    private func recover() async {
        for await result in Tx.unfinished { receive(result) }
        await entitlements(restoring: false)
    }

    private func entitlements(restoring: Bool) async {
        var found = false
        var trustworthy = true
        for await item in Tx.currentEntitlements {
            if case .verified(let tx) = item {
                guard tx.productID == prefix + "removeads", tx.revocationDate == nil else { continue }
                found = receive(item)
                trustworthy = trustworthy && found
            } else { trustworthy = false }
        }
        reply?(["event":"entitlements","complete":trustworthy])
        if restoring {
            status("restore", !trustworthy ? "INVALID_ORDER" : (found ? "RESTORED_ADS" : "NO_REMOVE"))
        }
    }

    @objc(handle:)
    func handle(_ row: NSDictionary) {
        #if targetEnvironment(simulator)
        // No transactions, sync, refresh or finishes in the review harness.
        if ProcessInfo.processInfo.environment["DL_PRICE_REVIEW"] != nil ||
           ProcessInfo.processInfo.environment["DONER_QA"] != nil { return }
        #endif
        let sku = row["sku"] as? String ?? ""
        switch row["op"] as? String {
        case "refresh":
            Task { await recover(); await query() }
        case "finish":
            guard let id = row["id"] as? String, let tx = uncommitted[id],
                  tx.productID == prefix + sku else { return }
            uncommitted.removeValue(forKey:id)
            Task { await tx.finish() }
        case "restore":
            guard !charging, connected else { status("restore","STORE_ERROR"); return }
            charging = true
            Task {
                defer { charging = false }
                do {
                    try await AppStore.sync()
                    await entitlements(restoring:true)
                } catch { status("restore","STORE_ERROR") }
            }
        case "buy":
            guard enabled, !charging, connected, let product = products[sku],
                  let quote = row["quote"] as? String, product.displayPrice == quote else {
                status(sku, "STORE_ERROR")
                return
            }
            charging = true
            Task {
                defer { charging = false }
                do {
                    switch try await product.purchase() {
                    case .success(let result): receive(result, expected:sku)
                    case .userCancelled: status(sku, "STORE_CANCELED")
                    case .pending: status(sku, "ASK_PENDING")
                    @unknown default: status(sku, "STORE_ERROR")
                    }
                } catch { status(sku, "STORE_ERROR") }
            }
        default: break
        }
    }
}
