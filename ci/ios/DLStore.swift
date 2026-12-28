import Foundation
import StoreKit
import Network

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

    @objc(start:reply:)
    func start(_ keys: [String], reply: @escaping (NSDictionary) -> Void) {
        guard listener == nil else { return }
        self.reply = reply
        enabled = Bundle.main.object(forInfoDictionaryKey: "DLVerifiedCatalog") as? Bool == true
        catalog = Set(keys.map { prefix + $0 })
        #if targetEnvironment(simulator)
        // The harness proves gameplay when the storefront is offline. Its Godot
        // engine also denies TCP/UDP/DNS. Never contact Apple in this run.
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
