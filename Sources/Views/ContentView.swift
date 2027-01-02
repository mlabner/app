import SwiftUI
import Security
import PhotosUI
import Vision
import UniformTypeIdentifiers
import UIKit
import ImageIO
import Network
import Charts
import PDFKit
import MessageUI

private extension Color {
    static let brandBg = Color(red: 13 / 255, green: 13 / 255, blue: 15 / 255)             // #0D0D0F
    static let brandSurface = Color(red: 21 / 255, green: 21 / 255, blue: 25 / 255)        // #151519
    static let brandSurfaceElevated = Color(red: 28 / 255, green: 28 / 255, blue: 34 / 255) // #1C1C22
    static let brandPink = Color(red: 244 / 255, green: 194 / 255, blue: 194 / 255)        // #F4C2C2
    static let brandBorder = Color(red: 244 / 255, green: 194 / 255, blue: 194 / 255).opacity(0.20)
    static let brandText = Color(red: 247 / 255, green: 245 / 255, blue: 242 / 255)        // #F7F5F2
    static let brandMuted = Color(red: 184 / 255, green: 179 / 255, blue: 174 / 255)       // #B8B3AE
}

private extension ShapeStyle where Self == Color {
    static var brandBg: Color { Color.brandBg }
    static var brandSurface: Color { Color.brandSurface }
    static var brandSurfaceElevated: Color { Color.brandSurfaceElevated }
    static var brandPink: Color { Color.brandPink }
    static var brandBorder: Color { Color.brandBorder }
    static var brandText: Color { Color.brandText }
    static var brandMuted: Color { Color.brandMuted }
}


struct BookingItem: Identifiable, Decodable {
    let uid: String
    let title: String
    let service: String? // everything they picked, when that's more than the title says
    let clientName: String?
    let startTime: Date
    let priceCents: Int?
    let email: String?
    let absent: Bool?
    let pending: Bool? // waiting for the client to save a card
    let canceledAt: Date? // only for late cancellations
    let feeCharged: Bool?
    let cancelReason: String?
    let needsCard: Bool? // confirmed, but there's no card on file
    let cardAsked: Bool? // they were asked to save one
    let requested: Bool? // card saved, waiting for you to confirm
    let allergies: String? // only for a request. After that, it's in their client file
    let medications: String?

    var id: String { uid }
    var services: String { service ?? title }

    enum CodingKeys: String, CodingKey {
        case uid, title, service, clientName, startTime, priceCents, email, absent, pending
        case canceledAt, feeCharged, cancelReason, needsCard, cardAsked
        case requested, allergies, medications
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uid = try c.decode(String.self, forKey: .uid)
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending)
        requested = try c.decodeIfPresent(Bool.self, forKey: .requested)
        allergies = try c.decodeIfPresent(String.self, forKey: .allergies)
        medications = try c.decodeIfPresent(String.self, forKey: .medications)
        needsCard = try c.decodeIfPresent(Bool.self, forKey: .needsCard)
        cardAsked = try c.decodeIfPresent(Bool.self, forKey: .cardAsked)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        absent = try c.decodeIfPresent(Bool.self, forKey: .absent)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Appointment"
        service = try c.decodeIfPresent(String.self, forKey: .service)
        clientName = try c.decodeIfPresent(String.self, forKey: .clientName)
        priceCents = try c.decodeIfPresent(Int.self, forKey: .priceCents)

        let rawDate = try c.decode(String.self, forKey: .startTime)
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        isoPlain.formatOptions = [.withInternetDateTime]

        feeCharged = try c.decodeIfPresent(Bool.self, forKey: .feeCharged)
        cancelReason = try c.decodeIfPresent(String.self, forKey: .cancelReason)
        let canceled = try c.decodeIfPresent(String.self, forKey: .canceledAt)
        canceledAt = canceled.flatMap { isoFrac.date(from: $0) ?? isoPlain.date(from: $0) }

        if let parsed = isoFrac.date(from: rawDate) ?? isoPlain.date(from: rawDate) {
            startTime = parsed
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .startTime,
                in: c,
                debugDescription: "Invalid ISO8601 date: \(rawDate)"
            )
        }
    }
}

@MainActor private let isPad = UIDevice.current.userInterfaceIdiom == .pad

// "$1,250.50" becomes 1250.5. The iPad keyboard has every key, so extra symbols are allowed.
private func dollars(_ text: String) -> Double? {
    let cleaned = text.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: "$", with: "")
        .replacingOccurrences(of: ",", with: "")
    guard let value = Double(cleaned), value.isFinite else { return nil }
    return value
}

private func unreadable(_ text: String) -> Bool {
    !text.trimmingCharacters(in: .whitespaces).isEmpty && dollars(text) == nil
}

private func cleanAmount(_ text: String) -> String {
    guard let value = dollars(text) else { return "0.00" }
    return String(format: "%.2f", value)
}

// Two columns on a full-size iPad window, one on an iPhone or a narrow iPad window.
private struct Columns<Left: View, Right: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        let layout = isPad && sizeClass == .regular
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 16) { left }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 16) { right }
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

// The same idea for screens made of list sections.
private struct ColumnLists<Left: View, Right: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        if isPad && sizeClass == .regular {
            HStack(spacing: 0) {
                List { left }
                List { right }
            }
        } else {
            List {
                left
                right
            }
        }
    }
}

// Reloads after the app was in the background, so changes from the other device show up.
// Brief interruptions, like a Face ID prompt, don't count as leaving.
private struct ReloadOnReturn: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasAway = false
    let action: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if phase == .background { wasAway = true }
            if phase == .active && wasAway {
                wasAway = false
                Task { await action() }
            }
        }
    }
}

private extension View {
    func reloadOnReturn(_ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(ReloadOnReturn(action: action))
    }
}

// The iPad's side menu.
private struct SideMenu: View {
    @Binding var tab: AppTab
    let showToday: Bool
    let requests: Int
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if showToday { item("Today", "sun.max", .today) }
            item(requests > 0 ? "Bookings (\(requests))" : "Bookings", "calendar", .bookings)
            item("Supplies", "shippingbox", .receipts)
            item("Money", "dollarsign.circle", .money)
            item("Clients", "person.2", .clients)
            Spacer()
            Button(action: openSettings) { label("Settings", "gearshape", selected: false) }
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 24)
        .frame(width: 100)
        .frame(maxHeight: .infinity)
        .background(Color.brandSurface.ignoresSafeArea())
    }

    private func item(_ title: String, _ icon: String, _ value: AppTab) -> some View {
        Button { tab = value } label: { label(title, icon, selected: tab == value) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(tab == value ? .isSelected : [])
    }

    private func label(_ title: String, _ icon: String, selected: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title2)
            Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .foregroundStyle(selected ? Color.brandPink : Color.brandMuted)
        .background(selected ? Color.brandSurfaceElevated : Color.clear, in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
        .hoverEffect()
    }
}

struct ReceiptLogEntry: Identifiable, Codable, Equatable {
    let id: UUID
    var serverId: String?
    let timestamp: Date
    var vendor: String
    var total: String
    var taxPaid: String
    var category: String
    var needsUseTaxReview: Bool
    var hasPhoto: Bool
    var httpStatus: Int
    var serverResponse: String
    // Still has to reach the server. Optional so receipts saved by older versions still load.
    var pending: Bool?
    var deleted: Bool?

    // The same id every time it's sent, so a retry never makes a second copy.
    var syncId: String { serverId ?? id.uuidString.lowercased() }

    func hasSameDetails(as other: ReceiptLogEntry) -> Bool {
        vendor == other.vendor && total == other.total && taxPaid == other.taxPaid
            && category == other.category && needsUseTaxReview == other.needsUseTaxReview
    }
}

private struct ReceiptSaveResponse: Decodable {
    let id: String?
    let photoKey: String?
}

private enum AppTab: Hashable {
    case today, bookings, receipts, money, clients
}

private extension UIImage.Orientation {
    var forVision: CGImagePropertyOrientation {
        switch self {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

// Finds the total and sales tax in the text of a receipt.
private struct ReceiptText {
    let rows: [String]

    // Words and their amounts are often read as separate pieces, so join pieces at the same height.
    static func rows(from pieces: [VNRecognizedTextObservation]) -> [String] {
        var rows: [[VNRecognizedTextObservation]] = []
        for piece in pieces.sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            if let last = rows.last?.last,
               abs(last.boundingBox.midY - piece.boundingBox.midY) < min(last.boundingBox.height, piece.boundingBox.height) * 0.6 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
        }.filter { !$0.isEmpty }
    }

    private func has(_ pattern: String, _ row: String) -> Bool {
        row.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // Every dollar amount in a row. Percentages like 10.25% don't count.
    private func amounts(_ row: String) -> [Double] {
        guard let regex = try? NSRegularExpression(pattern: "[0-9]+(,[0-9]{3})*\\.[0-9]{2}(?![0-9]|\\s?%)") else { return [] }
        let text = row as NSString
        return regex.matches(in: row, range: NSRange(location: 0, length: text.length)).compactMap {
            Double(text.substring(with: $0.range).replacingOccurrences(of: ",", with: ""))
        }
    }

    var total: Double? {
        let named = rows.filter { has("\\btotal\\b", $0) && !has("sub\\s*-?\\s*total|tax|saving|discount", $0) }
        return named.compactMap { amounts($0).last }.max() ?? rows.flatMap(amounts).max()
    }

    var tax: Double? {
        let named = rows.filter {
            has("\\btax\\b", $0) && !has("before tax|tax id|exempt|non-?\\s?tax|incl|sub\\s*-?\\s*total", $0)
        }
        let summary = named.filter { has("total (sales )?tax|tax total", $0) }.compactMap { amounts($0).last }.last
        let lines = named.compactMap { amounts($0).last }
        guard let tax = summary ?? (lines.isEmpty ? nil : lines.reduce(0, +)) else { return nil }
        // More tax than the whole receipt means it was misread, so leave it blank.
        if let total, tax >= total { return nil }
        return tax
    }
}

private struct ReceiptPage: Decodable {
    struct Item: Decodable {
        let id: String
        let createdAt: String?
        let vendor: String
        let total: String
        let taxPaid: String
        let category: String
        let needsUseTaxReview: Bool
        let photoKey: String?
    }
    let receipts: [Item]
    let cursor: String?
}

// Keeps replies in memory only. The shared session can save copies in the app's files,
// and a sandbox escape in another app could read those.
let privateSession: URLSession = {
    let setup = URLSessionConfiguration.ephemeral
    setup.urlCache = nil
    return URLSession(configuration: setup)
}()

let defaultWorkerURL = "https://estheticsbykel.com"

func workerBase(_ address: String) -> String? {
    let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    // Keep only https://host, so a pasted path (like /api/stripe-webhook) can't break requests.
    guard let parts = URLComponents(string: trimmed), parts.scheme == "https",
          let host = parts.host else { return nil }
    return "https://" + host
}

struct ContentView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var workerBaseURL = KeychainStore.address
    @State private var tokenInput = ""
    @State private var statusMessage = "Ready"

    // The Today tab stays until a successful load shows nothing booked today.
    @State private var tab = AppTab.today
    @State private var showToday = true
    @State private var showSettings = false

    // Bookings state
    @State private var bookings: [BookingItem] = []
    @State private var lateCancels: [BookingItem]? = [] // nil when they couldn't be loaded
    @State private var selectedBookingUID = ""
    @State private var matchBanner = "Tap Refresh Bookings to load today's schedule."
    @State private var isLoadingBookings = false
    @State private var stock: [StockItem]? // the inventory, nil until it loads
    @State private var stockFailed = false
    @State private var stockSaving = 0 // changes on their way to the server
    @State private var stockUnsure = false // the counts need a fresh look once those are done
    @State private var showInventory = false
    @State private var remindersOn = KeychainStore.supplyReminders
    @State private var stockFrom: String? // the store on the receipt you just saved
    @State private var waitlist: [Waiting]? // nil until it loads
    @State private var waitlistFailed = false
    @State private var bookingsRequest = 0 // only the newest answer is used, so a slow old one can't replace it
    @State private var isChargingNoShow = false
    @State private var bookingNote = "" // shown as an alert on Bookings
    @State private var bookingsLoaded = false
    @State private var bookingsStale = false // the last refresh didn't work
    @State private var filesSynced = true // false when new booking answers couldn't be added to client files

    // Receipts state
    @State private var receiptVendor = ""
    @State private var receiptTotal = ""
    @State private var receiptTax = ""
    @State private var receiptCategory = "supplies"
    @State private var noTax = false
    @State private var capturedPhoto: UIImage?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var isOCRRunning = false
    @State private var isSavingReceipt = false
    // Receipts live on the server. Here they're only in memory.
    @State private var receiptLogs = OldReceipts.waiting.map(\.entry)
    @State private var receiptPhotos = OldReceipts.photos // not uploaded yet
    @State private var receiptsLoaded = false
    @State private var receiptsFailed = false
    @State private var receiptNote = "" // shown as an alert on Receipts
    @State private var isSyncingReceipts = false
    @State private var syncAgain = false // something changed while a send was running
    // Goes up with every local change, so an older list from the server is never used over it.
    @State private var receiptChanges = 0

    private var settingsScreen: some View {
        OpsTab(
                api: { path, method, body in await callWorker(path: path, method: method, body: body) },
                workerBaseURL: $workerBaseURL,
                tokenInput: $tokenInput,
                statusMessage: statusMessage,
                onSaveToken: {
                    let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !token.isEmpty else { return }
                    guard KeychainStore.save(token) else {
                        statusMessage = "Keychain didn't save the token. Try again."
                        return
                    }
                    tokenInput = ""
                    dismissKeyboard()
                    statusMessage = "Saved Worker token to Keychain"
                    Task {
                        await loadBookings()
                        await syncReceipts()
                        await restoreReceipts()
                    }
                }
            )
    }

    // The side menu replaces the tab bar on a full-size iPad window.
    private var hasSideMenu: Bool { isPad && sizeClass == .regular }
    private var tabBar: Visibility { hasSideMenu ? .hidden : .automatic }

    private var requestCount: Int {
        var count = 0
        for item in bookings where item.requested == true { count += 1 }
        return count
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            if showToday {
                TodayTab(
                    bookings: bookings,
                    loaded: bookingsLoaded,
                    stale: bookingsStale,
                    filesSynced: filesSynced,
                    api: { path, method, body in await callWorker(path: path, method: method, body: body) },
                    refresh: { await loadBookings() },
                    openSettings: { showSettings = true }
                )
                .toolbar(tabBar, for: .tabBar)
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)
            }

            BookingsTab(
                bookings: $bookings,
                lateCancels: lateCancels,
                selectedBookingUID: $selectedBookingUID,
                matchBanner: matchBanner,
                isLoadingBookings: isLoadingBookings,
                stale: bookingsStale,
                isChargingNoShow: isChargingNoShow,
                statusMessage: statusMessage,
                onRefresh: {
                    await loadBookings()
                    await loadWaitlist()
                },
                waitlist: $waitlist,
                waitlistFailed: waitlistFailed,
                loadWaitlist: { await loadWaitlist() },
                onChargeNoShow: { item, cents in Task { await chargeNoShow(item, cents) } },
                onAction: { path, body in Task { await runBookingAction(path, body) } },
                loadSlots: { item, day in await openSlots(for: item, on: day) },
                api: { path, method, body in await callWorker(path: path, method: method, body: body) },
                openSettings: { showSettings = true }
            )
            .alert("Bookings", isPresented: Binding(get: { !bookingNote.isEmpty }, set: { if !$0 { bookingNote = "" } })) {
                Button("OK") {}
            } message: {
                Text(bookingNote)
            }
            .toolbar(tabBar, for: .tabBar)
            .tabItem { Label("Bookings", systemImage: "calendar") }
            .badge(requestCount)
            .tag(AppTab.bookings)

            ReceiptsTab(
                vendor: $receiptVendor,
                total: $receiptTotal,
                tax: $receiptTax,
                category: $receiptCategory,
                noTax: $noTax,
                capturedPhoto: $capturedPhoto,
                selectedPhotoItem: $selectedPhotoItem,
                showCamera: $showCamera,
                isOCRRunning: isOCRRunning,
                isSavingReceipt: isSavingReceipt,
                statusMessage: statusMessage,
                logs: visibleReceipts,
                loaded: receiptsLoaded,
                failed: receiptsFailed,
                onSaveReceipt: { Task { await saveReceipt() } },
                onClearPhoto: { capturedPhoto = nil },
                onUpdateLog: { updated in Task { await updateReceiptLog(updated) } },
                onDeleteLog: { entry in Task { await deleteReceiptLog(entry) } },
                loadPhoto: { entry in await loadReceiptPhoto(entry) },
                refresh: {
                    await syncReceipts()
                    await restoreReceipts()
                },
                showInventory: $showInventory,
                remindersOn: $remindersOn,
                stockFrom: $stockFrom,
                stock: stock,
                stockFailed: stockFailed,
                loadStock: { await loadStock() },
                changeStock: { id, body in await changeStock(id, body) },
                deleteStock: { id in await deleteStock(id) }
            )
            .alert("Receipts", isPresented: Binding(get: { !receiptNote.isEmpty }, set: { if !$0 { receiptNote = "" } })) {
                Button("OK") {}
            } message: {
                Text(receiptNote)
            }
            .toolbar(tabBar, for: .tabBar)
            .tabItem { Label("Supplies", systemImage: "shippingbox") }
            .tag(AppTab.receipts)

            MoneyTab(
                receipts: visibleReceipts,
                receiptsLoaded: receiptsLoaded,
                receiptsFailed: receiptsFailed,
                refreshReceipts: {
                    await syncReceipts()
                    await restoreReceipts()
                },
                api: { path, method, body in await callWorker(path: path, method: method, body: body) }
            )
            .toolbar(tabBar, for: .tabBar)
            .tabItem { Label("Money", systemImage: "dollarsign.circle") }
            .tag(AppTab.money)

            ClientsTab { path, method, body in
                await callWorker(path: path, method: method, body: body)
            }
            .toolbar(tabBar, for: .tabBar)
            .tabItem { Label("Clients", systemImage: "person.2") }
            .tag(AppTab.clients)
        }
        .shrinkingTabBar()
    }

    var body: some View {
        Group {
            if isPad {
                HStack(spacing: 0) {
                    if hasSideMenu {
                        SideMenu(tab: $tab, showToday: showToday, requests: requestCount) { showSettings = true }
                    }
                    tabs
                }
                .background(Color.brandBg.ignoresSafeArea())
            } else {
                tabs
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: { tokenInput = "" }) { settingsScreen }
        .tint(.brandPink)
        .preferredColorScheme(.dark)
        .onChange(of: workerBaseURL) { _, address in KeychainStore.address = address }
        .reloadOnReturn {
            await loadBookings(quiet: true)
            await syncReceipts()
            await restoreReceipts()
        }
        // From the Add a receipt shortcut. The short wait lets the tab finish appearing.
        .onChange(of: ShortcutRequests.shared.openCamera, initial: true) { _, wanted in
            guard wanted else { return }
            ShortcutRequests.shared.openCamera = false
            tab = .receipts
            showInventory = false
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                showCamera = true
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    capturedPhoto = image
                }
            }
        }
        .onChange(of: capturedPhoto) { _, newImage in
            if let newImage {
                Task { await runOCR(on: newImage) }
            }
        }
        .task {
            if bookings.isEmpty {
                await loadBookings()
            }
            await restoreReceipts()
        }
        .onChange(of: ShortcutRequests.shared.openInventory, initial: true) { _, wanted in
            guard wanted else { return }
            ShortcutRequests.shared.openInventory = false
            tab = .receipts
            showInventory = true
        }
        // Your other device may have changed the inventory, so reminders get a fresh look here too.
        .task { if remindersOn { await loadStock() } }
        .reloadOnReturn { if remindersOn && !(tab == .receipts && showInventory) { await loadStock() } }
        .task(id: ReminderPlan(on: remindersOn, stock: stock)) {
            // A short wait, so quick taps on + and - only set them once.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, remindersOn, let stock else { return }
            await SupplyReminders.set(low: stock.filter(\.isLow).count, dates: stock.filter { $0.count > 0 }.compactMap(\.useBy))
        }
        .task {
            // Runs at launch and each time the connection comes back.
            for await path in NWPathMonitor() where path.status == .satisfied {
                await syncReceipts()
                if receiptsFailed { await restoreReceipts() }
            }
        }
        .task {
            // Tries again by itself while a receipt is waiting or the list didn't load.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard KeychainStore.load() != nil else { continue }
                if receiptLogs.contains(where: { $0.pending == true }) { await syncReceipts() }
                if receiptsFailed { await restoreReceipts() }
            }
        }
    }

    private var visibleReceipts: [ReceiptLogEntry] {
        receiptLogs.filter { $0.deleted != true }
    }

    private func setBookings(_ items: [BookingItem]) {
        bookings = items.sorted { $0.startTime < $1.startTime }
        let hasClients = items.contains { Calendar.current.isDateInToday($0.startTime) && $0.pending != true }
        if !hasClients && tab == .today { tab = .bookings }
        showToday = hasClients
    }

    // Quiet: updates the list when you return to the app, without touching the
    // booking you selected.
    private func loadBookings(quiet: Bool = false) async {
        guard let base = normalizedBaseURL() else {
            matchBanner = "Add your address in Settings."
            bookingsStale = true
            return
        }
        guard let url = URL(string: base + "/admin/bookings/recent?limit=100") else { return }
        bookingsRequest += 1
        let request = bookingsRequest
        isLoadingBookings = true
        defer { if request == bookingsRequest { isLoadingBookings = false } }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if let token = KeychainStore.load(), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, resp) = try await privateSession.data(for: req)
            guard request == bookingsRequest else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                matchBanner = "Bookings aren't loading. Details are in Settings."
                bookingsStale = true
                statusMessage = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return
            }

            let decoded = try JSONDecoder().decode(BookingsResponse.self, from: data)
            bookingsStale = false
            bookingsLoaded = true
            filesSynced = decoded.clientFilesSynced != false
            lateCancels = decoded.lateCancels
            let all = decoded.bookings + (decoded.lateCancels ?? [])
            if quiet && all.contains(where: { $0.uid == selectedBookingUID }) {
                setBookings(decoded.bookings)
                return
            }
            applyNoShowWindowSelection(decoded.bookings)
        } catch {
            if (error as? URLError)?.code == .cancelled || error is CancellationError { return }
            guard request == bookingsRequest else { return }
            bookingsStale = true
            matchBanner = "Bookings aren't loading. Details are in Settings."
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    private func applyNoShowWindowSelection(_ items: [BookingItem]) {
        let now = Date()
        let cal = Calendar.current

        let candidates = items
            .filter { cal.isDateInToday($0.startTime) && $0.pending != true && $0.absent != true }
            .compactMap { item -> (BookingItem, TimeInterval)? in
                let elapsed = now.timeIntervalSince(item.startTime)
                guard elapsed >= 15 * 60 && elapsed <= 30 * 60 else { return nil }
                return (item, elapsed)
            }
            .sorted { $0.1 < $1.1 }

        setBookings(items)

        let match = candidates.first?.0
        selectedBookingUID = match?.uid ?? ""
        matchBanner = match == nil ? "No one is 15–30m late. Tap an appointment to select it." : "Tap an appointment to select it."
    }

    private func loadStock() async {
        let result = await callWorker(path: "/admin/inventory", method: "GET", body: nil)
        // A list from before a change that's still saving would put the old count back.
        guard stockSaving == 0 else { return }
        if result.status == 200, let reply = try? JSONDecoder().decode(StockReply.self, from: Data(result.body.utf8)) {
            stock = reply.items
            stockFailed = false
            stockUnsure = false
        } else if !Task.isCancelled {
            stockFailed = true
        }
    }

    // Saves one inventory change. Returns what went wrong, or nil when it saved.
    private func changeStock(_ id: String, _ body: [String: Any]) async -> String? {
        struct Reply: Decodable { let item: StockItem }
        // The count changes on screen right away, so quick taps feel right.
        if let add = body["add"] as? Int, let index = stock?.firstIndex(where: { $0.id == id }) {
            stock?[index].count = max(0, (stock?[index].count ?? 0) + add)
        }
        stockSaving += 1
        // Answers to quick taps can come back out of order, so the last one isn't always the newest.
        if stockSaving > 1 { stockUnsure = true }
        var body = body
        body["change"] = UUID().uuidString
        var result = await callWorker(path: "/admin/inventory/\(id)", method: "POST", body: body, timeout: 20)
        // Safe to send again: the server only counts each change once.
        if result.status == 0 { result = await callWorker(path: "/admin/inventory/\(id)", method: "POST", body: body, timeout: 20) }
        stockSaving -= 1
        if result.status == 200, let saved = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            if let index = stock?.firstIndex(where: { $0.id == id }) {
                // While more taps are saving, the count on screen is newer than this answer.
                if stockSaving == 0 { stock?[index] = saved.item }
            } else {
                stock = (stock ?? []) + [saved.item]
            }
            if stockSaving == 0 && stockUnsure { await loadStock() }
            return nil
        }
        stockUnsure = true
        await loadStock()
        if result.status == 0 {
            // The real count is unknown, so don't show a guess as if it were saved.
            if let add = body["add"] as? Int, stockFailed, let index = stock?.firstIndex(where: { $0.id == id }) {
                stock?[index].count = max(0, (stock?[index].count ?? 0) - add)
            }
            return "There was no answer, so this may not have saved. Check your connection, then pull down to see the real count."
        }
        return problemText(result.body)
    }

    private func deleteStock(_ id: String) async -> String? {
        let result = await callWorker(path: "/admin/inventory/\(id)", method: "DELETE", body: nil)
        guard result.status == 200 else {
            return result.status == 0 ? "It wasn't deleted. Check your connection and try again." : problemText(result.body)
        }
        stock?.removeAll { $0.id == id }
        return nil
    }

    private func loadWaitlist() async {
        let result = await callWorker(path: "/admin/waitlist", method: "GET", body: nil)
        if let reply = try? JSONDecoder().decode(WaitlistReply.self, from: Data(result.body.utf8)), result.status == 200 {
            waitlist = reply.waitlist
            waitlistFailed = false
        } else if !Task.isCancelled {
            waitlistFailed = true
        }
    }

    // After you cancel a booking, says who's waiting for a time like that one.
    private func offerCanceledTime(_ time: Date) {
        guard time > Date(), !waitlistFailed, let waitlist else { return }
        let names = waitlist.filter { $0.openTimes.contains(time) }.map(\.name)
        guard !names.isEmpty else { return }
        bookingNote = "\(names.prefix(3).formatted(.list(type: .and)))\(names.count > 3 ? " and \(names.count - 3) more" : "") on the waitlist could take \(tacomaTime(time)). Scroll to Waitlist to text them."
    }

    private func runBookingAction(_ path: String, _ body: [String: Any]) async {
        // Lets the question close first, or a quick error message wouldn't show.
        try? await Task.sleep(for: .seconds(0.4))
        let before = bookings.first { path.contains("/\($0.uid)/") }
        let result = await callWorker(path: path, method: "POST", body: body)
        // Quiet, so the booking you picked stays picked.
        await loadBookings(quiet: true)
        let worked = (200...299).contains(result.status)
        // Gives the schedule a moment after a move or a cancel.
        if worked, let before, path.hasSuffix("/reschedule") || path.hasSuffix("/cancel") {
            for _ in 0..<4 where bookings.contains(where: { $0.uid == before.uid && $0.startTime == before.startTime }) {
                try? await Task.sleep(for: .seconds(2))
                await loadBookings(quiet: true)
            }
        }
        statusMessage = worked ? "Done" : "Didn't work (HTTP \(result.status)) \(result.body)"
        if worked, let before, path.hasSuffix("/reschedule") || path.hasSuffix("/cancel") {
            await loadWaitlist()
            offerCanceledTime(before.startTime)
        }
        if !worked {
            bookingNote = result.status == 0 ? "No answer. Tap Refresh and check the booking before you try again." : problemText(result.body)
        }
    }

    private func openSlots(for item: BookingItem, on day: Date) async -> [Date]? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let path = "/admin/slots?uid=\(item.uid)&date=\(f.string(from: day))"
        let result = await callWorker(path: path, method: "GET", body: nil)
        guard result.status == 200,
              let json = try? JSONSerialization.jsonObject(with: Data(result.body.utf8)) as? [String: Any],
              let slots = json["slots"] as? [String] else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        return slots.compactMap { parser.date(from: $0) ?? plain.date(from: $0) }
    }

    // Marks the no-show, then charges the exact fee that was shown when you confirmed.
    private func chargeNoShow(_ item: BookingItem, _ cents: Int) async {
        guard !isChargingNoShow, cents > 0 else { return }
        isChargingNoShow = true
        defer { isChargingNoShow = false }
        // Lets the question close first, or a quick error message wouldn't show.
        try? await Task.sleep(for: .seconds(0.4))

        // Canceled, or hasn't started yet: that's a late cancellation, not a no-show.
        let canceled = item.canceledAt != nil
        var marked = item.absent == true
        if !marked, !canceled, item.startTime < Date(), let email = item.email {
            let mark = await callWorker(path: "/admin/bookings/\(item.uid)/absent", method: "POST", body: ["email": email])
            guard (200...299).contains(mark.status) else {
                bookingNote = "Nothing was charged, because it couldn't be marked as a no-show. "
                    + (mark.status == 0 ? "There was no answer. Try again." : problemText(mark.body))
                return
            }
            marked = true
        }

        let result = await callWorker(path: "/admin/no-show", method: "POST", body: [
            "bookingUid": item.uid, "amountCents": cents, "lateCancel": canceled || item.startTime > Date()
        ])
        let prefix = marked ? "Marked as a no-show" : ""
        switch result.status {
        case 200...299:
            bookingNote = marked ? "\(prefix), and the 50% fee was charged." : "The 50% fee was charged."
            await loadBookings() // clears the selection
        case 0, 500...599:
            bookingNote = (marked ? "\(prefix), but the charge got no clear answer. " : "No clear answer. ") + "Check your payments in Money before you try again."
            await loadBookings(quiet: true)
        default:
            if (try? JSONDecoder().decode(ServerProblem.self, from: Data(result.body.utf8)))?.alreadyCharged == true {
                bookingNote = problemText(result.body)
                await loadBookings(quiet: true)
                return
            }
            bookingNote = (marked ? "\(prefix), but the fee wasn't charged. " : "") + problemText(result.body)
            await loadBookings(quiet: true)
        }
    }

    // Loads your receipts from the server. Anything still waiting to be sent from here is left alone.
    private func restoreReceipts() async {
        let startedAt = receiptChanges
        var server: [ReceiptPage.Item] = []
        var cursor: String?
        repeat {
            var path = "/admin/receipts"
            if let next = cursor?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "?cursor=\(next)" }
            let result = await callWorker(path: path, method: "GET", body: nil)
            guard result.status == 200,
                  let page = try? JSONDecoder().decode(ReceiptPage.self, from: Data(result.body.utf8)) else {
                receiptsFailed = true
                return
            }
            server += page.receipts
            cursor = page.cursor
        } while cursor != nil
        // Something changed here while that was loading, so the answer may already be old.
        guard startedAt == receiptChanges else { return await restoreReceipts() }

        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let ids = Set(server.map(\.id))
        var logs = receiptLogs.filter { entry in
            guard entry.pending != true, let id = entry.serverId else { return true }
            return ids.contains(id)
        }
        for item in server {
            let index = logs.firstIndex { $0.syncId == item.id }
            if let index, logs[index].pending == true { continue }
            let entry = ReceiptLogEntry(
                id: index.map { logs[$0].id } ?? UUID(),
                serverId: item.id,
                timestamp: item.createdAt.flatMap { parser.date(from: $0) } ?? Date(),
                vendor: item.vendor.isEmpty ? "Unknown Vendor" : item.vendor,
                total: item.total.isEmpty ? "0.00" : item.total,
                taxPaid: item.taxPaid.isEmpty ? "0.00" : item.taxPaid,
                category: item.category,
                needsUseTaxReview: item.needsUseTaxReview,
                hasPhoto: item.photoKey != nil,
                httpStatus: 200,
                serverResponse: ""
            )
            if let index { logs[index] = entry } else { logs.append(entry) }
        }
        receiptLogs = logs.sorted { $0.timestamp > $1.timestamp }
        receiptsLoaded = true
        receiptsFailed = false
    }

    // Kept in memory until the server has it. Nothing is written to the phone, so it warns you if it can't send.
    private func saveReceipt() async {
        dismissKeyboard()
        isSavingReceipt = true
        defer { isSavingReceipt = false }

        let id = UUID()
        if let photo = capturedPhoto {
            guard let jpeg = photo.jpegData(compressionQuality: 0.72) else {
                receiptNote = "That photo couldn't be used, so nothing was saved. Take it again."
                return
            }
            receiptPhotos[id] = jpeg
        }
        receiptLogs.insert(ReceiptLogEntry(
            id: id,
            serverId: nil,
            timestamp: Date(),
            vendor: receiptVendor.isEmpty ? "Unknown Vendor" : receiptVendor,
            total: cleanAmount(receiptTotal),
            taxPaid: cleanAmount(receiptTax),
            category: receiptCategory,
            needsUseTaxReview: noTax,
            hasPhoto: capturedPhoto != nil,
            httpStatus: 0,
            serverResponse: "",
            pending: true
        ), at: 0)
        receiptChanges += 1
        stockFrom = receiptCategory == "overhead" ? nil : receiptVendor.trimmingCharacters(in: .whitespaces)

        receiptVendor = ""
        receiptTotal = ""
        receiptTax = ""
        noTax = false
        capturedPhoto = nil
        selectedPhotoItem = nil
        Task { await sendNow(id, "This receipt isn't saved yet", ifClosed: "you may have to add it again") }
    }

    // Sends one change and says so if it didn't go through.
    private func sendNow(_ id: UUID, _ problem: String, ifClosed: String) async {
        await syncReceipts()
        // Another send may have been running already, and it picks this one up too.
        while isSyncingReceipts { try? await Task.sleep(for: .milliseconds(200)) }
        guard let entry = receiptLogs.first(where: { $0.id == id }), entry.pending == true else { return }
        let reason = KeychainStore.load() == nil ? "Your token isn't in Settings."
            : entry.httpStatus == 0 ? "There was no answer from your server."
            : "Your server didn't accept it."
        receiptNote = "\(problem). \(reason) Keep the app open and it will keep trying. If the app closes first, \(ifClosed)."
    }

    // Sends every new, edited or deleted receipt the server doesn't have yet.
    private func syncReceipts() async {
        guard !isSyncingReceipts else {
            syncAgain = true
            return
        }
        isSyncingReceipts = true
        // Asks iOS for a little time to finish if you leave the app.
        let extraTime = ExtraTime()
        defer {
            isSyncingReceipts = false
            extraTime.end()
        }
        repeat {
            syncAgain = false
            await sendWaitingReceipts()
        } while syncAgain
    }

    private func sendWaitingReceipts() async {
        var refused: Set<UUID> = []
        while let entry = receiptLogs.first(where: { $0.pending == true && !refused.contains($0.id) }) {
            let result = await sendReceipt(entry)
            if result.status == 0 { // No answer. Tries again by itself.
                for index in receiptLogs.indices where receiptLogs[index].pending == true { receiptLogs[index].httpStatus = 0 }
                return
            }
            guard let index = receiptLogs.firstIndex(where: { $0.id == entry.id }) else { continue }
            receiptLogs[index].httpStatus = result.status
            guard (200...299).contains(result.status) else {
                refused.insert(entry.id)
                continue
            }
            if entry.deleted == true {
                receiptLogs.remove(at: index)
                receiptPhotos[entry.id] = nil
                OldReceipts.sent(entry.id)
            } else {
                let saved = try? JSONDecoder().decode(ReceiptSaveResponse.self, from: Data(result.body.utf8))
                receiptLogs[index].serverId = saved?.id ?? entry.syncId
                receiptLogs[index].hasPhoto = saved?.photoKey != nil || receiptPhotos[entry.id] != nil
                // Only let go of the photo once the server says it has it.
                if receiptPhotos[entry.id] != nil {
                    guard saved?.photoKey != nil else {
                        refused.insert(entry.id)
                        receiptChanges += 1
                        continue
                    }
                    receiptPhotos[entry.id] = nil
                }
                OldReceipts.sent(entry.id)
                // Edited or deleted while it was sending: leave it waiting so that goes out too.
                let current = receiptLogs[index]
                if current.deleted != true && current.hasSameDetails(as: entry) {
                    receiptLogs[index].pending = nil
                }
            }
            receiptChanges += 1
        }
    }

    private func sendReceipt(_ entry: ReceiptLogEntry) async -> (status: Int, body: String) {
        if entry.deleted == true {
            return await callWorker(path: "/admin/receipts/\(entry.syncId)", method: "DELETE", body: nil, timeout: 30)
        }
        var payload: [String: Any] = [
            "id": entry.syncId,
            "createdAt": entry.timestamp.ISO8601Format(),
            "vendor": entry.vendor,
            "total": entry.total,
            "taxPaid": entry.taxPaid,
            "category": entry.category,
            "needsUseTaxReview": entry.needsUseTaxReview
        ]
        if let photo = receiptPhotos[entry.id] {
            payload["photoBase64"] = photo.base64EncodedString()
            payload["photoMimeType"] = "image/jpeg"
        }
        return await callWorker(path: "/admin/receipts", method: "POST", body: payload, timeout: 30)
    }

    private func updateReceiptLog(_ updated: ReceiptLogEntry) async {
        dismissKeyboard()
        guard let index = receiptLogs.firstIndex(where: { $0.id == updated.id }) else { return }
        receiptLogs[index].vendor = updated.vendor
        receiptLogs[index].total = cleanAmount(updated.total)
        receiptLogs[index].taxPaid = cleanAmount(updated.taxPaid)
        receiptLogs[index].category = updated.category
        receiptLogs[index].needsUseTaxReview = updated.needsUseTaxReview
        receiptLogs[index].pending = true
        receiptChanges += 1
        await sendNow(updated.id, "Your changes to this receipt aren't saved yet", ifClosed: "you may have to make them again")
    }

    private func loadReceiptPhoto(_ entry: ReceiptLogEntry) async -> UIImage? {
        if let data = receiptPhotos[entry.id] { return UIImage(data: data) }
        guard let token = KeychainStore.load(), let base = normalizedBaseURL(),
              let url = URL(string: base + "/admin/receipts/\(entry.syncId)/photo") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await privateSession.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return UIImage(data: data)
    }

    // Hidden right away, then removed for good once the server has deleted it too.
    private func deleteReceiptLog(_ entry: ReceiptLogEntry) async {
        guard let index = receiptLogs.firstIndex(where: { $0.id == entry.id }) else { return }
        receiptLogs[index].deleted = true
        receiptLogs[index].pending = true
        receiptChanges += 1
        await sendNow(entry.id, "This receipt isn't deleted yet", ifClosed: "it may come back")
    }

    private func runOCR(on image: UIImage) async {
        guard let cgImage = image.cgImage else { return }
        isOCRRunning = true
        defer { isOCRRunning = false }
        await Task.yield() // lets the spinner appear first

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: image.imageOrientation.forVision, options: [:])
        do {
            try handler.perform([request])
        } catch {
            statusMessage = "Couldn't read the receipt: \(error.localizedDescription)"
            return
        }

        let receipt = ReceiptText(rows: ReceiptText.rows(from: request.results ?? []))
        if receiptVendor.isEmpty, let vendor = receipt.rows.first { receiptVendor = String(vendor.prefix(40)) }
        if receiptTotal.isEmpty, let total = receipt.total { receiptTotal = String(format: "%.2f", total) }
        if receiptTax.isEmpty, let tax = receipt.tax { receiptTax = String(format: "%.2f", tax) }
    }

    private func normalizedBaseURL() -> String? {
        workerBase(workerBaseURL)
    }

    @discardableResult
    private func callWorker(path: String, method: String, body: [String: Any]?, timeout: TimeInterval = 60) async -> (status: Int, body: String) {
        guard let token = KeychainStore.load(), !token.isEmpty else {
            let msg = "Paste your token in Settings first"
            statusMessage = msg
            return (0, msg)
        }
        guard let base = normalizedBaseURL(), let url = URL(string: base + path) else {
            let msg = "Invalid Worker URL"
            statusMessage = msg
            return (0, msg)
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        do {
            let (data, resp) = try await privateSession.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            // A later success must not erase the last problem, so it's stamped with the time.
            if !(200...299).contains(code) {
                statusMessage = "\(Date().formatted(date: .omitted, time: .shortened)): HTTP \(code): \(text)"
            }
            return (code, text)
        } catch {
            let msg = "Error: \(error.localizedDescription)"
            if (error as? URLError)?.code != .cancelled {
                statusMessage = "\(Date().formatted(date: .omitted, time: .shortened)): \(msg)"
            }
            return (0, msg)
        }
    }
}

// Liquid Glass on iOS 26 and later, the earlier look on older versions.
private extension View {
    @ViewBuilder func brandProminentButton() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder func brandGlassButton() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glass).controlSize(.large)
        } else {
            self
        }
    }

    @ViewBuilder func brandGlassRow() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        } else {
            background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
        }
    }

    @ViewBuilder func shrinkingTabBar() -> some View {
        if #available(iOS 26, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}

@MainActor
private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct BookingsResponse: Decodable {
    let bookings: [BookingItem]
    let lateCancels: [BookingItem]?
    let clientFilesSynced: Bool?
}

private func bookingTime(_ item: BookingItem) -> String {
    item.startTime.formatted(.dateTime.weekday().month().day().hour().minute())
}

private struct BookingsTab: View {
    @Binding var bookings: [BookingItem]
    let lateCancels: [BookingItem]?
    @Binding var selectedBookingUID: String
    let matchBanner: String
    let isLoadingBookings: Bool
    let stale: Bool
    let isChargingNoShow: Bool
    let statusMessage: String
    let onRefresh: @MainActor () async -> Void
    @Binding var waitlist: [Waiting]?
    let waitlistFailed: Bool
    let loadWaitlist: @MainActor () async -> Void
    let onChargeNoShow: (BookingItem, Int) -> Void
    let onAction: (String, [String: Any]) -> Void
    let loadSlots: (BookingItem, Date) async -> [Date]?
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let openSettings: () -> Void

    @State private var confirmCharge = false
    @State private var checkingFee = false
    @State private var asking: BookingItem? // the booking the questions below are about
    @State private var feeCents = 0
    @State private var askPrice = false
    @State private var quoted = ""
    @State private var feeProblem = ""

    // Found by the booking's own ID, because two clients can have the same name.
    private var selected: BookingItem? {
        (bookings + (lateCancels ?? [])).first { $0.uid == selectedBookingUID }
    }

    private var banner: String {
        guard let selected else { return matchBanner }
        if selected.canceledAt != nil {
            return selected.feeCharged == true ? "The fee was already charged for this one." : "Canceled late. You can charge the 50% fee or let it go."
        }
        let minutes = Int(Date().timeIntervalSince(selected.startTime) / 60)
        if minutes < 0 { return "This appointment hasn't started yet." }
        return (15...30).contains(minutes) ? "\(minutes)m past start." : "Selected. Check the name before you charge."
    }

    private var chargeSummary: String {
        guard let asking else { return "Charge the fee?" }
        let who = "\(asking.clientName ?? asking.title) (\(bookingTime(asking)))"
        if let canceled = asking.canceledAt {
            return "Charge \(money(feeCents)) to \(who)? They canceled \(canceled.formatted(.dateTime.weekday().month().day().hour().minute()))."
        }
        return asking.startTime < Date()
            ? "Mark \(who) as a no-show and charge \(money(feeCents))?"
            : "Charge \(money(feeCents)) to \(who)? It hasn't started yet, so it won't be marked as a no-show."
    }

    // Looks up the price first, so you see exactly what will be charged.
    // A service without a set price, like a mini fill, asks what you quoted.
    private func askToCharge() async {
        guard let item = selected else { return }
        checkingFee = true
        defer { checkingFee = false }
        let reply = await api("/admin/day", "POST", ["bookings": [
            ["uid": item.uid, "name": item.clientName ?? "", "email": item.email ?? "", "title": item.title]
        ]])
        // Another booking may have been tapped while that loaded.
        guard selected?.uid == item.uid else { return }
        guard reply.status == 200,
              let status = (try? JSONDecoder().decode(DayReply.self, from: Data(reply.body.utf8)))?.results.first else {
            feeProblem = "Couldn't look up the price, so nothing was charged. Try again."
            return
        }
        guard status.hasCard else {
            feeProblem = "This booking has no saved card, so nothing was charged."
            return
        }
        asking = item
        if let price = status.priceCents, price > 0 {
            feeCents = Int((Double(price) / 2).rounded())
            confirmCharge = true
        } else {
            quoted = ""
            askPrice = true
        }
    }

    private func useQuoted() async {
        guard let price = dollars(quoted), price >= 1, price < 10_000 else {
            // Lets the first message close before the next one opens.
            try? await Task.sleep(for: .seconds(0.4))
            feeProblem = "Type the price as a number, like 60. Nothing was charged."
            return
        }
        feeCents = Int((price * 50).rounded())
        try? await Task.sleep(for: .seconds(0.4))
        confirmCharge = true
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                RequestsSection(bookings: bookings, onAction: onAction)
                    .padding(.horizontal, 16)
                Columns {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("No-Show Window (15–30m)")
                                .font(.headline)
                                .foregroundStyle(.brandText)
                            Spacer()
                            Button {
                                Task { await onRefresh() }
                            } label: {
                                if isLoadingBookings {
                                    ProgressView().tint(.brandPink)
                                } else {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                        .lineLimit(1)
                                        .fixedSize()
                                        .foregroundStyle(.brandPink)
                                }
                            }
                        }
                        if stale && !bookings.isEmpty {
                            Text("Couldn't refresh, so this may be out of date.").font(.subheadline).foregroundStyle(.brandPink)
                        }
                        Text(banner)
                            .font(.subheadline)
                            .foregroundStyle(.brandMuted)

                        HStack {
                            if let selected {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(selected.clientName ?? selected.title).fontWeight(.semibold)
                                    Text("\(bookingTime(selected)), \(selected.services)")
                                        .font(.caption).foregroundStyle(.brandMuted)
                                }
                                Spacer()
                                Button("Clear selection", systemImage: "xmark.circle.fill") {
                                    selectedBookingUID = ""
                                }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.brandMuted)
                            } else {
                                Text("No booking selected").foregroundStyle(.brandMuted)
                                Spacer()
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.brandBg, in: RoundedRectangle(cornerRadius: 8))

                        Button { Task { await askToCharge() } } label: {
                            HStack {
                                if isChargingNoShow || checkingFee { ProgressView().tint(.brandBg) }
                                Text("Charge 50% No-Show Fee")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(.brandBg)
                        }
                        .brandProminentButton()
                        .tint(.brandPink)
                        .disabled(selected == nil || selected?.feeCharged == true || isChargingNoShow || checkingFee)
                        .confirmationDialog(chargeSummary, isPresented: $confirmCharge, titleVisibility: .visible) {
                            Button("Charge card", role: .destructive) {
                                if let asking { onChargeNoShow(asking, feeCents) }
                            }
                            Button("Cancel", role: .cancel) {}
                        }
                        .alert("What price did you quote?", isPresented: $askPrice) {
                            TextField("Full price, like 60", text: $quoted).keyboardType(.decimalPad)
                            Button("Next") { Task { await useQuoted() } }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("\(asking?.title ?? "This service") has no set price. Type the full price, and the fee will be half of it.")
                        }
                    }
                    .padding()
                    .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26)
                            .stroke(Color.brandBorder, lineWidth: 1)
                    )
                } right: {
                    ScheduleSection(
                        bookings: bookings,
                        lateCancels: lateCancels,
                        selectedUID: $selectedBookingUID,
                        onAction: onAction,
                        loadSlots: loadSlots,
                        api: api,
                        refresh: onRefresh
                    )
                    WaitlistSection(waitlist: $waitlist, failed: waitlistFailed, api: api)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color.brandBg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Bookings")
            // Its own task, because redrawing the list cancels the pull-to-refresh one.
            .refreshable { await Task { await onRefresh() }.value }
            .task { await loadWaitlist() }
            .reloadOnReturn { await loadWaitlist() }
            .alert("Not charged", isPresented: Binding(get: { !feeProblem.isEmpty }, set: { if !$0 { feeProblem = "" } })) {
                Button("OK") {}
            } message: {
                Text(feeProblem)
            }
            .toolbar { Button("Settings", systemImage: "gearshape", action: openSettings) }
        }
    }
}

private struct Client: Codable, Identifiable, Equatable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var phone = ""
    var email = ""
    var allergies = ""
    var medications = ""
    var serviceNotes = ""
    var photoPermission = false
    var noTexts: Bool?
    var rebook: Bool? // said yes to emails about their next visit
    var visits: [String] = []
    var consents: [ConsentSummary]?
}

private struct ConsentSummary: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let signedAt: String
}

private struct ConsentForm: Decodable, Identifiable {
    let id: String
    let title: String
    let risks: [String]
    let tellMe: [String]
}

private struct ConsentForms: Decodable {
    let version: String
    let agreement: String
    let forms: [ConsentForm]
}

private struct SignedConsent: Decodable {
    let signedAt: String
    let name: String
    let photos: Bool
    let agreement: String
    let forms: [ConsentForm]
    let signature: String
}

private struct ConsentRequest: Identifiable {
    let id: String
    let forms: [String]
}

private func signedDate(_ iso: String) -> String {
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return parser.date(from: iso)?.formatted(date: .abbreviated, time: .shortened) ?? iso
}

private struct ConsentText: View {
    let forms: [ConsentForm]
    let agreement: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(forms) { form in
                VStack(alignment: .leading, spacing: 10) {
                    Text(form.title).font(.title2.bold())
                    Text("What can happen").font(.headline)
                    bullets(form.risks)
                    Text("Tell Kel before we start if you have").font(.headline)
                    bullets(form.tellMe)
                }
            }
            Text("Your agreement").font(.headline)
            Text(agreement)
        }
        .foregroundStyle(.brandText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bullets(_ items: [String]) -> some View {
        ForEach(items, id: \.self) { item in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                Text(item)
            }
        }
    }
}

// Full screen, so it can't be swiped away while the client is reading or signing.
private struct ConsentSigningView: View {
    let request: ConsentRequest
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let onSigned: (Bool, [ConsentSummary]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var content: ConsentForms?
    @State private var selected: Set<String> = []
    @State private var reading = false
    @State private var name = ""
    @State private var photos: Bool?
    @State private var strokes: [[CGPoint]] = []
    @State private var drawing = false
    @State private var saving = false
    @State private var problem = ""

    private var chosen: [ConsentForm] {
        content?.forms.filter { selected.contains($0.id) } ?? []
    }

    private var signaturePath: Path {
        Path { path in
            for stroke in strokes { path.addLines(stroke) }
        }
    }

    private var hasSignature: Bool {
        strokes.reduce(0) { $0 + $1.count } > 10
    }

    var body: some View {
        NavigationStack {
            Group {
                if let content {
                    if reading { form(content) } else { picker(content) }
                } else {
                    Text(problem.isEmpty ? "Loading..." : problem).foregroundStyle(.brandMuted).padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.brandBg.ignoresSafeArea())
            .navigationTitle("Consent form")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(.brandPink)
        .task { await load() }
    }

    private func picker(_ content: ConsentForms) -> some View {
        List {
            Section("What are they having done?") {
                ForEach(content.forms) { form in
                    Toggle(form.title, isOn: Binding(
                        get: { selected.contains(form.id) },
                        set: { if $0 { selected.insert(form.id) } else { selected.remove(form.id) } }
                    ))
                }
            }
            Button("Continue, then hand over the \(isPad ? "iPad" : "phone")") { reading = true }
                .disabled(selected.isEmpty)
        }
        .scrollContentBackground(.hidden)
    }

    private func form(_ content: ConsentForms) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ConsentText(forms: chosen, agreement: content.agreement)
                    Text("May Kel take before-and-after photos? It's fine to say no.").font(.headline)
                    Picker("Photos", selection: $photos) {
                        Text("Yes").tag(Bool?.some(true))
                        Text("No").tag(Bool?.some(false))
                    }
                    .pickerStyle(.segmented)
                    Text("Your full name").font(.headline)
                    TextField("Type your full name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.name)
                        .submitLabel(.done)
                }
                .frame(maxWidth: 700)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)

            // Outside the scroll view, so drawing never scrolls the page.
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Sign with your finger").font(.headline)
                    Spacer()
                    Button("Clear") { strokes = [] }.disabled(strokes.isEmpty)
                }
                signaturePad
                if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(.brandPink) }
                Button {
                    Task { await submit(content.version) }
                } label: {
                    Text(saving ? "Saving..." : "I agree and sign")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(.brandBg)
                }
                .brandProminentButton()
                .disabled(saving || photos == nil || !hasSignature || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            // The same width in both iPad directions, so turning it doesn't move the signature.
            .frame(maxWidth: 700)
            .padding()
            .frame(maxWidth: .infinity)
            .background(Color.brandSurface)
        }
    }

    private var signaturePad: some View {
        ZStack {
            Color.white
            signaturePath.stroke(.black, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .frame(height: isPad ? 200 : 130)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !drawing {
                        dismissKeyboard()
                        drawing = true
                        strokes.append([])
                    }
                    strokes[strokes.count - 1].append(value.location)
                }
                .onEnded { _ in drawing = false }
        )
        .accessibilityLabel("Signature")
    }

    private func load() async {
        guard content == nil else { return }
        let reply = await api("/admin/consent-forms", "GET", nil)
        guard let loaded = try? JSONDecoder().decode(ConsentForms.self, from: Data(reply.body.utf8)) else {
            problem = "The form isn't loading. Check your connection, then close this and try again."
            return
        }
        content = loaded
        selected = Set(request.forms)
        reading = !request.forms.isEmpty
    }

    private func submit(_ version: String) async {
        guard let photos, let signature = signatureImage() else { return }
        saving = true
        defer { saving = false }
        let reply = await api("/admin/clients/\(request.id)/consents", "POST", [
            "version": version,
            "forms": chosen.map(\.id),
            "name": name,
            "photos": photos,
            "signature": signature.base64EncodedString()
        ])
        struct Saved: Decodable { let consents: [ConsentSummary] }
        guard reply.status == 201,
              let result = try? JSONDecoder().decode(Saved.self, from: Data(reply.body.utf8)) else {
            problem = reply.status == 0 || reply.status >= 500 || reply.status == 201
                ? "There was no clear answer, so it may have saved. Close this and look in their file before signing again."
                : "Not saved. \(problemText(reply.body))"
            return
        }
        onSigned(photos, result.consents)
        dismiss()
    }

    private func signatureImage() -> Data? {
        let box = signaturePath.boundingRect.insetBy(dx: -12, dy: -12)
        guard box.width > 0, box.height > 0, box.width < 3000, box.height < 3000 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: box.size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: box.size))
            context.cgContext.translateBy(x: -box.minX, y: -box.minY)
            context.cgContext.addPath(signaturePath.cgPath)
            context.cgContext.setStrokeColor(UIColor.black.cgColor)
            context.cgContext.setLineWidth(2.5)
            context.cgContext.setLineCap(.round)
            context.cgContext.setLineJoin(.round)
            context.cgContext.strokePath()
        }
    }
}

private struct SignedConsentView: View {
    let clientID: String
    let summary: ConsentSummary
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var record: SignedConsent?
    @State private var message = "Loading..."

    var body: some View {
        ScrollView {
            if let record {
                VStack(alignment: .leading, spacing: 20) {
                    ConsentText(forms: record.forms, agreement: record.agreement)
                    LabeledContent("Photos", value: record.photos ? "Allowed" : "Not allowed")
                    LabeledContent("Signed by", value: record.name)
                    LabeledContent("Date", value: signedDate(record.signedAt))
                    if let data = Data(base64Encoded: record.signature), let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 130)
                            .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding()
            } else {
                Text(message).foregroundStyle(.brandMuted).padding()
            }
        }
        .background(Color.brandBg.ignoresSafeArea())
        .navigationTitle("Signed form")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let reply = await api("/admin/clients/\(clientID)/consents/\(summary.id)", "GET", nil)
            record = try? JSONDecoder().decode(SignedConsent.self, from: Data(reply.body.utf8))
            if record == nil { message = "This form isn't loading. Go back and try again." }
        }
    }
}

private struct ClientRef: Decodable, Identifiable {
    let id: String
    let name: String
}

private struct ClientsTab: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var clients: [ClientRef] = []
    @State private var emptyText = "Loading..."
    @State private var search = ""
    @State private var editing: Client?
    @State private var opened = 0
    @State private var opening = ""
    @State private var unsaved = false
    @State private var finishFirst = false
    @State private var openProblem = false

    var body: some View {
        if isPad {
            // The list and the open file sit side by side. In a narrow window the file covers the list.
            HStack(spacing: 0) {
                if sizeClass == .regular || editing == nil {
                    list.frame(maxWidth: sizeClass == .regular ? 320 : .infinity)
                }
                if let editing {
                    file(editing).id(opened)
                } else if sizeClass == .regular {
                    Text("Choose a client")
                        .foregroundStyle(.brandMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Color.brandBg.ignoresSafeArea())
            .alert("Finish this client first", isPresented: $finishFirst) {
                Button("OK") {}
            } message: {
                Text("There are changes that aren't saved. Tap Save or Close in the open file.")
            }
        } else {
            list.sheet(item: $editing, onDismiss: { unsaved = false }) { file($0) }
        }
    }

    private var list: some View {
        NavigationStack {
            List(clients.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { ref in
                Button(ref.name) {
                    if unsaved { finishFirst = true } else { Task { await open(ref.id) } }
                }
                .listRowBackground(isPad && ref.id == editing?.id ? Color.brandSurfaceElevated : nil)
            }
            .scrollContentBackground(.hidden)
            .background(Color.brandBg.ignoresSafeArea())
            .overlay { if clients.isEmpty { Text(emptyText).foregroundStyle(.brandMuted).padding() } }
            .searchable(text: $search)
            .refreshable { await load() }
            .toolbar {
                Button("Add client", systemImage: "plus") {
                    if unsaved { finishFirst = true } else { show(Client()) }
                }
            }
            .task { await load() }
            .reloadOnReturn { await load() }
            .navigationTitle("Clients")
            .alert("Couldn't open this client", isPresented: $openProblem) {
                Button("OK") {}
            } message: {
                Text("Check your connection and try again. If it keeps happening, the reason is in Settings.")
            }
        }
    }

    private func file(_ client: Client) -> some View {
        ClientSheet(
            client: client,
            isNew: !clients.contains { $0.id == client.id },
            api: api,
            save: save,
            delete: remove,
            close: {
                unsaved = false
                editing = nil
            },
            unsaved: $unsaved
        )
    }

    private func show(_ client: Client) {
        opening = client.id
        opened += 1
        editing = client
    }

    private func load() async {
        struct Reply: Decodable { let clients: [ClientRef] }
        let result = await api("/admin/clients", "GET", nil)
        if let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            clients = reply.clients.sorted { $0.name < $1.name }
            emptyText = "No clients yet. They're added when someone books."
        } else if !Task.isCancelled {
            emptyText = "Clients aren't loading. Details are in Settings."
        }
    }

    private func open(_ id: String) async {
        opening = id
        let result = await api("/admin/clients/\(id)", "GET", nil)
        // If you tapped someone else or started typing while this loaded, leave the screen alone.
        guard opening == id, !unsaved else { return }
        guard result.status == 200,
              let client = try? JSONDecoder().decode(Client.self, from: Data(result.body.utf8)) else {
            openProblem = true
            return
        }
        show(client)
    }

    // base is the file as it was opened, so the server can keep changes from your other device.
    // Returns the saved file, or nil if it didn't save.
    private func save(_ client: Client, base: Client?) async -> Client? {
        func json(_ value: Client) -> Any? {
            (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        guard var body = json(client) as? [String: Any] else { return nil }
        if let base, let original = json(base) { body["base"] = original }
        let result = await api("/admin/clients/\(client.id)", "PUT", body)
        guard result.status == 200 else { return nil }
        let latest = (try? JSONDecoder().decode(ClientSaveReply.self, from: Data(result.body.utf8)))?.client ?? client
        clients.removeAll { $0.id == client.id }
        clients.append(ClientRef(id: client.id, name: latest.name))
        clients.sort { $0.name < $1.name }
        return latest
    }

    private func remove(_ client: Client) async -> Bool {
        guard await api("/admin/clients/\(client.id)", "DELETE", nil).status == 200 else { return false }
        clients.removeAll { $0.id == client.id }
        unsaved = false
        editing = nil
        return true
    }
}

// MARK: - Punch cards

private struct PunchState: Decodable {
    struct Reward: Decodable { let at: String; let reward: String }
    let on: Bool
    let visits: Int
    let reward: String
    let count: Int
    let full: Bool
    let rewards: [Reward]
    let link: String?
    let wallet: String // none, ok or waiting
    let inWallet: String? // where the client keeps their card, in words
    let problem: String?
}

private struct ServerProblem: Decodable {
    let error: String
    let alreadyCharged: Bool?
}

private func problemText(_ body: String) -> String {
    (try? JSONDecoder().decode(ServerProblem.self, from: Data(body.utf8)))?.error ?? "That didn't work. Details are in Settings."
}

// Opens Messages with the text written, ready to send.
@MainActor private func openMessages(phone: String, message: String) async -> Bool {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    let number = phone.filter { $0.isNumber || $0 == "+" }
    guard !number.isEmpty,
          let body = message.addingPercentEncoding(withAllowedCharacters: allowed),
          let url = URL(string: "sms:\(number)&body=\(body)") else { return false }
    return await UIApplication.shared.open(url)
}

// Opens another app by its ID. Apple has no public way to do this, so it uses a hidden one,
// which is fine outside the App Store. Returns false if this app is still on screen afterwards.
@MainActor private func openApp(id: String) async -> Bool {
    let getWorkspace = NSSelectorFromString("defaultWorkspace")
    let open = NSSelectorFromString("openApplicationWithBundleID:")
    guard let type = NSClassFromString("LSApplicationWorkspace") as? NSObject.Type,
          type.responds(to: getWorkspace),
          let workspace = type.perform(getWorkspace)?.takeUnretainedValue() as? NSObject,
          workspace.responds(to: open), let code = workspace.method(for: open) else { return false }
    typealias Open = @convention(c) (NSObject, Selector, NSString) -> Bool
    guard unsafeBitCast(code, to: Open.self)(workspace, open, id as NSString) else { return false }
    try? await Task.sleep(for: .seconds(1.5))
    return UIApplication.shared.applicationState != .active
}

// Opens one of the Stripe apps. If the iPhone won't allow it, a shortcut does it instead.
private struct OpenAppButton: View {
    let title: String
    let icon: String
    let appName: String
    let appID: String
    @State private var useShortcut = false // until the app closes
    @State private var failed = false
    @State private var opening = false

    init(_ title: String, icon: String, appName: String, appID: String) {
        self.title = title
        self.icon = icon
        self.appName = appName
        self.appID = appID
    }

    var body: some View {
        Button(title, systemImage: icon) { Task { await tap() } }
            .disabled(opening)
            .alert("\(appName) didn't open", isPresented: $failed) {
                Button("Use the shortcut") { Task { useShortcut = await runShortcut() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Check that it's installed. If it is, make a shortcut named \(title) with the Open App action set to \(appName), then tap Use the shortcut.")
            }
    }

    private func tap() async {
        opening = true
        defer { opening = false }
        if useShortcut, await runShortcut() { return }
        failed = !(await openApp(id: appID))
    }

    private func runShortcut() async -> Bool {
        var link = URLComponents(string: "shortcuts://run-shortcut")
        link?.queryItems = [URLQueryItem(name: "name", value: title)]
        guard let url = link?.url else { return false }
        return await UIApplication.shared.open(url)
    }
}

private struct PunchDots: View {
    let count: Int
    let visits: Int

    var body: some View {
        Group {
            if visits > 8 {
                Text("\(count) of \(visits)")
            } else {
                HStack(spacing: 6) {
                    ForEach(0..<visits, id: \.self) { index in
                        Image(systemName: index < count ? "circle.fill" : "circle")
                    }
                }
            }
        }
        .foregroundStyle(.brandPink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of \(visits) punches")
    }
}

// The punch card part of a client file. Changes save right away, without the Save button.
private struct PunchSection: View {
    let client: Client
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var state: PunchState?
    @State private var busy = false
    @State private var problem = ""
    @State private var confirmReward = false

    var body: some View {
        Section {
            if let state, state.on {
                PunchDots(count: state.count, visits: state.visits)
                    .reloadOnReturn { await load() }
                if let place = state.inWallet { LabeledContent("On their phone", value: place) }
                if state.full {
                    Button("Give reward: \(state.reward)") { confirmReward = true }
                        .confirmationDialog(
                            "Give \(client.name) \(state.reward)? This starts a new card and can't be undone.",
                            isPresented: $confirmReward, titleVisibility: .visible
                        ) {
                            Button("Give reward") { Task { await send("reward") } }
                            Button("Cancel", role: .cancel) {}
                        }
                } else {
                    Button("Add punch") { Task { await send("add") } }
                }
                if state.count > 0 {
                    Button("Undo last punch") { Task { await send("undo") } }
                }
                Button("Text their card") { Task { await textCard() } }
                if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
            } else if state == nil {
                // A visible row, because an empty section never starts loading.
                Text(problem.isEmpty ? "Loading punches..." : problem)
                    .foregroundStyle(.brandMuted)
                    .task { await load() }
            }
        } header: {
            if state?.on == true { Text("Punch card") }
        } footer: {
            if let state, state.on { Text(footer(state)) }
        }
        .disabled(busy)
    }

    private func footer(_ state: PunchState) -> String {
        var lines: [String] = []
        if state.wallet == "ok" && state.inWallet != "Not added yet" { lines.append("Their Wallet card is up to date.") }
        if state.wallet == "waiting" { lines.append("Saved. Their Wallet card isn't updated yet. \(state.problem ?? "It will try again by itself.")") }
        if !state.rewards.isEmpty { lines.append("Rewards given: \(state.rewards.count).") }
        return lines.joined(separator: " ")
    }

    private func load() async {
        let result = await api("/admin/clients/\(client.id)/punches", "GET", nil)
        if let fresh = try? JSONDecoder().decode(PunchState.self, from: Data(result.body.utf8)) {
            state = fresh
        } else if state == nil && !Task.isCancelled {
            problem = "Punches aren't loading. Details are in Settings."
        }
    }

    @discardableResult private func send(_ action: String) async -> Bool {
        busy = true
        defer { busy = false }
        problem = ""
        let result = await api("/admin/clients/\(client.id)/punches", "POST", ["action": action])
        guard result.status == 200,
              let fresh = try? JSONDecoder().decode(PunchState.self, from: Data(result.body.utf8)) else {
            problem = result.status == 0 ? "No answer. Check the punches before you try again." : problemText(result.body)
            await load()
            return false
        }
        state = fresh
        return true
    }

    private func textCard() async {
        guard !client.phone.isEmpty else {
            problem = "Add their phone number first."
            return
        }
        guard client.noTexts != true else {
            problem = "They asked you not to text them. You can change this under Contact."
            return
        }
        if state?.link == nil {
            guard await send("card") else { return }
        }
        guard let state, let link = state.link else { return }
        let name = client.name.split(separator: " ").first.map(String.init) ?? "there"
        let message = "Hi \(name)! Here's your Beauty Rewards punch card: \(link) You get a punch each visit, and \(state.visits) punches gets you \(state.reward)."
        if !(await openMessages(phone: client.phone, message: message)) { problem = "Couldn't open Messages." }
    }
}

private struct PunchSettings: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    private struct Reply: Decodable {
        let on: Bool
        let visits: Int
        let reward: String
        let connected: Bool
    }

    @State private var on = false
    @State private var visits = 5
    @State private var reward = ""
    @State private var connected = true
    @State private var loaded = false
    @State private var note = ""

    var body: some View {
        Form {
            Section {
                Toggle("Punch cards", isOn: $on)
                Stepper("\(visits) visits", value: $visits, in: 2...20)
                TextField("Reward, like $20 off", text: $reward)
                Button("Save") { Task { await save() } }
                    .disabled(!loaded || reward.trimmingCharacters(in: .whitespaces).isEmpty)
                if !note.isEmpty { Text(note).foregroundStyle(.brandMuted) }
            } footer: {
                Text("When this is on, punches show in client files and on Today, and your website mentions the reward.")
            }
            if loaded && !connected {
                Section("Wallet cards") {
                    Text("Not connected yet. Punches still count here. Wallet cards start once your EpassCard key is in Cloudflare.")
                        .foregroundStyle(.brandMuted)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Punch cards")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func show(_ body: String) -> Bool {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(body.utf8)) else { return false }
        on = reply.on
        visits = reply.visits
        reward = reply.reward
        connected = reply.connected
        loaded = true
        return true
    }

    private func load() async {
        guard !loaded else { return }
        let result = await api("/admin/loyalty", "GET", nil)
        if !show(result.body) && !Task.isCancelled { note = "Not loading. Details are in Settings." }
    }

    private func save() async {
        dismissKeyboard()
        let result = await api("/admin/loyalty", "PUT", ["on": on, "visits": visits, "reward": reward])
        note = result.status == 200 && show(result.body) ? "Saved" : problemText(result.body)
    }
}

// A photo under My Work on the website
private struct WorkPhoto: Codable, Identifiable, Equatable {
    let id: String
    var name: String
}

private struct WorkReply: Decodable { let photos: [WorkPhoto] }

// One you picked that isn't on the website yet
private struct WorkDraft: Identifiable {
    let id = UUID().uuidString.lowercased()
    let photo: Data
    let small: Data
    var name = ""
}

// Made smaller and redrawn, which also leaves out where and when it was taken.
private func smallerPhoto(_ data: Data, longest: Int, quality: CGFloat) -> Data? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: longest
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: quality)
}

private struct WorkView: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var photos: [WorkPhoto]?
    @State private var failed = false
    @State private var problem = ""
    @State private var picked: [PhotosPickerItem] = []
    @State private var drafts: [WorkDraft] = []
    @State private var posting = false
    @State private var opening = false
    @State private var renaming: WorkPhoto?
    @State private var newName = ""
    @State private var deleting: WorkPhoto?

    private var askingName: Binding<Bool> { Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }) }
    private var askingDelete: Binding<Bool> { Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }) }

    private var list: some View {
        List {
            if failed {
                Text(photos == nil ? "Your photos didn't load. Pull down to try again." : "Couldn't refresh, so this may be out of date.")
                    .foregroundStyle(.brandPink)
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
            if opening { ProgressView("Getting your photos ready...") }
            if let photos {
                if photos.isEmpty {
                    Text("No photos yet. My Work stays off your website until you add one.").foregroundStyle(.brandMuted)
                } else {
                    Section {
                        ForEach(photos) { row($0) }
                            .onMove { from, to in Task { await move(from, to) } }
                    } footer: {
                        Text("Hold and drag to change the order. Tap one to change its name. Swipe left to delete it.")
                    }
                }
            } else if !failed {
                Text("Loading your photos...").foregroundStyle(.brandMuted)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.brandBg.ignoresSafeArea())
        .tint(.brandPink)
        .refreshable { await Task { await load() }.value }
        .task { if photos == nil { await load() } }
    }

    private var page: some View {
        list
            .navigationTitle("My Work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhotosPicker(selection: $picked, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images) {
                    Label("Add photos", systemImage: "plus")
                }
                .disabled(opening || photos == nil)
            }
            .onChange(of: picked) { _, items in
                if !items.isEmpty { Task { await open(items) } }
            }
            .sheet(isPresented: $posting, onDismiss: { drafts = [] }) {
                PostWorkSheet(drafts: $drafts, api: api) { photos = $0 }
            }
    }

    var body: some View {
        page
            .alert("Name this photo", isPresented: askingName, presenting: renaming) { photo in
                TextField("Like Classic Full Set", text: $newName)
                Button("Save") { Task { await rename(photo) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It shows on the photo. Leave it empty for no name.")
            }
            .confirmationDialog("Delete this photo from your website?", isPresented: askingDelete, titleVisibility: .visible, presenting: deleting) { photo in
                Button("Delete photo", role: .destructive) { Task { await delete(photo) } }
                Button("Keep it", role: .cancel) {}
            } message: { _ in
                Text("The one in your phone's photos stays.")
            }
    }

    private func rename(_ photo: WorkPhoto) async { await send("/admin/work/\(photo.id)", "PATCH", ["name": newName]) }
    private func delete(_ photo: WorkPhoto) async { await send("/admin/work/\(photo.id)", "DELETE", nil) }

    private func row(_ photo: WorkPhoto) -> some View {
        Button {
            newName = photo.name
            renaming = photo
        } label: {
            HStack(spacing: 14) {
                AsyncImage(url: URL(string: "\(workerBase(KeychainStore.address) ?? defaultWorkerURL)/work/\(photo.id)-small.jpg")) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.brandSurface
                }
                .frame(width: 64, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
                Text(photo.name.isEmpty ? "No name" : photo.name)
                    .foregroundStyle(photo.name.isEmpty ? .brandMuted : .brandText)
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", role: .destructive) { deleting = photo }
        }
    }

    private func load() async {
        let result = await api("/admin/work", "GET", nil)
        if Task.isCancelled { return }
        if result.status == 200, let reply = try? JSONDecoder().decode(WorkReply.self, from: Data(result.body.utf8)) {
            photos = reply.photos
            failed = false
        } else {
            failed = true
        }
    }

    // Every change answers with the whole list, so this always shows what's really on the website.
    private func send(_ path: String, _ method: String, _ body: [String: Any]?) async {
        problem = ""
        let result = await api(path, method, body)
        if result.status == 200, let reply = try? JSONDecoder().decode(WorkReply.self, from: Data(result.body.utf8)) {
            photos = reply.photos
        } else {
            problem = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
            await load()
        }
    }

    private func move(_ from: IndexSet, _ to: Int) async {
        guard var order = photos else { return }
        order.move(fromOffsets: from, toOffset: to)
        photos = order
        await send("/admin/work", "PUT", ["order": order.map(\.id)])
    }

    private func open(_ items: [PhotosPickerItem]) async {
        picked = []
        problem = ""
        opening = true
        var ready: [WorkDraft] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let draft = await Task.detached { () -> WorkDraft? in
                guard let photo = smallerPhoto(data, longest: 1600, quality: 0.8),
                      let small = smallerPhoto(data, longest: 560, quality: 0.75) else { return nil }
                return WorkDraft(photo: photo, small: small)
            }.value
            if let draft { ready.append(draft) }
        }
        opening = false
        if ready.count < items.count { problem = "\(items.count - ready.count) of those photos couldn't be opened." }
        drafts = ready
        posting = !ready.isEmpty
    }
}

// Shows what you picked before any of it goes public.
private struct PostWorkSheet: View {
    @Binding var drafts: [WorkDraft]
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let onPosted: @MainActor ([WorkPhoto]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var problem = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach($drafts) { $draft in
                        HStack(spacing: 14) {
                            if let image = UIImage(data: draft.small) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 64, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .accessibilityHidden(true)
                            }
                            TextField("Name, like Classic Full Set", text: $draft.name)
                        }
                    }
                    .onDelete { drafts.remove(atOffsets: $0) }
                } footer: {
                    Text("Anyone can see these on your website. Only post a client's photo if they told you yes to posting it. Names are optional.")
                }
                .disabled(sending)
                Section {
                    Button(sending ? "Posting..." : "Post to website") { Task { await post() } }
                        .disabled(sending || drafts.isEmpty)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .tint(.brandPink)
            .navigationTitle(drafts.count == 1 ? "Post photo" : "Post photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(sending) }
            }
            .interactiveDismissDisabled()
        }
    }

    // One at a time. Any that don't go through stay here to try again, and none can post twice.
    private func post() async {
        dismissKeyboard()
        sending = true
        defer { sending = false }
        problem = ""
        while let draft = drafts.first {
            let result = await api("/admin/work", "POST", [
                "id": draft.id, "name": draft.name, "photo": draft.photo.base64EncodedString(), "small": draft.small.base64EncodedString()
            ])
            guard result.status == 200, let reply = try? JSONDecoder().decode(WorkReply.self, from: Data(result.body.utf8)) else {
                problem = result.status == 0 ? "No answer. Check your connection and tap Post again." : problemText(result.body)
                return
            }
            onPosted(reply.photos)
            drafts.removeFirst()
        }
        dismiss()
    }
}

private struct RebookSettings: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    private struct Reply: Decodable {
        let on: Bool
        let mail: String
        let days: [String: Int]
    }

    private let kinds = [("lashes", "Lash fills"), ("brows", "Brows and lash lifts"), ("facials", "Facials and peels"), ("waxing", "Waxing")]
    @State private var on = false
    @State private var mail = ""
    @State private var days: [String: Int] = [:]
    @State private var loaded = false
    @State private var note = ""

    var body: some View {
        Form {
            Section {
                Toggle("Rebooking emails", isOn: $on)
            } footer: {
                Text("Emails clients when it's time to come back, if they said yes and haven't booked. While this is on, your booking form has an optional checkbox for it. For clients you add yourself, turn it on in their file.")
            }
            Section {
                TextField("PO box, city, state, ZIP", text: $mail, axis: .vertical)
            } header: {
                Text("Mailing address")
            } footer: {
                Text("The law says promo emails need one. It shows at the bottom of each email, so use a PO box instead of your home.")
            }
            Section("When to send it") {
                ForEach(kinds, id: \.0) { kind in
                    Picker(kind.1, selection: Binding(get: { days[kind.0] ?? 0 }, set: { days[kind.0] = $0 })) {
                        ForEach(Set([0, 14, 21, 28, 35, 42, 56, days[kind.0] ?? 0]).sorted(), id: \.self) {
                            Text($0 == 0 ? "Never" : "After \($0 / 7) weeks").tag($0)
                        }
                    }
                }
            }
            Section {
                Button("Save") { Task { await save() } }.disabled(!loaded)
                if !note.isEmpty { Text(note).foregroundStyle(.brandMuted) }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .tint(.brandPink)
        .navigationTitle("Rebooking emails")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func show(_ body: String) -> Bool {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(body.utf8)) else { return false }
        on = reply.on
        mail = reply.mail
        days = reply.days
        loaded = true
        return true
    }

    private func load() async {
        guard !loaded else { return }
        let result = await api("/admin/rebook", "GET", nil)
        if !show(result.body) && !Task.isCancelled { note = "Not loading. Details are in Settings." }
    }

    private func save() async {
        dismissKeyboard()
        let result = await api("/admin/rebook", "PUT", ["on": on, "mail": mail, "days": days])
        if result.status == 200 && show(result.body) {
            note = "Saved"
        } else {
            note = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
        }
    }
}

private struct ClientSaveReply: Decodable {
    let client: Client?
}

// MARK: - Client file as a PDF

private struct ClientFile: Identifiable {
    let id = UUID()
    let name: String
    let email: String
    let data: Data

    var fileName: String {
        let safe = name.filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
        return "\(safe.isEmpty ? "Client" : safe) file.pdf"
    }
}

// Dark text on white, so it prints and reads well anywhere.
private enum ClientFilePDF {
    private static let page = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
    private static let margin: CGFloat = 54
    private static var width: CGFloat { page.width - margin * 2 }
    private static var tallest: CGFloat { page.height - margin * 2 }

    static func make(client: Client, forms: [SignedConsent], punches: PunchState, payments: [ClientPayment]) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            var y = margin

            func room(_ height: CGFloat) {
                if y + height > page.height - margin {
                    context.beginPage()
                    y = margin
                }
            }
            func write(_ text: String, _ font: UIFont, color: UIColor = .black, after: CGFloat = 6, bullet: Bool = false) {
                let style = NSMutableParagraphStyle()
                if bullet { // wrapped lines sit under the words, not under the dot
                    style.headIndent = 13
                    style.tabStops = [NSTextTab(textAlignment: .left, location: 13)]
                }
                let line = NSAttributedString(string: (bullet ? "•\t" : "") + text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
                let fit = CGSize(width: width, height: .greatestFiniteMagnitude)
                let height = ceil(line.boundingRect(with: fit, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
                // A note longer than a whole page is written in two halves.
                if height > tallest, text.count > 1 {
                    let middle = text.index(text.startIndex, offsetBy: text.count / 2)
                    let split = text[..<middle].lastIndex(of: " ") ?? middle
                    write(String(text[..<split]), font, color: color, after: 0)
                    write(String(text[split...]).trimmingCharacters(in: .whitespaces), font, color: color, after: after)
                    return
                }
                room(height)
                line.draw(with: CGRect(x: margin, y: y, width: width, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                y += height + after
            }
            let body = UIFont.systemFont(ofSize: 11.5)
            let bold = UIFont.boldSystemFont(ofSize: 11.5)
            func heading(_ text: String) {
                room(70) // keeps a heading with what follows it
                y += 10
                write(text, .boldSystemFont(ofSize: 16))
            }
            func fact(_ label: String, _ value: String) {
                room(40) // keeps a label with its first line
                write(label, bold, after: 1)
                write(value.isEmpty ? "Nothing saved" : value, body, after: 9)
            }

            write("Your client file", .boldSystemFont(ofSize: 24), after: 2)
            write("Esthetics By Kel. Made \(Date().formatted(date: .long, time: .omitted)).", body, color: .darkGray)

            heading("Contact")
            fact("Name", client.name)
            fact("Phone", client.phone)
            fact("Email", client.email)

            heading("Health details")
            fact("Allergies and skin conditions", client.allergies)
            fact("Medications and strong skincare", client.medications)
            fact("Photos", client.photoPermission ? "Allowed" : "Not allowed")
            fact("Texts", client.noTexts == true ? "Asked for no texts" : "Allowed")
            fact("Emails about your next visit", client.rebook == true ? "Said yes" : "Off")
            fact("Service notes", client.serviceNotes)

            heading("Visit notes")
            if client.visits.isEmpty { write("Nothing saved", body) }
            for visit in client.visits { write(visit, body, after: 9) }

            heading("Punch card")
            write("\(punches.count) of \(punches.visits) punches.", body)
            for reward in punches.rewards { write("Reward used: \(reward.reward), \(signedDate(reward.at))", body) }

            heading("Payments")
            if payments.isEmpty { write("Nothing saved", body) }
            for payment in payments {
                write(([shortDate(payment.date), payment.service ?? "", payment.method].filter { !$0.isEmpty } + [payment.amount]).joined(separator: ", "), body)
            }

            heading("Who handles your information")
            for line in [
                "Cloudflare (cloudflare.com): storage of your bookings, your answers to the booking questions and this client file, including what you paid.",
                "Resend (resend.com): the emails about your appointments, gift card emails, and emails about your next visit if you said yes.",
                "Stripe (stripe.com): your name, email, the service booked, your saved card and card payments at your appointments.",
                "EpassCard (epasscard.com): your first name and visit count, only if you have a punch card."
            ] { write(line, body) }

            heading("Signed consent forms")
            write(forms.isEmpty ? "None signed" : "Each one is on its own page after this.", body)
            // One page per service, each with the agreement and signature. Services signed
            // together say so, since they share one signature.
            for form in forms {
                for part in form.forms {
                    context.beginPage()
                    y = margin
                    write("Signed consent form", body, color: .darkGray, after: 2)
                    write(part.title, .boldSystemFont(ofSize: 18), after: 12)
                    write("What can happen", bold, after: 3)
                    for risk in part.risks { write(risk, body, after: 3, bullet: true) }
                    y += 8
                    write("What to tell Kel first", bold, after: 3)
                    for item in part.tellMe { write(item, body, after: 3, bullet: true) }
                    y += 8
                    write("Agreement", bold, after: 3)
                    for text in form.agreement.components(separatedBy: "\n") where !text.isEmpty { write(text, body) }
                    write("Photos: \(form.photos ? "Allowed" : "Not allowed")", body)
                    let others = form.forms.filter { $0.id != part.id }.map(\.title)
                    if !others.isEmpty { write("Signed together with: \(others.joined(separator: ", "))", body) }
                    write("Signed by \(form.name), \(signedDate(form.signedAt))", bold)
                    if let data = Data(base64Encoded: form.signature), let image = UIImage(data: data), image.size.width > 0 {
                        let scale = min(220 / image.size.width, 90 / image.size.height)
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        room(size.height)
                        image.draw(in: CGRect(origin: CGPoint(x: margin, y: y), size: size))
                    } else {
                        write("The signature couldn't be shown here.", body)
                    }
                }
            }
        }
    }
}

// These go straight from memory to the share sheet.
private struct PDFExport: Transferable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }.suggestedFileName { $0.name }
    }
}

private struct CSVExport: Transferable {
    let logs: [ReceiptLogEntry]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text.utf8) }.suggestedFileName("receipts.csv")
    }

    private var text: String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = logs.map { e in
            [e.timestamp.ISO8601Format(), e.vendor, e.total, e.taxPaid, e.category,
             e.needsUseTaxReview ? "yes" : "no"].map(q).joined(separator: ",")
        }
        return (["date,vendor,total,tax_paid,category,use_tax_review"] + rows).joined(separator: "\n")
    }
}

private struct PDFPages: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

// Shows the file first. Nothing is sent until you tap Send in Mail or pick an app.
private struct ClientFilePreview: View {
    let file: ClientFile
    @Environment(\.dismiss) private var dismiss
    @State private var emailing = false
    @State private var note = ""

    private var canEmail: Bool { MFMailComposeViewController.canSendMail() && file.email.contains("@") }

    var body: some View {
        NavigationStack {
            PDFPages(data: file.data)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 10) {
                        Text(canEmail
                            ? "This goes to \(file.email). Read it through first, including your own notes."
                            : "Read it through first, including your own notes. Send it only to the email or phone number they booked with.")
                            .font(.footnote).foregroundStyle(.brandMuted).multilineTextAlignment(.center)
                        if canEmail {
                            Button { emailing = true } label: {
                                Text("Email to client").fontWeight(.semibold).frame(maxWidth: .infinity)
                                    .padding(.vertical, 6).foregroundStyle(.brandBg)
                            }
                            .brandProminentButton()
                            .tint(.brandPink)
                        }
                        ShareLink(canEmail ? "Send another way" : "Send", item: PDFExport(name: file.fileName, data: file.data), preview: SharePreview(file.fileName))
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.brandSurface)
                }
                .navigationTitle(file.fileName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Close") { dismiss() } }
        }
        .sheet(isPresented: $emailing) {
            ClientFileEmail(file: file) { result in
                emailing = false
                switch result {
                case .sent: note = "Mail is sending it to \(file.email)."
                case .failed: note = "Mail couldn't send it. Check the Mail app and try again."
                default: break
                }
            }
            .ignoresSafeArea()
        }
        .alert("Client file", isPresented: Binding(get: { !note.isEmpty && !emailing }, set: { if !$0 { note = "" } })) {
            Button("OK") {}
        } message: {
            Text(note)
        }
    }
}

private struct ClientFileEmail: UIViewControllerRepresentable {
    let file: ClientFile
    let finish: (MFMailComposeResult) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([file.email])
        mail.setSubject("Your client file from Esthetics By Kel")
        let first = file.name.split(separator: " ").first.map(String.init) ?? file.name
        mail.setMessageBody("""
        Hi \(first),

        Here's the copy of your client file you asked for. It has your contact info, health details, visit notes and signed forms, so please keep it somewhere private.

        If anything looks wrong, or you'd like me to delete it, just let me know.

        Esthetics By Kel
        """, isHTML: false)
        mail.addAttachmentData(file.data, mimeType: "application/pdf", fileName: file.fileName)
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    @MainActor final class Coordinator: NSObject, @preconcurrency MFMailComposeViewControllerDelegate {
        let finish: (MFMailComposeResult) -> Void
        init(finish: @escaping (MFMailComposeResult) -> Void) { self.finish = finish }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?) {
            finish(result)
        }
    }
}

// Their saved card, in the client file
// A payment that's marked with who it was from
struct ClientPayment: Decodable, Identifiable {
    let id: String
    let cents: Int
    let refundedCents: Int
    let method: String
    let date: Double
    let service: String?
    let stripe: Bool

    var amount: String {
        refundedCents > 0 ? "\(money(cents)), refunded \(money(refundedCents))" : money(cents)
    }
}

// Everything a client has paid, in their file
private struct PaymentsSection: View {
    let clientID: String
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var payments: [ClientPayment]?
    @State private var problem = false

    var body: some View {
        Section("Payments") {
            if let payments, !payments.isEmpty {
                ForEach(payments) { row($0) }
            } else {
                Text(payments != nil ? "None yet" : problem ? "Their payments didn't load." : "Loading payments...")
                    .foregroundStyle(.brandMuted)
            }
        }
        .task(id: clientID) { await load() }
    }

    private func row(_ payment: ClientPayment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(shortDate(payment.date), value: payment.amount)
            Text([payment.service ?? "", payment.method].filter { !$0.isEmpty }.joined(separator: ", "))
                .font(.caption).foregroundStyle(.brandMuted)
        }
    }

    private func load() async {
        let result = await api("/admin/clients/\(clientID)/payments", "GET", nil)
        if let fresh = try? JSONDecoder().decode(ClientPayments.self, from: Data(result.body.utf8)) {
            payments = fresh.payments
        } else if !Task.isCancelled {
            problem = true
        }
    }
}

private struct ClientPayments: Decodable { let payments: [ClientPayment] }

// Marks a booking paid: picks the Stripe payment it was, or saves cash and payment apps.
private struct PaidSheet: View {
    let booking: BookingItem
    let clientID: String?
    let priceCents: Int?
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let onChange: @MainActor () async -> Void

    private struct Found: Decodable, Identifiable { let id: String; let cents: Int; let method: String; let date: Double }
    private struct Reply: Decodable { let paid: [ClientPayment]; let found: [Found]? }

    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID().uuidString // the same for every try, so a payment is never saved twice
    @State private var reply: Reply?
    @State private var amount = ""
    @State private var method = "Cash"
    @State private var busy = false
    @State private var problem = ""
    @State private var removing: ClientPayment?

    var body: some View {
        NavigationStack {
            Form {
                if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
                paidSection
                stripeSection
                otherSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.brandBg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .confirmationDialog(
                removing?.stripe == true ? "Take their name off this payment? The money isn't touched." : "Delete this payment? It won't count in Money anymore.",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { payment in
                Button("Undo payment", role: .destructive) { Task { await undo(payment) } }
                Button("Cancel", role: .cancel) {}
            }
            .disabled(busy)
            .navigationTitle(booking.clientName ?? booking.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .refreshable { await Task { await load() }.value }
            .task {
                if let priceCents, amount.isEmpty { amount = String(format: "%.2f", Double(priceCents) / 100) }
                await load()
            }
            .reloadOnReturn { await load() }
        }
    }

    @ViewBuilder private var paidSection: some View {
        if let paid = reply?.paid, !paid.isEmpty {
            Section("Already marked") {
                ForEach(paid) { payment in
                    LabeledContent(payment.method, value: payment.amount)
                    Button("Undo") { removing = payment }
                }
            }
        }
    }

    @ViewBuilder private var stripeSection: some View {
        Section {
            if let found = reply?.found {
                if found.isEmpty { Text("No new payments yet").foregroundStyle(.brandMuted) }
                ForEach(found) { payment in
                    Button { Task { await save(["chargeId": payment.id]) } } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(money(payment.cents)).fontWeight(.semibold)
                            Text("\(payment.method), \(Date(timeIntervalSince1970: payment.date).formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.brandMuted)
                        }
                    }
                    .foregroundStyle(.brandText)
                }
            } else {
                Text(reply != nil ? "Stripe isn't loading." : problem.isEmpty ? "Loading..." : "Not loaded").foregroundStyle(.brandMuted)
            }
            Button("Check again") { Task { await load() } }
        } header: {
            Text("Paid by card (tap theirs)")
        }
    }

    @ViewBuilder private var otherSection: some View {
        Section {
            TextField("Amount (USD)", text: $amount).keyboardType(.decimalPad)
            Picker("Paid by", selection: $method) {
                ForEach(["Cash", "Zelle", "Cash App", "Apple Cash", "Other"], id: \.self) { Text($0) }
            }
            Button("Save payment") { Task { await saveOther() } }
                .disabled((dollars(amount) ?? 0) <= 0)
        } header: {
            Text("Paid another way")
        } footer: {
            Text("This also counts it in Money, so don't log it there too.")
        }
    }

    private func load() async {
        var query = URLComponents()
        query.queryItems = [
            URLQueryItem(name: "uid", value: booking.uid),
            URLQueryItem(name: "at", value: String(Int(booking.startTime.timeIntervalSince1970)))
        ]
        let result = await api("/admin/paid?\(query.percentEncodedQuery ?? "")", "GET", nil)
        if result.status == 200, let fresh = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            reply = fresh
        } else if !Task.isCancelled {
            problem = "Their payments didn't load. Pull down to try again."
        }
    }

    private func saveOther() async {
        guard let paid = dollars(amount), paid > 0 else { return }
        await save(["id": id, "amountCents": Int((paid * 100).rounded()), "method": method])
    }

    private func save(_ details: [String: Any]) async {
        var body = details
        body["uid"] = booking.uid
        body["name"] = booking.clientName ?? ""
        body["service"] = booking.services
        if let clientID { body["clientId"] = clientID }
        await send("/admin/paid", "POST", body, closes: true)
    }

    private func undo(_ payment: ClientPayment) async {
        await send("/admin/\(payment.stripe ? "paid" : "income")/\(payment.id)", "DELETE", nil, closes: false)
    }

    private func send(_ path: String, _ verb: String, _ body: [String: Any]?, closes: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = ""
        let result = await api(path, verb, body)
        if result.status == 200 || result.status == 201 {
            await onChange()
            if closes { dismiss() } else { await load() }
        } else {
            await load()
            problem = result.status == 0 ? "No answer. Check what's marked here before you try again." : problemText(result.body)
        }
    }
}

private struct CardSection: View {
    let clientID: String
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var card: CardOnFile?
    @State private var confirming = false
    @State private var removing = false
    @State private var problem = ""

    var body: some View {
        Section {
            if let card, card.saved {
                LabeledContent("Card on file", value: card.label ?? "Can't be used again")
                Button("Delete saved card", role: .destructive) { confirming = true }
                    .disabled(removing)
                    .confirmationDialog("Delete their saved card? You can't charge a late fee without one, even for appointments already booked.", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Delete card", role: .destructive) { Task { await remove() } }
                        Button("Keep it", role: .cancel) {}
                    }
                if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
            } else {
                Text(card == nil ? (problem.isEmpty ? "Checking for a saved card..." : problem) : "No card saved")
                    .foregroundStyle(.brandMuted)
            }
        }
        .task(id: clientID) { await load() }
    }

    private func load() async {
        let result = await api("/admin/clients/\(clientID)/card", "GET", nil)
        if result.status == 200, let fresh = try? JSONDecoder().decode(CardOnFile.self, from: Data(result.body.utf8)) {
            card = fresh
        } else if !Task.isCancelled && card == nil {
            problem = "Their saved card didn't load."
        }
    }

    private func remove() async {
        removing = true
        defer { removing = false }
        problem = ""
        let result = await api("/admin/clients/\(clientID)/card", "DELETE", nil)
        if result.status != 200 { problem = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body) }
        await load()
    }
}

private struct ClientSheet: View {
    @State var client: Client
    let isNew: Bool
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let save: (Client, Client?) async -> Client?
    let delete: (Client) async -> Bool
    let close: () -> Void
    @Binding var unsaved: Bool

    @State private var newVisit = ""
    @State private var noteTried = (text: "", line: "")
    @State private var saved: Client?
    @State private var signing: ConsentRequest?
    @State private var editingVisit: Int?
    @State private var visitText = ""
    @State private var failed = false
    @State private var confirmDelete = false
    @State private var deleteFailed = false
    @State private var confirmClose = false
    @State private var saving = false
    @State private var makingFile = false
    @State private var clientFile: ClientFile?
    @State private var fileProblem = ""

    private var hasChanges: Bool {
        !newVisit.isEmpty || (saved != nil && saved != client)
    }

    // "Dec 24, 2026 at 4:29 AM: note" keeps its date when the note is edited.
    private func splitVisit(_ visit: String) -> (date: String, note: String) {
        guard let range = visit.range(of: ": ") else { return ("", visit) }
        return (String(visit[..<range.upperBound]), String(visit[range.upperBound...]))
    }

    // Saves only the visit list, so other unsaved typing still waits for the Save button.
    private func saveVisits() {
        var updated = saved ?? client
        updated.visits = client.visits
        Task {
            if await save(updated, saved) != nil { saved = updated } else { failed = true }
        }
    }

    // Gets every signed form and the punch card first. If one doesn't load there's no file,
    // because the client has a right to all of it.
    private func makeFile() async {
        makingFile = true
        defer { makingFile = false }
        // The newest copy, in case something was signed or changed on your other device.
        let latest = await api("/admin/clients/\(client.id)", "GET", nil)
        guard latest.status == 200, let person = try? JSONDecoder().decode(Client.self, from: Data(latest.body.utf8)) else {
            fileProblem = "This client's file didn't load. Check your connection and try again."
            return
        }
        var forms: [SignedConsent] = []
        for summary in person.consents ?? [] {
            let reply = await api("/admin/clients/\(person.id)/consents/\(summary.id)", "GET", nil)
            guard reply.status == 200, let form = try? JSONDecoder().decode(SignedConsent.self, from: Data(reply.body.utf8)) else {
                fileProblem = "A signed form didn't load, so the file would be missing something. Check your connection and try again."
                return
            }
            forms.append(form)
        }
        let reply = await api("/admin/clients/\(person.id)/punches", "GET", nil)
        guard reply.status == 200, let punches = try? JSONDecoder().decode(PunchState.self, from: Data(reply.body.utf8)) else {
            fileProblem = "The punch card didn't load, so the file would be missing something. Check your connection and try again."
            return
        }
        let history = await api("/admin/clients/\(person.id)/payments", "GET", nil)
        guard history.status == 200, let paid = try? JSONDecoder().decode(ClientPayments.self, from: Data(history.body.utf8)) else {
            fileProblem = "Their payments didn't load, so the file would be missing something. Check your connection and try again."
            return
        }
        clientFile = ClientFile(
            name: person.name, email: person.email,
            data: ClientFilePDF.make(client: person, forms: forms, punches: punches, payments: paid.payments)
        )
    }

    private func saveAll() async {
        saving = true
        defer { saving = false }
        var updated = client
        if !newVisit.isEmpty {
            // The same note keeps its time if you have to save again, so it's never added twice.
            if noteTried.text != newVisit {
                noteTried = (newVisit, "\(Date().formatted(date: .abbreviated, time: .shortened)): \(newVisit)")
            }
            updated.visits.insert(noteTried.line, at: 0)
        }
        guard let latest = await save(updated, isNew ? nil : saved) else {
            failed = true
            return
        }
        // The iPad keeps the file open beside the list.
        if isPad {
            client = latest
            saved = latest
            newVisit = ""
            noteTried = ("", "")
        } else {
            close()
        }
    }

    // In pieces, because the compiler gives up when it's all one screen.
    @ViewBuilder private var contactSection: some View {
        Section {
            TextField("Name", text: $client.name)
            TextField("Phone", text: $client.phone).keyboardType(.phonePad)
            TextField("Email", text: $client.email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
            Toggle("Don't text", isOn: Binding(
                get: { client.noTexts ?? false },
                set: { client.noTexts = $0 || saved?.noTexts != nil ? $0 : nil }
            ))
            Toggle("Email when it's time to rebook", isOn: Binding(
                get: { client.rebook ?? false },
                set: { client.rebook = $0 || saved?.rebook != nil ? $0 : nil }
            ))
        } header: {
            Text("Contact")
        } footer: {
            Text("Only turn on rebooking emails if they told you yes.")
        }
    }

    @ViewBuilder private var serviceSections: some View {
        if !isNew { CardSection(clientID: client.id, api: api) }
        Section("Before every service") {
            TextField("Allergies and skin conditions", text: $client.allergies, axis: .vertical)
            TextField("Medications (retinoids, etc.)", text: $client.medications, axis: .vertical)
            Toggle("Photos allowed", isOn: $client.photoPermission)
        }
        Section {
            ForEach(client.consents ?? []) { consent in
                NavigationLink {
                    SignedConsentView(clientID: client.id, summary: consent, api: api)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(consent.title)
                        Text("Signed \(signedDate(consent.signedAt))").font(.caption).foregroundStyle(.brandMuted)
                    }
                }
            }
            Button("Sign a consent form") { signing = ConsentRequest(id: client.id, forms: []) }
                .disabled(isNew)
        } header: {
            Text("Consent forms")
        } footer: {
            if isNew { Text("Save this client first, then open them again to sign.") }
        }
    }

    @ViewBuilder private var notesSections: some View {
        if !isNew {
            PunchSection(client: client, api: api)
            PaymentsSection(clientID: client.id, api: api)
        }
        Section("Lash map and peel notes") {
            TextField("Curl, length, strength...", text: $client.serviceNotes, axis: .vertical)
        }
        Section("Visits") {
            TextField("Notes from today", text: $newVisit, axis: .vertical)
            ForEach(Array(client.visits.enumerated()), id: \.offset) { index, visit in
                Text(visit)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) {
                            client.visits.remove(at: index)
                            saveVisits()
                        }
                        Button("Edit") {
                            visitText = splitVisit(visit).note
                            editingVisit = index
                        }
                        .tint(.gray)
                    }
            }
        }
    }

    @ViewBuilder private var fileSections: some View {
        if !isNew {
            Section {
                Button(makingFile ? "Making the file..." : "Send file to client", systemImage: "square.and.arrow.up") {
                    Task { await makeFile() }
                }
                .disabled(makingFile || hasChanges)
            } footer: {
                Text(hasChanges
                    ? "Save your changes first."
                    : "Makes a PDF of everything in this file, including your notes. You can read it before it goes anywhere.")
            }
        }
        Button("Delete client", role: .destructive) { confirmDelete = true }
            .confirmationDialog("Delete this client for good?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { deleteFailed = !(await delete(client)) } }
            }
    }

    var body: some View {
        NavigationStack {
            Form {
                contactSection
                serviceSections
                notesSections
                fileSections
            }
            .disabled(saving)
            .navigationTitle(client.name.isEmpty ? "New client" : client.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if hasChanges { confirmClose = true } else { close() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving..." : "Save") { Task { await saveAll() } }
                        .disabled(client.name.isEmpty || saving || !hasChanges)
                }
            }
            .task { if saved == nil { saved = client } }
            .onChange(of: hasChanges, initial: true) { _, now in unsaved = now }
            .interactiveDismissDisabled(hasChanges)
            .alert("Close without saving?", isPresented: $confirmClose) {
                Button("Close without saving", role: .destructive) { close() }
                Button("Keep editing", role: .cancel) {}
            }
            .fullScreenCover(item: $signing) { request in
                ConsentSigningView(request: request, api: api) { photos, consents in
                    client.photoPermission = photos
                    client.consents = consents
                    saved?.photoPermission = photos
                    saved?.consents = consents
                }
            }
            .alert(
                "Edit visit note",
                isPresented: Binding(get: { editingVisit != nil }, set: { if !$0 { editingVisit = nil } }),
                presenting: editingVisit
            ) { index in
                TextField("Note", text: $visitText)
                Button("Save") {
                    guard client.visits.indices.contains(index), !visitText.isEmpty else { return }
                    client.visits[index] = splitVisit(client.visits[index]).date + visitText
                    saveVisits()
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Not saved", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("Your changes are still here. Check Settings for the reason.")
            }
            .sheet(item: $clientFile) { ClientFilePreview(file: $0) }
            .alert("File not made", isPresented: Binding(get: { !fileProblem.isEmpty }, set: { if !$0 { fileProblem = "" } })) {
                Button("OK") {}
            } message: {
                Text(fileProblem)
            }
            .alert("Not deleted", isPresented: $deleteFailed) {
                Button("OK") {}
            } message: {
                Text("There was a problem deleting this client. Check your connection, then close this and look in the list before you try again.")
            }
        }
    }
}

struct DayStatus: Decodable {
    let uid: String
    let hasCard: Bool
    let clientId: String?
    let consentSigned: Bool
    let needsForms: [String]?
    let priceCents: Int?
    let punches: Punches?
    let paid: [ClientPayment]? // nil when payments didn't load

    struct Punches: Decodable {
        let count: Int
        let visits: Int
        let full: Bool
        let done: Bool // this appointment already has its punch
    }
}

struct DayReply: Decodable {
    let results: [DayStatus]
}

private struct TodayTab: View {
    let bookings: [BookingItem]
    let loaded: Bool
    let stale: Bool
    let filesSynced: Bool
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let refresh: @MainActor () async -> Void
    let openSettings: () -> Void

    @State private var statuses: [String: DayStatus] = [:]
    @State private var dayFailed = false
    @State private var earned: Int?
    @State private var earnedFailed = false
    @State private var notes: Client?
    @State private var notesFailed = false
    @State private var signing: ConsentRequest?
    @State private var punching = false
    @State private var punchProblem = ""
    @State private var rewarding: BookingItem?
    @State private var bookingNext: BookingItem?
    @State private var paying: BookingItem?

    // No-shows leave this screen. They stay in Bookings, where you can undo it.
    private var today: [BookingItem] {
        bookings.filter { Calendar.current.isDateInToday($0.startTime) && $0.pending != true && $0.absent != true }
    }

    private var unconfirmed: Int {
        bookings.filter { Calendar.current.isDateInToday($0.startTime) && $0.pending == true }.count
    }

    private var notLoaded: String {
        stale ? "Your bookings didn't load. Pull down to try again." : "Loading your bookings..."
    }

    // Stays on the current client for 30 minutes after their start time.
    private var next: BookingItem? {
        today.first { $0.startTime > Date().addingTimeInterval(-30 * 60) }
    }

    private var expectedStatuses: [DayStatus] {
        today.compactMap { statuses[$0.uid] }
    }

    private var expected: Int? {
        !loaded || (expectedStatuses.isEmpty && !today.isEmpty) ? nil : expectedStatuses.reduce(0) { $0 + ($1.priceCents ?? 0) }
    }

    private var unpriced: Int {
        expectedStatuses.filter { $0.priceCents == nil }.count
    }

    private func amount(_ cents: Int?) -> some View {
        Text(cents.map { money($0) } ?? "–")
            .font(.largeTitle.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        NavigationStack {
            ColumnLists {
                Section {
                    HStack(spacing: 16) {
                        amount(expected)
                        Divider()
                        amount(earned)
                    }
                } header: {
                    HStack(spacing: 32) {
                        Text("Expected today").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Earned today").frame(maxWidth: .infinity, alignment: .leading)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if unpriced > 0 {
                            Text("Expected leaves out \(unpriced) booking\(unpriced == 1 ? "" : "s") with no set price.")
                        }
                        if loaded && (stale || dayFailed) {
                            Text("Bookings couldn't refresh, so this may be out of date.").foregroundStyle(.brandPink)
                        }
                        if earnedFailed {
                            Text(earned == nil ? "Earned didn't load. Pull down to try again." : "Earned couldn't refresh, so it may be out of date.")
                                .foregroundStyle(.brandPink)
                        }
                    }
                }
                Section {
                    OpenAppButton("Take payment", icon: "creditcard", appName: "Stripe Terminal", appID: "com.stripe.standalonepos.ios")
                }
                Section("Next client") {
                    if let next {
                        Text(next.clientName ?? next.title).font(.title2.bold())
                        Text(next.startTime.formatted(date: .omitted, time: .shortened))
                        Text(next.services).foregroundStyle(.brandMuted)
                        if let status = statuses[next.uid] {
                            flags(status)
                            consentButton(next, status)
                            punchRow(next, status)
                            paidRow(next, status)
                            if let notes, notes.id == status.clientId {
                                line("Allergies", notes.allergies)
                                line("Medications", notes.medications)
                                line("Service notes", notes.serviceNotes)
                                line("Last visit", notes.visits.first ?? "")
                                if notesFailed {
                                    Text("Couldn't refresh these, so they may be out of date.").foregroundStyle(.brandPink)
                                }
                            } else if status.clientId != nil {
                                Text(notesFailed ? "Allergies and notes aren't loading. Pull down to refresh, or open their client file." : "Loading allergies and notes...")
                                    .foregroundStyle(notesFailed ? .brandPink : .brandMuted)
                            }
                        } else {
                            Text(dayFailed ? "Allergies, card and consent aren't loading. Pull down to refresh, or open their client file." : "Loading allergies and notes...")
                                .foregroundStyle(dayFailed ? .brandPink : .brandMuted)
                        }
                        if !filesSynced {
                            Text("Answers from new bookings may not be in client files yet. Pull down to try again.").foregroundStyle(.brandPink)
                        }
                    } else {
                        Text(loaded ? "No more clients today." : notLoaded)
                    }
                }
            } right: {
                Section("Today's schedule") {
                    if today.isEmpty { Text(loaded ? "No clients today." : notLoaded) }
                    if unconfirmed > 0 {
                        Text("\(unconfirmed) more not confirmed yet. See Bookings.").font(.caption).foregroundStyle(.brandPink)
                    }
                    ForEach(today) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(item.clientName ?? item.title, value: item.startTime.formatted(date: .omitted, time: .shortened))
                            Text(item.services).font(.caption).foregroundStyle(.brandMuted)
                            if let status = statuses[item.uid] {
                                flags(status).font(.caption)
                                // The next client's buttons are on their card.
                                if item.uid != next?.uid {
                                    consentButton(item, status)
                                    punchRow(item, status)
                                    paidRow(item, status)
                                }
                            }
                            Button("Book next visit", systemImage: "calendar.badge.plus") { bookingNext = item }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.brandBg.ignoresSafeArea())
            .navigationTitle("Today")
            .toolbar { Button("Settings", systemImage: "gearshape", action: openSettings) }
            .refreshable {
                // Its own task, because redrawing the list cancels the pull-to-refresh one.
                await Task {
                    await refresh()
                    await load()
                }.value
            }
            .task(id: today.map(\.uid)) { await load() }
            .reloadOnReturn { await load() }
            .alert(
                "Give the reward?",
                isPresented: Binding(get: { rewarding != nil }, set: { if !$0 { rewarding = nil } }),
                presenting: rewarding
            ) { item in
                Button("Give reward") { Task { await punch(item, "reward") } }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text("\(item.clientName ?? "This client") starts a new card. This can't be undone.")
            }
            .alert("Punch not saved", isPresented: Binding(get: { !punchProblem.isEmpty }, set: { if !$0 { punchProblem = "" } })) {
                Button("OK") {}
            } message: {
                Text(punchProblem)
            }
            .fullScreenCover(item: $signing) { request in
                ConsentSigningView(request: request, api: api) { _, _ in Task { await load() } }
            }
            .sheet(item: $bookingNext) { item in
                NewBookingSheet(api: api, day: Date(), after: item) { _, _ in await refresh() }
            }
            .sheet(item: $paying) { item in
                PaidSheet(booking: item, clientID: statuses[item.uid]?.clientId, priceCents: statuses[item.uid]?.priceCents, api: api) { await load() }
            }
        }
    }

    @ViewBuilder private func flags(_ status: DayStatus) -> some View {
        if status.hasCard && status.consentSigned {
            Text("Card and consent on file").foregroundStyle(.brandMuted)
        } else {
            VStack(alignment: .leading) {
                if !status.hasCard { Text("No card saved") }
                if status.clientId == nil { Text("No client file") }
                else if !status.consentSigned { Text("Consent form not signed") }
            }
            .foregroundStyle(.brandPink)
        }
    }

    // Opens the forms this booking still needs. It stays until they're signed, even after the appointment starts.
    @ViewBuilder private func consentButton(_ item: BookingItem, _ status: DayStatus) -> some View {
        if let id = status.clientId, let forms = status.needsForms, !forms.isEmpty {
            // Bordered, so tapping elsewhere in the row doesn't press it.
            Button("Sign consent form", systemImage: "signature") { signing = ConsentRequest(id: id, forms: forms) }
                .buttonStyle(.bordered)
        }
    }

    // Opens their payment. Once it's marked, the button shows what they paid.
    private func paidRow(_ item: BookingItem, _ status: DayStatus) -> some View {
        let paid = status.paid ?? []
        let total = paid.reduce(0) { $0 + $1.cents - $1.refundedCents }
        return Button(paid.isEmpty ? "Mark paid" : "Paid \(money(total))", systemImage: paid.isEmpty ? "dollarsign.circle" : "checkmark.circle.fill") { paying = item }
            .buttonStyle(.bordered)
    }

    // One punch for each appointment. A full card gives its reward first.
    @ViewBuilder private func punchRow(_ item: BookingItem, _ status: DayStatus) -> some View {
        if let punches = status.punches {
            HStack {
                PunchDots(count: punches.count, visits: punches.visits)
                Spacer()
                if punches.full && !punches.done {
                    Button("Give reward") { rewarding = item }
                } else if !punches.done {
                    Button("Add punch") { Task { await punch(item, "add") } }
                } else {
                    Text("Punched").font(.caption).foregroundStyle(.brandMuted)
                }
            }
            .buttonStyle(.bordered)
            .lineLimit(1)
            .disabled(punching)
        }
    }

    private func punch(_ item: BookingItem, _ action: String) async {
        guard !punching, let id = statuses[item.uid]?.clientId else { return }
        punching = true
        defer { punching = false }
        let result = await api("/admin/clients/\(id)/punches", "POST", ["action": action, "uid": item.uid])
        if result.status != 200 {
            punchProblem = result.status == 0 ? "No answer. Pull down to refresh and check before you try again." : problemText(result.body)
        }
        await load()
    }

    private func line(_ label: String, _ value: String) -> some View {
        LabeledContent(label, value: value.isEmpty ? "None noted" : value)
    }

    private func load() async {
        let list: [[String: String]] = today.map {
            ["uid": $0.uid, "name": $0.clientName ?? "", "email": $0.email ?? "", "title": $0.title]
        }
        // Only ever replace what's on screen with a real answer, never with a blank one.
        if !list.isEmpty {
            let day = await api("/admin/day", "POST", ["bookings": list])
            if let reply = try? JSONDecoder().decode(DayReply.self, from: Data(day.body.utf8)) {
                for status in reply.results { statuses[status.uid] = status }
                dayFailed = false
            } else if !Task.isCancelled {
                dayFailed = true
            }
        }
        if let next, let id = statuses[next.uid]?.clientId {
            let reply = await api("/admin/clients/\(id)", "GET", nil)
            if let client = try? JSONDecoder().decode(Client.self, from: Data(reply.body.utf8)) {
                notes = client
                notesFailed = false
            } else if !Task.isCancelled {
                notesFailed = true
            }
        }
        let start = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        let result = await api("/admin/money?since=\(start)", "GET", nil)
        if let summary = try? JSONDecoder().decode(MoneySummary.self, from: Data(result.body.utf8)) {
            earned = summary.stripeCents + summary.income.reduce(0) { $0 + $1.cents }
            earnedFailed = false
        } else if !Task.isCancelled {
            earnedFailed = true
        }
    }
}

private struct SiteConfig: Decodable {
    struct Service: Decodable { let name: String; let price: Double? }
    struct Added: Decodable { let category: String; let label: String; let price: Double; let slug: String?; let minutes: Int? }
    let services: [Service]
    let prices: [String: Double]
    let hidden: [String]
    var closed: Bool? // every service is off
    var giftCards: Bool? // nil means they're for sale
    var added: [Added]
    var hours: String
    var announcement: String
    var announcementTitle: String?
}

private struct WebsiteEditor: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var site: SiteConfig?
    @State private var prices: [String: String] = [:]
    @State private var opened: [String: Any]?
    @State private var hidden: Set<String> = []
    @State private var category = "lashes"
    @State private var name = ""
    @State private var price = ""
    @State private var minutes = 60
    @State private var result = ""
    @State private var publishCount = 0

    var body: some View {
        Form {
            if let current = site {
                Section("Announcement") {
                    TextField("Heading (Announcement if empty)", text: Binding(get: { site?.announcementTitle ?? "" }, set: { site?.announcementTitle = $0 }))
                        .submitLabel(.done)
                    TextField("Message, leave empty for none", text: Binding(get: { site?.announcement ?? "" }, set: { site?.announcement = $0 }), axis: .vertical)
                }
                Section("Hours shown on the site") {
                    TextField("Leave empty to keep current", text: Binding(get: { site?.hours ?? "" }, set: { site?.hours = $0 }))
                }
                Section {
                    Toggle("All services", isOn: Binding(get: { site?.closed != true }, set: { site?.closed = !$0 }))
                } header: {
                    Text("Online booking")
                } footer: {
                    Text(current.closed == true
                        ? "Off hides every service on your website after you publish. Your switches below are saved for when you turn it back on."
                        : "Turn this off to hide every service at once.")
                }
                Section {
                    Toggle("Sell gift cards", isOn: Binding(get: { site?.giftCards != false }, set: { site?.giftCards = $0 }))
                } footer: {
                    Text("Shows gift cards on your website. Ones already sold still work when this is off.")
                }
                Section("Prices (switch off to hide)") {
                    ForEach(current.services, id: \.name) { service in
                        HStack(spacing: 20) {
                            Toggle(service.name, isOn: Binding(
                                get: { !hidden.contains(service.name) },
                                set: { if $0 { hidden.remove(service.name) } else { hidden.insert(service.name) } }
                            ))
                            .disabled(current.closed == true)
                            if service.price != nil {
                                TextField("$", text: Binding(get: { prices[service.name] ?? "" }, set: { prices[service.name] = $0 }))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 60)
                            } else {
                                // Same width as a price, so every switch lines up.
                                Color.clear.frame(width: 60, height: 1)
                            }
                        }
                    }
                }
                Section("Added services (swipe to remove)") {
                    ForEach(current.added, id: \.label) { Text("\($0.label), $\($0.price.formatted())") }
                        .onDelete { site?.added.remove(atOffsets: $0) }
                    Picker("Category", selection: $category) {
                        Text("Lashes").tag("lashes")
                        Text("Brows").tag("brows")
                        Text("Facials").tag("facials")
                    }
                    TextField("Service name", text: $name)
                    TextField("Price", text: $price).keyboardType(.decimalPad)
                    Stepper("Takes \(lengthText(minutes))", value: $minutes, in: 5...480, step: 5)
                    Button("Add to list") {
                        site?.added.append(.init(category: category, label: name, price: dollars(price) ?? 0, slug: nil, minutes: minutes))
                        name = ""
                        price = ""
                        minutes = 60
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || dollars(price) == nil)
                }
                HStack {
                    Button("Publish") {
                        dismissKeyboard()
                        Task { await publish() }
                    }
                    Spacer()
                    if !result.isEmpty {
                        Text(result).foregroundStyle(.brandMuted).transition(.opacity)
                    }
                }
            } else {
                Text(result.isEmpty ? "Loading..." : result)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
        .navigationTitle("Website")
        .onReceive(NotificationCenter.default.publisher(for: .servicesChanged)) { note in
            if let closed = note.userInfo?["closed"] as? Bool { site?.closed = closed }
            if let names = note.userInfo?["hidden"] as? [String] { hidden = Set(names) }
        }
        .task { if site == nil { await load() } }
    }

    private func load() async {
        let reply = await api("/admin/site", "GET", nil)
        guard reply.status == 200,
              let loaded = try? JSONDecoder().decode(SiteConfig.self, from: Data(reply.body.utf8)) else {
            result = "Couldn't load. Go back and check the message in Settings."
            return
        }
        site = loaded
        hidden = Set(loaded.hidden)
        for service in loaded.services {
            if let value = loaded.prices[service.name] ?? service.price {
                prices[service.name] = value.formatted(.number.grouping(.never))
            }
        }
        opened = settings(loaded)
    }

    // Everything on this screen, the way the website saves it
    private func settings(_ site: SiteConfig) -> [String: Any] {
        var changed: [String: Double] = [:]
        for service in site.services {
            if let value = dollars(prices[service.name] ?? ""), value != service.price {
                changed[service.name] = value
            }
        }
        return [
            "prices": changed,
            "hidden": Array(hidden),
            "closed": site.closed == true,
            "giftCards": site.giftCards != false,
            "added": site.added.map { ["category": $0.category, "label": $0.label, "price": $0.price, "minutes": $0.minutes ?? 60] as [String: Any] },
            "hours": site.hours,
            "announcement": site.announcement,
            "announcementTitle": site.announcementTitle ?? ""
        ]
    }

    private func publish() async {
        guard let site else { return }
        // An empty price would quietly go back to the old one.
        if let blank = site.services.first(where: { $0.price != nil && (dollars(prices[$0.name] ?? "") ?? 0) <= 0 }) {
            withAnimation { result = "Add a price for \(blank.name)." }
            return
        }
        var body = settings(site)
        let sent = body
        // What was here when this opened, so changes from your other device stay.
        if let opened { body["base"] = opened }
        let reply = await api("/admin/site", "PUT", body)
        publishCount += 1
        let thisPublish = publishCount
        guard reply.status == 200 else {
            // Stays up, so a failed publish is never missed.
            withAnimation { result = "Not published. Check Settings." }
            return
        }
        opened = sent
        withAnimation { result = "Published" }
        try? await Task.sleep(for: .seconds(3))
        if thisPublish == publishCount {
            withAnimation(.easeOut(duration: 0.6)) { result = "" }
        }
    }
}

private struct AddressSettings: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var address = ""
    @State private var loaded = false
    @State private var note = ""
    @State private var link = ""
    @State private var confirmLink = false

    var body: some View {
        Form {
            Section {
                TextField("Street, city, state, ZIP", text: $address, axis: .vertical)
                    .textContentType(.fullStreetAddress)
                Button("Save address") { Task { await save() } }.disabled(!loaded)
                if !note.isEmpty { Text(note).foregroundStyle(.brandMuted) }
            } header: {
                Text("Your address")
            } footer: {
                Text("Only clients with a confirmed booking see this. It shows on your website after they save a card, and in the text.")
            }
            Section {
                Button("Create shortcut link") { confirmLink = true }
                    .confirmationDialog("Create a new link? An earlier one will stop working.", isPresented: $confirmLink, titleVisibility: .visible) {
                        Button("Create link") { Task { await createLink() } }
                        Button("Cancel", role: .cancel) {}
                    }
                if !link.isEmpty {
                    Button("Copy link") {
                        UIPasteboard.general.string = link
                        note = ""
                        copied = true
                    }
                    if copied { Text("Copied. Paste it into your shortcut.").foregroundStyle(.brandMuted) }
                }
            } header: {
                Text("iPhone shortcut")
            } footer: {
                Text("Gives your shortcut the clients who still need the address, once each. Keep it private: it includes names and phone numbers.")
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Address and texts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @State private var copied = false

    private func load() async {
        guard !loaded else { return }
        struct Reply: Decodable { let address: String }
        let result = await api("/admin/address", "GET", nil)
        if let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            address = reply.address
            loaded = true
        } else if !Task.isCancelled {
            note = "Not loading. Details are in Settings."
        }
    }

    private func save() async {
        dismissKeyboard()
        let result = await api("/admin/address", "PUT", ["address": address])
        note = result.status == 200 ? "Saved" : "Not saved. Check Settings."
    }

    private func createLink() async {
        struct Reply: Decodable { let link: String }
        let result = await api("/admin/shortcut-link", "POST", [:])
        copied = false
        if let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            link = reply.link
        } else {
            note = "Couldn't create the link. Check Settings."
        }
    }
}

private struct MoneySummary: Decodable {
    struct Payout: Decodable, Identifiable { let id: String; let cents: Int; let status: String; let date: Double }
    struct Payment: Decodable, Identifiable { let id: String; let cents: Int; let refundedCents: Int; let date: Double; let label: String; let giftLeftCents: Int? }
    struct Income: Decodable, Identifiable { let id: String; let cents: Int; let method: String; let note: String; let date: Double }
    let availableCents: Int
    let pendingCents: Int
    let stripeCents: Int
    let incomplete: Bool
    let payouts: [Payout]
    let payments: [Payment]
    var income: [Income]
}

// The 50% fee in dollars, or empty when the price isn't known.
private func money(_ cents: Int) -> String {
    (Double(cents) / 100).formatted(.currency(code: "USD"))
}

private func shortDate(_ seconds: Double) -> String {
    Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .omitted)
}

private struct MoneyTab: View {
    let receipts: [ReceiptLogEntry]
    let receiptsLoaded: Bool
    let receiptsFailed: Bool
    let refreshReceipts: @MainActor () async -> Void
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var summary: MoneySummary?
    @State private var message = ""
    @State private var busy = false
    @State private var amount = ""
    @State private var method = "Cash"
    @State private var note = ""
    @State private var refunding: MoneySummary.Payment?
    @State private var refundAmount = ""
    @State private var result = "" // shown as an alert after a refund or a problem

    private var expenseCents: Int {
        receipts
            .filter { Calendar.current.isDate($0.timestamp, equalTo: Date(), toGranularity: .year) }
            .compactMap { Double($0.total.replacingOccurrences(of: ",", with: "")) }
            .reduce(0) { $0 + Int(($1 * 100).rounded()) }
    }

    var body: some View {
        NavigationStack {
            ColumnLists {
                Section {
                    OpenAppButton("Open dashboard", icon: "chart.bar", appName: "Stripe Dashboard", appID: "com.stripe.dashboard")
                    NavigationLink {
                        GiftCardsView(api: api)
                    } label: {
                        Label("Gift cards", systemImage: "giftcard")
                    }
                }
                if !message.isEmpty {
                    Text(summary == nil ? "Money isn't loading. Details are in Settings." : "Couldn't refresh, so this may be out of date.")
                        .foregroundStyle(.brandPink)
                }
                if let s = summary {
                    let other = s.income.reduce(0) { $0 + $1.cents }
                    Section("This year") {
                        LabeledContent("Stripe, after refunds", value: money(s.stripeCents))
                        LabeledContent("Cash and payment apps", value: money(other))
                        LabeledContent("Expenses (receipts)", value: receiptsLoaded ? money(expenseCents) : "Not loaded")
                        LabeledContent("Left, before fees and taxes", value: receiptsLoaded ? money(s.stripeCents + other - expenseCents) : "Not loaded")
                        if !receiptsLoaded && receiptsFailed {
                            Text("Your receipts didn't load. Pull down to try again.").foregroundStyle(.brandPink)
                        } else if receiptsFailed {
                            Text("Your receipts couldn't refresh, so expenses may be out of date.").foregroundStyle(.brandPink)
                        }
                        if s.incomplete { Text("Stripe total is partial: too many payments to load.") }
                    }
                    Section("Stripe balance") {
                        LabeledContent("Available", value: money(s.availableCents))
                        LabeledContent("On the way", value: money(s.pendingCents))
                        ForEach(s.payouts) { p in
                            LabeledContent("Payout \(shortDate(p.date)), \(p.status.replacingOccurrences(of: "_", with: " "))", value: money(p.cents))
                        }
                    }
                }
            } right: {
                Section {
                    TextField("Amount (USD)", text: $amount).keyboardType(.decimalPad)
                    Picker("Paid by", selection: $method) {
                        ForEach(["Cash", "Zelle", "Cash App", "Apple Pay", "Other"], id: \.self) { Text($0) }
                    }
                    TextField("Note (optional)", text: $note)
                    Button("Save payment") { Task { await addIncome() } }
                        .disabled(busy || (dollars(amount) ?? 0) <= 0)
                } header: {
                    Text("Log a payment")
                } footer: {
                    Text("For money that isn't from a booking. Card payments taken through Stripe are already counted, and so is anything you marked paid on a booking.")
                }
                if let s = summary {
                    Section("Logged payments (swipe to delete)") {
                        ForEach(s.income) { i in
                            LabeledContent("\(i.method) \(shortDate(i.date)) \(i.note)", value: money(i.cents))
                                .swipeActions {
                                    Button("Delete", role: .destructive) { Task { await removeIncome(i.id) } }
                                }
                        }
                    }
                    Section("Recent Stripe payments (tap to refund)") {
                        ForEach(s.payments) { p in
                            Button {
                                // A gift card starts at what's left on it, because the rest was already used.
                                refundAmount = String(format: "%.2f", Double(min(p.cents - p.refundedCents, p.giftLeftCents ?? .max)) / 100)
                                refunding = p
                            } label: {
                                LabeledContent("\(p.label), \(shortDate(p.date))") {
                                    Text(p.refundedCents > 0 ? "\(money(p.cents)), refunded \(money(p.refundedCents))" : money(p.cents))
                                }
                            }
                            .foregroundStyle(.brandText)
                            .disabled(p.refundedCents >= p.cents || busy)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.brandBg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Money")
            .toolbar {
                Button("Stripe website", systemImage: "globe") {
                    if let url = URL(string: "https://dashboard.stripe.com/") { UIApplication.shared.open(url) }
                }
            }
            .refreshable {
                // Its own task, because redrawing the list cancels the pull-to-refresh one.
                await Task {
                    await refreshReceipts()
                    await load()
                }.value
            }
            .task { await load() }
            .reloadOnReturn { await load() }
            .alert("Refund payment?", isPresented: Binding(get: { refunding != nil }, set: { if !$0 { refunding = nil } }), presenting: refunding) { p in
                TextField("Amount", text: $refundAmount).keyboardType(.decimalPad)
                Button("Refund", role: .destructive) { Task { await refund(p) } }
                Button("Cancel", role: .cancel) {}
            } message: { p in
                if let left = p.giftLeftCents, left < p.cents - p.refundedCents {
                    Text("\(p.label). Only \(money(left)) is left on it, and the rest was already used. Refunds can't be undone.")
                } else {
                    Text("\(p.label). Refunds can't be undone.")
                }
            }
            .alert("Money", isPresented: Binding(get: { !result.isEmpty }, set: { if !$0 { result = "" } })) {
                Button("OK") {}
            } message: {
                Text(result)
            }
        }
    }

    private func load() async {
        let start = Calendar.current.dateInterval(of: .year, for: Date())?.start ?? Date()
        let result = await api("/admin/money?since=\(Int(start.timeIntervalSince1970))", "GET", nil)
        if result.status == 200,
           let decoded = try? JSONDecoder().decode(MoneySummary.self, from: Data(result.body.utf8)) {
            summary = decoded
            message = ""
        } else {
            if !Task.isCancelled { message = "Couldn't load money" }
        }
    }

    // What went wrong, in words. No answer means it may or may not have gone through.
    private func explain(_ reply: (status: Int, body: String), _ failed: String) -> String {
        reply.status == 0 || reply.status >= 500
            ? "There was no clear answer, so it may or may not have gone through. Pull down to refresh and check before you try again."
            : "\(failed) \(problemText(reply.body))"
    }

    private func addIncome() async {
        guard let paid = dollars(amount), paid > 0 else { return }
        busy = true
        defer { busy = false }
        let reply = await api("/admin/income", "POST", ["amountCents": Int((paid * 100).rounded()), "method": method, "note": note])
        guard reply.status == 201 else { result = explain(reply, "The payment wasn't saved."); return }
        amount = ""
        note = ""
        struct Saved: Decodable { let entry: MoneySummary.Income }
        if let saved = try? JSONDecoder().decode(Saved.self, from: Data(reply.body.utf8)) {
            summary?.income.insert(saved.entry, at: 0)
        }
    }

    private func removeIncome(_ id: String) async {
        let reply = await api("/admin/income/\(id)", "DELETE", nil)
        if reply.status == 200 {
            summary?.income.removeAll { $0.id == id }
        } else {
            result = explain(reply, "The payment wasn't deleted.")
        }
    }

    private func refund(_ p: MoneySummary.Payment) async {
        // The alert closes first, or the next one wouldn't show.
        defer { busy = false }
        busy = true
        try? await Task.sleep(for: .seconds(0.4))
        guard let back = dollars(refundAmount), back > 0 else {
            result = "Type the refund as a number, like 40. Nothing was refunded."
            return
        }
        let cents = Int((back * 100).rounded())
        guard cents <= p.cents - p.refundedCents else {
            result = "The most you can refund is \(money(p.cents - p.refundedCents)). Nothing was refunded."
            return
        }
        let reply = await api("/admin/refunds", "POST", ["chargeId": p.id, "amountCents": cents, "refundedCents": p.refundedCents])
        if reply.status == 200 {
            await load()
            result = "Refunded \(money(cents)) to \(p.label)."
        } else {
            result = explain(reply, "Nothing was refunded.")
        }
    }
}

// A gift card sold on your website
private struct GiftCard: Decodable, Identifiable, Equatable {
    struct Use: Decodable, Identifiable, Equatable { let id: String; let cents: Int; let at: String }
    let code: String
    let cents: Int
    let leftCents: Int
    let refundedCents: Int
    let to: String
    let toEmail: String
    let from: String
    let buyerEmail: String
    let note: String
    let createdAt: String
    let sentAt: String? // nil when the email hasn't gone out
    let off: Bool
    let usable: Bool
    let uses: [Use]

    var id: String { code }
    var active: Bool { usable && !off && leftCents > 0 }

    func matches(_ search: String) -> Bool {
        let plain = { (text: String) in text.uppercased().filter { $0.isLetter || $0.isNumber } }
        let wanted = plain(search)
        return wanted.isEmpty || [code, to, from, toEmail, buyerEmail].contains { plain($0).contains(wanted) }
    }
}

private struct GiftCardsView: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var gifts: [GiftCard]?
    @State private var failed = false
    @State private var search = ""

    private func row(_ gift: GiftCard) -> some View {
        NavigationLink {
            GiftCardDetail(gift: gift, api: api) { changed in
                if let index = gifts?.firstIndex(where: { $0.id == changed.id }) { gifts?[index] = changed }
            } onDelete: {
                gifts?.removeAll { $0.id == gift.id }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("For \(gift.to)").fontWeight(.semibold)
                    Spacer()
                    Text(money(gift.leftCents))
                }
                Text("\(gift.code)\(gift.off ? ", turned off" : "")").font(.subheadline).foregroundStyle(.brandMuted)
                if gift.sentAt == nil { Text("Not emailed yet").font(.subheadline).foregroundStyle(.brandPink) }
            }
        }
    }

    var body: some View {
        List {
            if failed {
                Text(gifts == nil ? "Gift cards didn't load. Pull down to try again." : "Couldn't refresh, so this may be out of date.")
                    .foregroundStyle(.brandPink)
            }
            if let gifts {
                let found = gifts.filter { $0.matches(search) }
                let active = found.filter(\.active), done = found.filter { !$0.active }
                if gifts.isEmpty {
                    Text("No gift cards yet. When someone buys one on your website, it shows here.").foregroundStyle(.brandMuted)
                } else if found.isEmpty {
                    Text("No gift card matches that.").foregroundStyle(.brandMuted)
                }
                if !active.isEmpty {
                    Section {
                        ForEach(active) { row($0) }
                    } header: {
                        Text("Money left: \(money(active.reduce(0) { $0 + $1.leftCents }))")
                    } footer: {
                        Text("This is money you've been paid for services you still owe.")
                    }
                }
                if !done.isEmpty { Section("Used up or turned off") { ForEach(done) { row($0) } } }
            } else if !failed {
                Text("Loading gift cards...").foregroundStyle(.brandMuted)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.brandBg.ignoresSafeArea())
        .searchable(text: $search, prompt: "Code, name or email")
        .autocorrectionDisabled()
        .navigationTitle("Gift cards")
        .refreshable { await Task { await load() }.value }
        .task { await load() }
        .reloadOnReturn { await load() }
    }

    private func load() async {
        struct Reply: Decodable { let gifts: [GiftCard] }
        let result = await api("/admin/gifts", "GET", nil)
        if result.status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) {
            gifts = reply.gifts
            failed = false
        } else if !Task.isCancelled {
            failed = true
        }
    }
}

private struct GiftCardDetail: View {
    @State var gift: GiftCard
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let onChange: (GiftCard) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var amount = ""
    @State private var useID = UUID().uuidString // the same until it's saved, so trying again can't take it twice
    @State private var email = ""
    @State private var busy = false
    @State private var message = ""
    @State private var confirmOff = false
    @State private var undoing: GiftCard.Use?

    private func day(_ text: String) -> String {
        serverDate(text)?.formatted(date: .abbreviated, time: .omitted) ?? ""
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Left", value: money(gift.leftCents)).font(.title3.weight(.semibold))
                LabeledContent("Code") { Text(gift.code).textSelection(.enabled) }
                LabeledContent("Bought for", value: money(gift.cents))
                if gift.refundedCents > 0 { LabeledContent("Refunded", value: money(gift.refundedCents)) }
                LabeledContent("For", value: gift.to)
                LabeledContent("From", value: gift.from)
                LabeledContent("Bought", value: day(gift.createdAt))
                if !gift.note.isEmpty { Text("\"\(gift.note)\"").foregroundStyle(.brandMuted) }
            }
            if gift.active {
                Section {
                    TextField("Amount (USD)", text: $amount).keyboardType(.decimalPad)
                    Button("Take off gift card") { Task { await use() } }
                        .disabled(busy || (dollars(amount) ?? 0) <= 0)
                } header: {
                    Text("Use it")
                } footer: {
                    Text("Don't log this part as a payment. It was counted when the gift card was bought.")
                }
            }
            if !gift.uses.isEmpty {
                Section("Used (tap to undo)") {
                    ForEach(gift.uses.reversed()) { use in
                        Button { undoing = use } label: { LabeledContent(day(use.at), value: money(use.cents)) }
                            .foregroundStyle(.brandText)
                            .disabled(busy)
                    }
                }
            }
            Section {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Send the gift card email again") { Task { await send() } }.disabled(busy || email.isEmpty)
            } footer: {
                Text(gift.sentAt == nil ? "The email hasn't gone out yet." : "Fix the address here if it was typed wrong.")
            }
            Section {
                Button(gift.off ? "Turn back on" : "Turn off", role: gift.off ? nil : .destructive) {
                    if gift.off { Task { await change("off", ["off": false]) } } else { confirmOff = true }
                }
                .disabled(busy)
            } footer: {
                Text("Turning it off stops it from being used. It doesn't refund it. Refund it from Money, and the gift card loses that amount.")
            }
            if gift.leftCents == 0 {
                Section {
                    Button("Delete gift card", role: .destructive) { confirmDelete = true }.disabled(busy)
                } footer: {
                    Text("The payment stays in Stripe, but the list of when it was used is deleted for good.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.brandBg.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Gift card")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if email.isEmpty { email = gift.toEmail } }
        .task { await refresh() } // also picks up refunds made on Stripe's website
        .confirmationDialog("Delete this gift card? This can't be undone.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Turn off this gift card?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) { Task { await change("off", ["off": true]) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Put \(money(undoing?.cents ?? 0)) back on the gift card?",
            isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }),
            titleVisibility: .visible,
            presenting: undoing
        ) { use in
            Button("Put it back") { Task { await change("undo", ["id": use.id]) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Gift card", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("OK") {}
        } message: {
            Text(message)
        }
    }

    @discardableResult
    private func change(_ action: String, _ body: [String: Any]) async -> Bool {
        busy = true
        defer { busy = false }
        let result = await api("/admin/gifts/\(gift.code)/\(action)", "POST", body)
        if result.status == 200, let changed = try? JSONDecoder().decode(GiftCard.self, from: Data(result.body.utf8)) {
            gift = changed
            onChange(changed)
            return true
        }
        // Lets a question close first, or this message wouldn't show.
        try? await Task.sleep(for: .seconds(0.4))
        message = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
        return false
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        let result = await api("/admin/gifts/\(gift.code)", "DELETE", nil)
        if result.status == 200 {
            onDelete()
            dismiss()
            return
        }
        try? await Task.sleep(for: .seconds(0.4))
        message = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
    }

    private func use() async {
        dismissKeyboard()
        guard let value = dollars(amount), value > 0, value < 10_000 else { return }
        let cents = Int((value * 100).rounded())
        if !(await change("use", ["id": useID, "cents": cents])) {
            // No clear answer can still mean it worked, so look before they try again.
            await refresh()
            guard let done = gift.uses.first(where: { $0.id == useID }) else { return }
            took(done.cents)
            return
        }
        took(cents)
    }

    private func took(_ cents: Int) {
        useID = UUID().uuidString
        amount = ""
        message = "Took off \(money(cents)). There's \(money(gift.leftCents)) left."
    }

    private func refresh() async {
        let result = await api("/admin/gifts/\(gift.code)", "GET", nil)
        guard result.status == 200, let fresh = try? JSONDecoder().decode(GiftCard.self, from: Data(result.body.utf8)) else { return }
        gift = fresh
        onChange(fresh)
    }

    private func send() async {
        dismissKeyboard()
        if await change("send", ["email": email]) { message = "Sent to \(gift.toEmail)." }
    }
}

private struct WaitlistReply: Decodable {
    let waitlist: [Waiting]
}

// Someone who joined the waitlist on your website
private struct Waiting: Decodable, Identifiable {
    let id: String
    let name: String
    let phone: String
    let services: [String]
    let days: [String]
    let times: [String]
    let note: String?
    let joinedAt: String
    let link: String
    let openings: [String]? // nil when the open times couldn't be loaded
    var textedAt: String?
    var textedFor: String?

    var openTimes: [Date] { (openings ?? []).compactMap(serverDate) }

    var when: String {
        let time = times.count > 1 ? "any time" : times.first == "morning" ? "before noon" : "noon or later"
        return "\(days.formatted(.list(type: .and, width: .narrow))), \(time)"
    }
}

private func serverDate(_ text: String) -> Date? {
    try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
}

// Always the time at your business, even if your phone is somewhere else.
private func tacomaTime(_ date: Date) -> String {
    var style = Date.FormatStyle(locale: Locale(identifier: "en_US")).weekday(.wide).month(.wide).day().hour().minute()
    style.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    return date.formatted(style)
}

private struct WaitlistSection: View {
    @Binding var waitlist: [Waiting]?
    let failed: Bool
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var removing: Waiting?
    @State private var problem = ""

    // Who was already texted about a time, so two people aren't offered the same one by mistake.
    private func offered(_ time: Date, besides person: Waiting) -> String {
        let names = (waitlist ?? []).filter { $0.id != person.id && $0.textedFor.flatMap(serverDate) == time }.map(\.name)
        return names.isEmpty ? "" : " (texted \(names.joined(separator: ", ")))"
    }

    private func text(_ person: Waiting, about time: Date) async {
        let first = person.name.split(separator: " ").first.map(String.init) ?? "there"
        struct Reply: Decodable { let message: String }
        let sent = time.ISO8601Format(.init(includingFractionalSeconds: true))
        let short = await api("/admin/waitlist/\(person.id)/link", "POST", ["time": sent])
        // Your website writes the text. If it doesn't answer, this one has a longer link to the same place.
        let message = (try? JSONDecoder().decode(Reply.self, from: Data(short.body.utf8)))?.message
            ?? "Hi \(first)! It's Esthetics By Kel. A spot opened \(tacomaTime(time)) for your \(person.services.formatted(.list(type: .and))). It's first come, first served. Don't need a spot anymore? Just let me know. Want it? Book here: \(person.link)&t=\(Int(time.timeIntervalSince1970))"
        guard await openMessages(phone: person.phone, message: message) else {
            problem = "Couldn't open Messages."
            return
        }
        let result = await api("/admin/waitlist/\(person.id)", "PATCH", ["textedFor": sent])
        guard result.status == 200 else {
            problem = "The text opened, but the app couldn't save that you texted \(person.name)."
            return
        }
        if let index = waitlist?.firstIndex(where: { $0.id == person.id }) {
            waitlist?[index].textedFor = sent
            waitlist?[index].textedAt = Date().ISO8601Format(.init(includingFractionalSeconds: true))
        }
    }

    private func remove(_ person: Waiting) async {
        let result = await api("/admin/waitlist/\(person.id)", "DELETE", nil)
        if result.status == 200 {
            waitlist?.removeAll { $0.id == person.id }
        } else {
            // Lets the question close first, or this message wouldn't show.
            try? await Task.sleep(for: .seconds(0.4))
            problem = "\(person.name) wasn't removed. Check your connection and try again."
        }
    }

    private func row(_ person: Waiting) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(person.name).fontWeight(.semibold).foregroundStyle(.brandText)
                Spacer()
                Button("Remove \(person.name)", systemImage: "xmark.circle.fill") { removing = person }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.brandMuted)
            }
            Text(person.services.formatted(.list(type: .and)))
            Text(person.when)
            if let note = person.note, !note.isEmpty { Text("They said: \(note)") }
            if let joined = serverDate(person.joinedAt) {
                Text("Waiting since \(joined.formatted(.dateTime.month().day()))")
            }
            if let at = person.textedAt.flatMap(serverDate), let about = person.textedFor.flatMap(serverDate) {
                Text("Texted \(at.formatted(.dateTime.month().day())) about \(tacomaTime(about))").foregroundStyle(.brandPink)
            }
            if person.openings == nil {
                Text("Open times didn't load. Pull down to try again.").foregroundStyle(.brandPink)
            } else if let next = person.openTimes.first {
                Text("Next opening that fits: \(tacomaTime(next))").foregroundStyle(.brandText)
                Menu {
                    ForEach(person.openTimes.prefix(20), id: \.self) { time in
                        Button(tacomaTime(time) + offered(time, besides: person)) { Task { await text(person, about: time) } }
                    }
                } label: {
                    Label("Text about an opening", systemImage: "message")
                }
                .buttonStyle(.bordered)
                .tint(.brandPink)
                .padding(.top, 4)
            } else {
                Text("No openings fit in the next 30 days.")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.brandMuted)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((waitlist ?? []).isEmpty ? "Waitlist" : "Waitlist (\(waitlist?.count ?? 0))")
                .font(.headline)
                .foregroundStyle(.brandText)
            if failed {
                Text(waitlist == nil ? "The waitlist didn't load. Pull down to try again." : "Couldn't refresh, so this may be out of date.")
                    .font(.subheadline).foregroundStyle(.brandPink)
            }
            if let waitlist {
                if waitlist.isEmpty { Text("Nobody's waiting right now.").foregroundStyle(.brandMuted) }
                ForEach(waitlist) { row($0) }
            } else if !failed {
                Text("Loading the waitlist...").foregroundStyle(.brandMuted)
            }
        }
        .confirmationDialog(
            "Take \(removing?.name ?? "them") off the waitlist? This deletes their info and can't be undone.",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { person in
            Button("Remove", role: .destructive) { Task { await remove(person) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Waitlist", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") {}
        } message: {
            Text(problem)
        }
    }
}

// A booking that's over or canceled
private struct PastBooking: Decodable, Identifiable {
    let item: BookingItem
    let kind: String
    let canceledBy: String?
    let paidCents: Int? // nil when payments didn't load

    var id: String { item.uid }

    private enum CodingKeys: String, CodingKey { case kind, canceledBy, paidCents }

    init(from decoder: Decoder) throws {
        item = try BookingItem(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        canceledBy = try c.decodeIfPresent(String.self, forKey: .canceledBy)
        paidCents = try c.decodeIfPresent(Int.self, forKey: .paidCents)
    }

    // "No-show, fee charged, paid $75.00"
    var status: String {
        var parts: [String] = []
        switch kind {
        case "no-show": parts.append("No-show")
        case "unfinished": parts.append("Never confirmed")
        case "canceled":
            switch canceledBy {
            case "client": parts.append("They canceled")
            case "you": parts.append("You canceled")
            case "declined": parts.append("You didn't confirm it")
            default: parts.append("Never confirmed")
            }
        default: break
        }
        if item.feeCharged == true { parts.append("fee charged") }
        if let paidCents, paidCents > 0 {
            parts.append("paid \(money(paidCents))")
        } else if kind == "done", paidCents != nil {
            parts.append("not marked paid")
        }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

// Every booking that's over or canceled: search, filter, fix or delete them.
private struct PastBookingsSheet: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    private struct Reply: Decodable { let bookings: [PastBooking]; let more: String? }

    @Environment(\.dismiss) private var dismiss
    @State private var bookings: [PastBooking]?
    @State private var more: String?
    @State private var search = ""
    @State private var kind = ""
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var deleting: Set<String> = []
    @State private var askDelete = false
    @State private var busy = false
    @State private var problem = ""
    @State private var paying: BookingItem?
    @State private var bookingNext: BookingItem?

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Past bookings")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, service, email or phone")
                .autocorrectionDisabled()
                .toolbar { buttons }
                .task(id: "\(kind)|\(search)") { await searchChanged() }
                .confirmationDialog(deleteQuestion, isPresented: $askDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { Task { await delete() } }
                    Button("Cancel", role: .cancel) {}
                }
        }
        .tint(.brandPink)
        .sheet(item: $paying) { item in
            PaidSheet(booking: item, clientID: nil, priceCents: item.priceCents, api: api) { await load() }
        }
        .sheet(item: $bookingNext) { item in
            NewBookingSheet(api: api, day: Date(), after: item) { _, _ in }
        }
    }

    private var list: some View {
        List(selection: $picked) {
            Section {
                Picker("Show", selection: $kind) {
                    Text("All").tag("")
                    Text("Done").tag("done")
                    Text("No-shows").tag("no-show")
                    Text("Canceled").tag("canceled")
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .selectionDisabled()
                if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink).selectionDisabled() }
            }
            Section { rows } footer: {
                if kind == "canceled" { Text("Canceled ones are deleted by themselves 60 days after the appointment time.") }
            }
        }
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .scrollContentBackground(.hidden)
        .background(Color.brandBg.ignoresSafeArea())
        .scrollDismissesKeyboard(.immediately)
        .disabled(busy)
        .refreshable { await Task { await load() }.value }
    }

    @ViewBuilder private var rows: some View {
        if let bookings {
            if bookings.isEmpty {
                Text(search.isEmpty ? "None yet" : "Nothing found").foregroundStyle(.brandMuted).selectionDisabled()
            }
            ForEach(bookings) { row($0) }
            if more != nil {
                Button("Show older ones") { Task { await loadMore() } }.selectionDisabled()
            }
        } else if problem.isEmpty {
            Text("Loading...").foregroundStyle(.brandMuted).selectionDisabled()
        }
    }

    private func row(_ past: PastBooking) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(past.item.clientName ?? past.item.title).fontWeight(.semibold)
                Text(past.item.startTime.formatted(.dateTime.weekday().month().day().year().hour().minute()))
                    .font(.caption).foregroundStyle(.brandMuted)
                Text(past.item.services).font(.caption).foregroundStyle(.brandMuted)
                if !past.status.isEmpty { Text(past.status).font(.caption).foregroundStyle(.brandPink) }
                if let reason = past.item.cancelReason, !reason.isEmpty, past.canceledBy == "client" {
                    Text("They said: \(reason)").font(.caption).foregroundStyle(.brandMuted)
                }
            }
            Spacer()
            if !selecting { menu(past) }
        }
        .swipeActions {
            if !selecting { Button("Delete") { ask([past.id]) }.tint(.red) }
        }
    }

    private func menu(_ past: PastBooking) -> some View {
        Menu {
            if past.kind == "done" || past.kind == "no-show" {
                Button((past.paidCents ?? 0) > 0 ? "See payment" : "Mark paid") { paying = past.item }
                Button("Book next visit") { bookingNext = past.item }
                Button(past.kind == "no-show" ? "Undo no-show" : "Mark as no-show") { Task { await mark(past) } }
            }
            Button("Delete", role: .destructive) { ask([past.id]) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).padding(.vertical, 8).padding(.leading, 12).contentShape(Rectangle())
        }
    }

    @ToolbarContentBuilder private var buttons: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if selecting {
                Button(allPicked ? "Select none" : "Select all") { picked = allPicked ? [] : Set((bookings ?? []).map(\.id)) }
            } else {
                Button("Close") { dismiss() }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(selecting ? "Done" : "Select") {
                selecting.toggle()
                picked = []
            }
            .disabled(!selecting && (bookings ?? []).isEmpty)
        }
        ToolbarItem(placement: .bottomBar) {
            if selecting {
                Button(picked.isEmpty ? "Delete" : "Delete \(picked.count)", role: .destructive) { ask(picked) }
                    .disabled(picked.isEmpty || busy)
            }
        }
    }

    private var allPicked: Bool {
        guard let bookings, !bookings.isEmpty else { return false }
        return picked.count == bookings.count
    }

    private var deleteQuestion: String {
        let what = deleting.count == 1 ? "this booking" : "these \(deleting.count) bookings"
        return "Delete \(what) for good? Any card saved only for \(deleting.count == 1 ? "it" : "them") is deleted too. Payments and client files stay, and nobody is emailed."
    }

    private func ask(_ ids: Set<String>) {
        deleting = ids
        askDelete = true
    }

    // Waits for you to stop typing.
    private func searchChanged() async {
        if bookings != nil { try? await Task.sleep(for: .seconds(0.35)) }
        guard !Task.isCancelled else { return }
        picked = []
        await load()
    }

    private func fetch(before: String?) async -> Reply? {
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "search", value: search), URLQueryItem(name: "kind", value: kind)]
        if let before { query.queryItems?.append(URLQueryItem(name: "before", value: before)) }
        // A plus sign in an address would turn into a space.
        let text = (query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        let result = await api("/admin/bookings/past?\(text)", "GET", nil)
        guard result.status == 200 else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8))
    }

    private func load() async { _ = await reload() }

    // false when it didn't load
    private func reload() async -> Bool {
        let asked = "\(kind)|\(search)"
        let reply = await fetch(before: nil)
        // The search may have changed while this loaded.
        guard !Task.isCancelled, asked == "\(kind)|\(search)" else { return false }
        guard let reply else {
            problem = "Past bookings didn't load. Pull down to try again."
            return false
        }
        bookings = reply.bookings
        more = reply.more
        picked.formIntersection(reply.bookings.map(\.id))
        problem = ""
        return true
    }

    private func loadMore() async {
        let asked = "\(kind)|\(search)"
        guard let more, !busy else { return }
        busy = true
        defer { busy = false }
        guard let reply = await fetch(before: more) else {
            problem = "The older ones didn't load. Try again."
            return
        }
        guard asked == "\(kind)|\(search)" else { return }
        let shown = Set((bookings ?? []).map(\.id))
        bookings = (bookings ?? []) + reply.bookings.filter { !shown.contains($0.id) }
        self.more = reply.more
        problem = ""
    }

    private func mark(_ past: PastBooking) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let result = await api("/admin/bookings/\(past.id)/absent", "POST", ["absent": past.kind != "no-show"])
        await load()
        if result.status != 200 { problem = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body) }
    }

    private func delete() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let all = Array(deleting)
        var failed = ""
        for start in stride(from: 0, to: all.count, by: 100) {
            let batch = Array(all[start..<min(start + 100, all.count)])
            let result = await api("/admin/bookings/past", "POST", ["uids": batch])
            guard result.status == 200 else {
                failed = result.status == 0 ? "No answer, so some may still be here. Check before you try again." : problemText(result.body)
                break
            }
        }
        if failed.isEmpty {
            selecting = false
            picked = []
        }
        let loaded = await reload()
        if !failed.isEmpty {
            problem = failed
        } else if !loaded {
            bookings?.removeAll { deleting.contains($0.id) }
        }
    }
}

// Online bookings waiting for you to say yes or no. Their time is held until you do.
private struct RequestsSection: View {
    let bookings: [BookingItem]
    let onAction: (String, [String: Any]) -> Void

    @State private var declining: BookingItem?

    private var requests: [BookingItem] {
        bookings.filter { $0.requested == true }.sorted { $0.startTime < $1.startTime }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !requests.isEmpty {
                Text("Waiting for you to confirm").font(.headline).foregroundStyle(.brandText)
            }
            ForEach(requests) { card($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("Decline this booking?", isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } }), presenting: declining) { item in
            Button("Decline", role: .destructive) { onAction("/admin/bookings/\(item.uid)/cancel", [:]) }
            Button("Not now", role: .cancel) {}
        } message: { item in
            Text(note(item))
        }
    }

    private func note(_ item: BookingItem) -> String {
        let name: String = item.clientName ?? "They"
        return name + " will get an email that you can't take it. Nothing is charged, and the time opens up again."
    }

    private func card(_ item: BookingItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.clientName ?? item.title).fontWeight(.semibold).foregroundStyle(.brandText)
            Text(bookingTime(item)).foregroundStyle(.brandText)
            Text(item.services).font(.subheadline).foregroundStyle(.brandMuted)
            answer("Allergies", item.allergies)
            answer("Medications", item.medications)
            HStack(spacing: 10) {
                Button { onAction("/admin/bookings/\(item.uid)/confirm", [:]) } label: {
                    Text("Confirm").fontWeight(.semibold).foregroundStyle(.brandBg).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .brandProminentButton()
                Button { declining = item } label: {
                    Text("Decline").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .brandGlassButton()
            }
            .padding(.top, 4)
        }
        .tint(.brandPink)
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.brandPink, lineWidth: 1))
    }

    @ViewBuilder private func answer(_ label: String, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            Text("\(label): \(text)").font(.subheadline).foregroundStyle(.brandMuted)
        }
    }
}

private struct ScheduleSection: View {
    let bookings: [BookingItem]
    let lateCancels: [BookingItem]?
    @Binding var selectedUID: String
    let onAction: (String, [String: Any]) -> Void
    let loadSlots: (BookingItem, Date) async -> [Date]?
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let refresh: @MainActor () async -> Void

    @State private var adding = false
    @State private var paying: BookingItem?
    @State private var bookingNext: BookingItem?
    @State private var needsEmail: BookingItem?
    @State private var cardEmail = ""
    @State private var cardNote = ""
    @State private var day = Date()
    @State private var showWeek = false
    @State private var moving: BookingItem?
    @State private var cancelling: BookingItem?
    @State private var showTimeOff = false
    @State private var showPast = false
    @State private var timeOff: [BlockedTime] = []
    @State private var textProblem = ""

    private var visible: [BookingItem] {
        let cal = Calendar.current
        return bookings.filter {
            cal.isDate($0.startTime, equalTo: day, toGranularity: showWeek ? .weekOfYear : .day)
        }
    }

    private var visibleLate: [BookingItem] {
        (lateCancels ?? [])
            .filter { Calendar.current.isDate($0.startTime, equalTo: day, toGranularity: showWeek ? .weekOfYear : .day) }
            .sorted { $0.startTime < $1.startTime }
    }

    // A late cancellation can only be picked to charge the fee, so it has no menu.
    private func lateRow(_ item: BookingItem) -> some View {
        Button {
            selectedUID = item.uid
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.clientName ?? item.title).fontWeight(.semibold).foregroundStyle(.brandText)
                Text("\(bookingTime(item)), \(item.services)").font(.caption).foregroundStyle(.brandMuted)
                if let canceled = item.canceledAt {
                    Text("Canceled late: \(canceled.formatted(.dateTime.weekday().month().day().hour().minute()))")
                        .font(.caption).foregroundStyle(.brandPink)
                }
                if let reason = item.cancelReason, !reason.isEmpty {
                    Text("They said: \(reason)").font(.caption).foregroundStyle(.brandMuted)
                }
                if item.feeCharged == true {
                    Text("Fee charged").font(.caption).foregroundStyle(.brandMuted)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(selectedUID == item.uid ? Color.brandSurfaceElevated : Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            if selectedUID == item.uid { RoundedRectangle(cornerRadius: 22).stroke(Color.brandPink, lineWidth: 1) }
        }
    }

    private func path(_ item: BookingItem, _ action: String) -> String {
        "/admin/bookings/\(item.uid)/\(action)"
    }

    // Blocked time that falls in the day or week on screen.
    private var visibleTimeOff: [BlockedTime] {
        guard let range = Calendar.current.dateInterval(of: showWeek ? .weekOfYear : .day, for: day) else { return [] }
        return timeOff.filter { $0.from < range.end && $0.until > range.start }
    }

    // Opens Messages with the text filled in, from your own number. You press send.
    private func textAddress(_ item: BookingItem) async {
        struct Reply: Decodable { let phone: String; let message: String }
        let result = await api(path(item, "text"), "GET", nil)
        guard result.status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) else {
            textProblem = problemText(result.body)
            return
        }
        if !(await openMessages(phone: reply.phone, message: reply.message)) { textProblem = "Couldn't open Messages." }
    }

    // Emails them a link to save a card. They stay booked either way.
    private func sendCardLink(_ item: BookingItem, email: String) async {
        struct Reply: Decodable { let email: String }
        let result = await api(path(item, "ask-card"), "POST", ["email": email.trimmingCharacters(in: .whitespaces)])
        // Lets the email question close first, or this message wouldn't show.
        try? await Task.sleep(for: .seconds(0.4))
        guard result.status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) else {
            cardNote = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
            return
        }
        cardNote = "The link to save a card is on its way to \(reply.email)."
        await refresh()
    }

    private func waitingNote(_ item: BookingItem) -> String {
        item.requested == true ? "Waiting for you to confirm" : "Not confirmed, waiting for a card"
    }

    private func confirmWord(_ item: BookingItem) -> String {
        item.requested == true ? "Confirm" : "Confirm without a card"
    }

    private func cancelWord(_ item: BookingItem) -> String {
        item.requested == true ? "Decline" : "Cancel booking"
    }

    private var cancelTitle: String {
        cancelling?.requested == true ? "Decline this booking?" : "Cancel this booking?"
    }

    private func cancelNote(_ item: BookingItem) -> String {
        let name: String = item.clientName ?? item.title
        if item.requested == true { return "\(name) will get an email that you can't take it. Nothing is charged." }
        return "\(name). If a late fee applies, charge it first."
    }

    private func loadTimeOff() async {
        if let entries = await BlockedTime.load(api) { timeOff = entries }
    }

    private func row(_ item: BookingItem) -> some View {
        HStack {
            Button {
                selectedUID = item.uid
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.clientName ?? item.title).fontWeight(.semibold).foregroundStyle(.brandText)
                    Text(item.startTime.formatted(.dateTime.weekday().month().day().hour().minute()))
                        .font(.caption).foregroundStyle(.brandMuted)
                    Text(item.absent == true ? "\(item.services), no-show" : item.services)
                        .font(.caption).foregroundStyle(.brandMuted)
                    if item.pending == true {
                        Text(waitingNote(item)).font(.caption).foregroundStyle(.brandPink)
                    } else if item.needsCard == true {
                        Text(item.cardAsked == true ? "Confirmed, card not saved yet" : "Confirmed, no card on file").font(.caption).foregroundStyle(.brandMuted)
                    }
                }
                .padding([.leading, .vertical])
                .frame(maxWidth: .infinity, alignment: .leading)
                // Without this, only the letters themselves can be tapped.
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Checked every minute, so the dots go away on their own when the appointment starts.
            TimelineView(.everyMinute) { _ in
                let started = item.startTime <= Date()
                let noShow = item.absent == true && item.email != nil
                if !started || noShow || item.pending != true {
                    Menu {
                        if item.pending != true { Button("Book next visit") { bookingNext = item } }
                        if started && item.pending != true { Button("Mark paid") { paying = item } }
                        if !started {
                            if item.pending == true {
                                Button(confirmWord(item)) { onAction(path(item, "confirm"), [:]) }
                            } else {
                                Button("Text address") { Task { await textAddress(item) } }
                                if item.needsCard == true {
                                    Button(item.cardAsked == true ? "Email card link again" : "Email a link to save a card") {
                                        if (item.email ?? "").isEmpty {
                                            cardEmail = ""
                                            needsEmail = item
                                        } else {
                                            Task { await sendCardLink(item, email: "") }
                                        }
                                    }
                                }
                            }
                            if item.requested != true { Button("Reschedule") { moving = item } }
                        }
                        if noShow {
                            Button("Undo no-show") { onAction(path(item, "absent"), ["email": item.email ?? "", "absent": false]) }
                        }
                        if !started { Button(cancelWord(item), role: .destructive) { cancelling = item } }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                            .padding()
                            .contentShape(Rectangle())
                    }
                }
            }
        }
        .background(selectedUID == item.uid ? Color.brandSurfaceElevated : Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            if selectedUID == item.uid { RoundedRectangle(cornerRadius: 22).stroke(Color.brandPink, lineWidth: 1) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("View", selection: $showWeek) {
                Text("Day").tag(false)
                Text("Week").tag(true)
            }
            .pickerStyle(.segmented)
            DatePicker("Date", selection: $day, displayedComponents: .date)
            Button("Add a booking") { adding = true }
                .brandGlassButton()
            Button("Block time or days off") { showTimeOff = true }
                .brandGlassButton()
            Button("Past bookings") { showPast = true }
                .brandGlassButton()

            ForEach(visibleTimeOff) { entry in
                Label("\(entry.title): \(entry.label)", systemImage: "moon.zzz").foregroundStyle(.brandPink)
            }
            if visible.isEmpty {
                Text("Nothing booked.").foregroundStyle(.brandMuted)
            }
            ForEach(visible) { item in row(item) }
            ForEach(visibleLate) { item in lateRow(item) }
            if lateCancels == nil {
                Text("Late cancellations aren't loading.").font(.caption).foregroundStyle(.brandMuted)
            }
        }
        .tint(.brandPink)
        .task { await loadTimeOff() }
        .alert("What's their email?", isPresented: Binding(get: { needsEmail != nil }, set: { if !$0 { needsEmail = nil } }), presenting: needsEmail) { item in
            TextField("Email", text: $cardEmail)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Send") {
                let typed = cardEmail
                Task { await sendCardLink(item, email: typed) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Card link", isPresented: Binding(get: { !cardNote.isEmpty }, set: { if !$0 { cardNote = "" } })) {
            Button("OK") {}
        } message: {
            Text(cardNote)
        }
        .alert("Can't text the address", isPresented: Binding(get: { !textProblem.isEmpty }, set: { if !$0 { textProblem = "" } })) {
            Button("OK") {}
        } message: {
            Text(textProblem)
        }
        .alert(cancelTitle, isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }), presenting: cancelling) { item in
            Button(cancelWord(item), role: .destructive) { onAction(path(item, "cancel"), [:]) }
            Button("Keep it", role: .cancel) {}
        } message: { item in
            Text(cancelNote(item))
        }
        .sheet(item: $moving) { item in
            SlotPickerSheet(item: item, loadSlots: loadSlots) { slot in
                onAction(path(item, "reschedule"), ["start": slot.ISO8601Format(), "pending": item.pending == true])
            }
        }
        .sheet(isPresented: $adding) {
            NewBookingSheet(api: api, day: max(day, Date())) { uid, start in
                day = start
                await refresh()
                selectedUID = uid
            }
        }
        .sheet(item: $bookingNext) { item in
            NewBookingSheet(api: api, day: Date(), after: item) { uid, start in
                day = start
                await refresh()
                selectedUID = uid
            }
        }
        .sheet(item: $paying) { item in
            PaidSheet(booking: item, clientID: nil, priceCents: item.priceCents, api: api) {}
        }
        .sheet(isPresented: $showPast, onDismiss: { Task { await refresh() } }) {
            PastBookingsSheet(api: api)
        }
        .sheet(isPresented: $showTimeOff, onDismiss: { Task { await loadTimeOff() } }) {
            BlockedTimeSheet(api: api)
        }
    }
}

private func isoDay(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
}

// "2027-01-04" as a date
private func dayDate(_ day: String) -> Date {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.date(from: day) ?? Date()
}

// 95 becomes "1 hr 35 min"
private func lengthText(_ minutes: Int) -> String {
    let (hours, rest) = (minutes / 60, minutes % 60)
    return [hours > 0 ? "\(hours) hr" : nil, rest > 0 ? "\(rest) min" : nil].compactMap { $0 }.joined(separator: " ")
}

// MARK: - The booking calendar

private let tacoma = TimeZone(identifier: "America/Los_Angeles") ?? .current
private let weekdays = [("Mon", "Monday"), ("Tue", "Tuesday"), ("Wed", "Wednesday"), ("Thu", "Thursday"),
                        ("Fri", "Friday"), ("Sat", "Saturday"), ("Sun", "Sunday")]

private struct CalendarRules: Decodable, Equatable {
    var hours: [String: [[String]]] // ["Mon": [["09:00", "12:00"], ["13:00", "17:00"]]]
    var gap: Int
    var notice: Int
    var ahead: Int
    var step: Int
    var approve: Bool?
}

private struct BlockedTime: Decodable, Identifiable {
    let id: String
    let start: String
    let end: String
    let note: String

    private static func date(_ text: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text) ?? Date()
    }

    var from: Date { BlockedTime.date(start) }
    var until: Date { BlockedTime.date(end) }

    // Midnight to midnight in Tacoma is a whole day off.
    var wholeDays: Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tacoma
        return calendar.startOfDay(for: from) == from && calendar.startOfDay(for: until) == until
    }

    var title: String { note.isEmpty ? (wholeDays ? "Day off" : "Blocked") : note }

    var label: String {
        var day = Date.FormatStyle.dateTime.weekday().month().day()
        var time = Date.FormatStyle.dateTime.hour().minute()
        day.timeZone = tacoma
        time.timeZone = tacoma
        let first = from.formatted(day)
        let last = until.addingTimeInterval(-1).formatted(day)
        if wholeDays { return first == last ? first : "\(first) to \(last)" }
        return "\(first), \(from.formatted(time)) to \(first == last ? "" : last + ", ")\(until.formatted(time))"
    }

    // nil means it couldn't load, which is different from having nothing blocked.
    @MainActor
    static func load(_ api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)) async -> [BlockedTime]? {
        struct Reply: Decodable { let blocks: [BlockedTime] }
        let reply = await api("/admin/calendar/blocks", "GET", nil)
        guard reply.status == 200 else { return nil }
        return (try? JSONDecoder().decode(Reply.self, from: Data(reply.body.utf8)))?.blocks
    }
}

private struct CalendarState: Decodable {
    struct Service: Decodable, Identifiable {
        let name: String
        let slug: String
        var minutes: Int
        var id: String { slug }
    }
    var settings: CalendarRules
    var services: [Service]
    let feed: String
}

// "13:30" as a time the picker can show, and back again
private func clockTime(_ text: String) -> Date {
    let parts = text.split(separator: ":").compactMap { Int($0) }
    return Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: parts.first ?? 9, minute: parts.last ?? 0)) ?? Date()
}

private func clockText(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

private func hoursText(_ windows: [[String]]?) -> String {
    guard let windows, !windows.isEmpty else { return "Closed" }
    return windows.map { pair in
        pair.map { clockTime($0).formatted(date: .omitted, time: .shortened) }.joined(separator: " to ")
    }.joined(separator: "\n")
}

private struct CalendarSettings: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @Environment(\.openURL) private var openURL
    @State private var state: CalendarState?
    @State private var problem = ""
    @State private var busy = false
    @State private var confirmLink = false

    var body: some View {
        Form {
            if let state {
                Section {
                    ForEach(weekdays, id: \.0) { day in
                        NavigationLink {
                            DayHours(day: day.0, name: day.1, hours: state.settings.hours) { await save(["days": $0]) }
                        } label: {
                            LabeledContent(day.1, value: hoursText(state.settings.hours[day.0]))
                        }
                    }
                } header: {
                    Text("Hours")
                }
                approveSection(state.settings.approve ?? true)
                Section("Booking rules") {
                    rule("Break between clients", "gap", state.settings.gap, [0, 5, 10, 15, 20, 30, 45, 60]) { $0 == 0 ? "None" : "\($0) min" }
                    rule("Book at least", "notice", state.settings.notice, [0, 2, 4, 6, 12, 24, 48, 72]) { $0 == 0 ? "Any time before" : "\($0) hours before" }
                    rule("Book up to", "ahead", state.settings.ahead, [14, 30, 60, 90, 120, 180]) { "\($0) days ahead" }
                    rule("Start times every", "step", state.settings.step, [15, 30, 60]) { "\($0) min" }
                }
                Section {
                    NavigationLink("How long services take") {
                        ServiceLengths(services: state.services) { slug, minutes in
                            let wrong = await save(["lengths": [slug: minutes]])
                            if wrong == nil, let at = self.state?.services.firstIndex(where: { $0.slug == slug }) { self.state?.services[at].minutes = minutes }
                            return wrong
                        }
                    }
                } footer: {
                    Text("To block time or take days off, use the button in Bookings.")
                }
                Section {
                    Button("Show bookings in iPhone Calendar") {
                        // webcal opens Calendar and asks to subscribe.
                        if let link = URL(string: state.feed.replacingOccurrences(of: "https://", with: "webcal://")) { openURL(link) }
                    }
                    Button("Make a new private link") { confirmLink = true }
                        .confirmationDialog("The old link stops working, so you'd add the calendar again.", isPresented: $confirmLink, titleVisibility: .visible) {
                            Button("Make a new link") { Task { await newLink() } }
                            Button("Cancel", role: .cancel) {}
                        }
                } header: {
                    Text("iPhone Calendar")
                } footer: {
                    Text("It updates by itself, but your iPhone can take a while to check for changes. This app is always up to date.")
                }
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
            if state == nil && problem.isEmpty { Text("Loading...").foregroundStyle(.brandMuted) }
        }
        .disabled(busy)
        .tint(.brandPink)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func approveSection(_ on: Bool) -> some View {
        Section {
            Toggle("Confirm bookings myself", isOn: Binding(get: { on }, set: { wanted in setApprove(wanted) }))
        } footer: {
            Text("When it's on, online bookings wait for you and clients get your address after you confirm. When it's off, saving a card confirms them. Ones you add yourself are always confirmed.")
        }
    }

    private func setApprove(_ on: Bool) {
        Task { await save(["approve": on]) }
    }

    private func rule(_ title: String, _ key: String, _ value: Int, _ choices: [Int], _ text: @escaping (Int) -> String) -> some View {
        Picker(title, selection: Binding(get: { value }, set: { picked in Task { await save([key: picked]) } })) {
            ForEach(Set(choices + [value]).sorted(), id: \.self) { Text(text($0)).tag($0) }
        }
    }

    private func load() async {
        let result = await api("/admin/calendar", "GET", nil)
        if result.status == 200, let fresh = try? JSONDecoder().decode(CalendarState.self, from: Data(result.body.utf8)) {
            state = fresh
            problem = ""
        } else if !Task.isCancelled {
            problem = "The calendar isn't loading. Pull down to try again."
        }
    }

    // nil means it saved. Otherwise it's what went wrong.
    @discardableResult private func save(_ change: [String: Any]) async -> String? {
        busy = true
        defer { busy = false }
        let result = await api("/admin/calendar", "PUT", change)
        if result.status == 200, let rules = try? JSONDecoder().decode(CalendarRules.self, from: Data(result.body.utf8)) {
            state?.settings = rules
            problem = ""
            return nil
        }
        problem = result.status == 0 ? "No answer. Check your connection and try again." : problemText(result.body)
        return problem
    }

    private func newLink() async {
        busy = true
        defer { busy = false }
        let result = await api("/admin/calendar/feed", "POST", [:])
        if result.status == 200 { await load() } else { problem = "The link didn't change. Try again." }
    }
}

// How long each service blocks on the calendar. Waxing isn't here: its time comes from the areas picked.
private struct ServiceLengths: View {
    @State var services: [CalendarState.Service]
    let save: @MainActor (String, Int) async -> String?
    @State private var problem = ""

    var body: some View {
        Form {
            Section {
                ForEach($services) { $service in
                    Picker(service.name, selection: Binding(get: { service.minutes }, set: { picked in
                        let before = service.minutes
                        service.minutes = picked
                        Task {
                            problem = await save(service.slug, picked) ?? ""
                            if !problem.isEmpty { service.minutes = before }
                        }
                    })) {
                        ForEach(Set(Array(stride(from: 10, through: 240, by: 5)) + [service.minutes]).sorted(), id: \.self) {
                            Text(lengthText($0)).tag($0)
                        }
                    }
                }
            } footer: {
                Text("Changes only affect new bookings. Bottom Lashes add their time to any lash service. Waxing goes by the areas picked.")
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
        }
        .tint(.brandPink)
        .navigationTitle("Service lengths")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct BlockedTimeSheet: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [BlockedTime] = []
    @State private var message = "Loading..."
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if entries.isEmpty { Text(message).foregroundStyle(.brandMuted) }
                    ForEach(entries) { entry in
                        NavigationLink {
                            BlockEditor(entry: entry, api: api) { await load() }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.label)
                                if !entry.note.isEmpty { Text(entry.note).font(.footnote).foregroundStyle(.brandMuted) }
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Unblock", role: .destructive) { Task { await remove(entry) } }
                        }
                    }
                } footer: {
                    if !entries.isEmpty { Text("Tap to change it, or swipe left to unblock.") }
                }
                NavigationLink("Block days or hours") {
                    BlockEditor(entry: nil, api: api) { await load() }
                }
            }
            .navigationTitle("Blocked time")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await load() }
            .alert("Still blocked", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("That didn't go through. Check Settings for the reason.")
            }
        }
        .tint(.brandPink)
    }

    private func load() async {
        if let loaded = await BlockedTime.load(api) {
            entries = loaded
            message = "Nothing blocked."
        } else if !Task.isCancelled {
            message = "Blocked time isn't loading. Details are in Settings."
        }
    }

    private func remove(_ entry: BlockedTime) async {
        if await api("/admin/calendar/blocks/\(entry.id)", "DELETE", nil).status == 200 {
            entries.removeAll { $0.id == entry.id }
        } else {
            failed = true
        }
    }
}

private struct DayHours: View {
    private struct Window: Identifiable {
        let id = UUID()
        var open: Date
        var close: Date
    }

    let day: String
    let name: String
    let hours: [String: [[String]]]
    let save: @MainActor ([String: [[String]]]) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var windows: [Window] = []
    @State private var weekdaysToo = false
    @State private var ready = false
    @State private var saving = false
    @State private var problem = ""

    private var isWeekday: Bool { day != "Sat" && day != "Sun" }

    var body: some View {
        Form {
            if windows.isEmpty { Text("Closed").foregroundStyle(.brandMuted) }
            ForEach($windows) { $window in
                Section {
                    DatePicker("Open", selection: $window.open, displayedComponents: .hourAndMinute)
                    DatePicker("Close", selection: $window.close, displayedComponents: .hourAndMinute)
                    Button("Remove", role: .destructive) { windows.removeAll { $0.id == window.id } }
                }
            }
            Section {
                Button(windows.isEmpty ? "Add hours" : "Add more hours") { add() }
                    .disabled(windows.count >= 6)
                if isWeekday { Toggle("Same for Monday to Friday", isOn: $weekdaysToo) }
            } footer: {
                Text("For a lunch break, add two sets of hours, like 9 to 12 and 1 to 5.")
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
        }
        .tint(.brandPink)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await done() } }.disabled(saving)
            }
        }
        .onAppear {
            guard !ready else { return }
            ready = true
            windows = (hours[day] ?? []).filter { $0.count == 2 }.map { Window(open: clockTime($0[0]), close: clockTime($0[1])) }
        }
    }

    private func add() {
        let start = windows.last.map { $0.close.addingTimeInterval(3600) } ?? clockTime("09:00")
        windows.append(Window(open: start, close: windows.isEmpty ? clockTime("17:00") : start.addingTimeInterval(3 * 3600)))
    }

    private func done() async {
        saving = true
        defer { saving = false }
        var changed: [String: [[String]]] = [:] // only these days, so it can't undo a change from your other device
        let mine = windows.map { [clockText($0.open), clockText($0.close)] }
        for (short, _) in weekdays where short == day || (weekdaysToo && short != "Sat" && short != "Sun") { changed[short] = mine }
        if let wrong = await save(changed) { problem = wrong } else { dismiss() }
    }
}

private struct BlockEditor: View {
    let entry: BlockedTime?
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let onSaved: @MainActor () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var wholeDays = true
    @State private var start = Date()
    @State private var end = Date()
    @State private var note = ""
    @State private var ready = false
    @State private var saving = false
    @State private var problem = ""
    @State private var booked = 0
    @State private var showBooked = false

    private var parts: DatePickerComponents { wholeDays ? .date : [.date, .hourAndMinute] }

    var body: some View {
        Form {
            Section {
                Toggle("Whole day", isOn: $wholeDays)
                DatePicker(wholeDays ? "First day" : "From", selection: $start, displayedComponents: parts)
                DatePicker(wholeDays ? "Last day" : "Until", selection: $end, in: start..., displayedComponents: parts)
                TextField("Note, just for you (optional)", text: $note)
            } footer: {
                Text("Nobody can book then. It doesn't cancel anyone already booked.")
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.brandPink) }
        }
        .environment(\.timeZone, tacoma)
        .tint(.brandPink)
        .navigationTitle(entry == nil ? "Block time" : "Change blocked time")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }.disabled(saving)
            }
        }
        .onAppear {
            guard !ready else { return }
            ready = true
            if let entry {
                wholeDays = entry.wholeDays
                start = entry.from
                // A whole day ends at midnight, which would show as the next day.
                end = entry.wholeDays ? entry.until.addingTimeInterval(-1) : entry.until
                note = entry.note
            } else {
                start = Calendar.current.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
                end = start.addingTimeInterval(3600)
            }
        }
        // Late at night the end is after midnight, which would turn into two whole days.
        .onChange(of: wholeDays) { _, on in if on && entry == nil { end = start } else if !on && end <= start { end = start.addingTimeInterval(3600) } }
        .onChange(of: start) { _, new in if end < new { end = wholeDays ? new : new.addingTimeInterval(3600) } }
        .alert("Time blocked", isPresented: $showBooked) {
            Button("OK") { dismiss() }
        } message: {
            Text("You already have \(booked) booking\(booked == 1 ? "" : "s") then. Blocking didn't cancel \(booked == 1 ? "it" : "them").")
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tacoma
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        var (from, until) = (f.string(from: start), f.string(from: end))
        if wholeDays {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = tacoma
            let after = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(start, end))) ?? end
            from = f.string(from: calendar.startOfDay(for: start))
            until = f.string(from: after)
        }
        struct Reply: Decodable { let booked: Int }
        let path = entry.map { "/admin/calendar/blocks/\($0.id)" } ?? "/admin/calendar/blocks"
        let result = await api(path, entry == nil ? "POST" : "PUT", ["start": from, "end": until, "note": note])
        guard result.status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) else {
            problem = result.status == 0 ? "No answer. Check the list before you try again." : problemText(result.body)
            return
        }
        await onSaved()
        booked = reply.booked
        if booked > 0 { showBooked = true } else { dismiss() }
    }
}

// Books someone yourself, from a DM, a text or in person
// The card a client agreed you could use again. label is nil if there isn't one that works.
private struct CardOnFile: Decodable {
    let label: String?
    let saved: Bool
}

private struct NewBookingSheet: View {
    private enum CardChoice { case none, link, file }

    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    let after: BookingItem? // the visit this one follows, for Book next visit
    let onAdded: @MainActor (String, Date) async -> Void

    private struct Service: Decodable { let name: String; let price: Double? }

    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID().uuidString // the same for every try, so a booking is never added twice
    @State private var clients: [ClientRef] = []
    @State private var services: [Service] = []
    @State private var clientID = ""
    @State private var name = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var picked: [String] = []
    @State private var day: Date
    @State private var minutes = 0 // 0 until the website says how long the services take
    @State private var ownLength = false
    @State private var slots: [Date]?
    @State private var start: Date?
    @State private var anyTime = false
    @State private var tell = true
    @State private var cardChoice = CardChoice.none
    @State private var cardLabel: String? // like "Visa 4242", when they have one saved
    @State private var cardProblem = false
    @State private var loadingTimes = false
    @State private var saving = false
    @State private var loadProblem = ""
    @State private var problem = ""
    @State private var filledClient = "" // already filled in by Book next visit

    init(
        api: @escaping @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String), day: Date,
        after: BookingItem? = nil, onAdded: @escaping @MainActor (String, Date) async -> Void
    ) {
        self.api = api
        self.after = after
        self.onAdded = onAdded
        _day = State(initialValue: day)
    }

    private var hasEmail: Bool { !email.trimmingCharacters(in: .whitespaces).isEmpty }
    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !picked.isEmpty && minutes > 0 && (anyTime || start != nil)
    }

    // The same weekday and time, this many weeks after their visit. An old visit counts from today.
    private func weeksOut(_ weeks: Int) -> Date {
        let calendar = Calendar.current
        let visit = after?.startTime ?? Date()
        if let date = calendar.date(byAdding: .day, value: weeks * 7, to: visit), date > Date() { return date }
        let time = calendar.dateComponents([.hour, .minute], from: visit)
        let today = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: Date()) ?? Date()
        return calendar.date(byAdding: .day, value: weeks * 7, to: today) ?? today
    }

    // 0 when the date was picked by hand
    private var weeks: Binding<Int> {
        Binding(
            get: { [2, 3, 4, 6].first { isoDay(weeksOut($0)) == isoDay(day) } ?? 0 },
            set: { day = weeksOut($0) }
        )
    }

    @ViewBuilder private var cardAndConfirmation: some View {
        Section {
            Picker("Card on file", selection: $cardChoice) {
                if let cardLabel { Text("Use card on file (\(cardLabel))").tag(CardChoice.file) }
                Text("Confirm without a card").tag(CardChoice.none)
                Text("Email a link to save a card").tag(CardChoice.link)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if cardProblem {
                Button("Their saved card didn't load. Try again") { Task { await loadCard() } }
            }
        } header: {
            Text("Card on file")
        } footer: {
            switch cardChoice {
            case .file: Text("Nothing is charged now. You can charge the 50% fee if they cancel late or don't show up.")
            case .link: Text("They're booked either way. Once they save a card, you can charge the 50% fee.")
            case .none: Text("You can't charge a fee if they don't show up. You can still email the link later from the booking's menu.")
            }
        }
        Section {
            Toggle("Send confirmation", isOn: cardChoice == .file ? .constant(true) : $tell)
                .disabled(cardChoice == .file)
        } footer: {
            Text(cardChoice == .file
                ? "This stays on when you use their saved card, because the email has the cancellation policy for this appointment."
                : tell
                ? "Emails them if you added an email, and your shortcut texts them if you added a phone number."
                : "They won't hear about it now. If you added an email, they still get a reminder the day before.")
        }
    }

    // Changes whenever the open times need to be looked up again
    private var timesKey: String { "\(isoDay(day))|\(picked.joined(separator: "|"))|\(ownLength ? minutes : 0)" }

    var body: some View {
        NavigationStack {
            Form {
                if !loadProblem.isEmpty {
                    Section {
                        Text(loadProblem).foregroundStyle(.brandPink)
                        Button("Try again") { Task { await load() } }
                    }
                }
                Section("Client") {
                    Picker("Client", selection: $clientID) {
                        Text("New client").tag("")
                        ForEach(clients) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.navigationLink)
                    TextField("Name", text: $name).textContentType(.name)
                    TextField("Phone", text: $phone).keyboardType(.phonePad)
                    TextField("Email", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Service") {
                    NavigationLink {
                        List(services, id: \.name) { service in
                            Button {
                                ownLength = false
                                if let index = picked.firstIndex(of: service.name) { picked.remove(at: index) } else { picked.append(service.name) }
                            } label: {
                                HStack {
                                    Text(service.name).foregroundStyle(.brandText)
                                    Spacer()
                                    if let price = service.price { Text(price, format: .currency(code: "USD").precision(.fractionLength(0...2))).foregroundStyle(.brandMuted) }
                                    Image(systemName: picked.contains(service.name) ? "checkmark.circle.fill" : "circle").foregroundStyle(.brandPink)
                                }
                            }
                            .accessibilityAddTraits(picked.contains(service.name) ? .isSelected : [])
                        }
                        .navigationTitle("Services")
                    } label: {
                        Text(picked.isEmpty ? "Pick services" : picked.joined(separator: " + "))
                            .foregroundStyle(picked.isEmpty ? .brandMuted : .brandText)
                    }
                    if minutes > 0 {
                        Stepper("Takes \(lengthText(minutes))", value: Binding(get: { minutes }, set: { minutes = $0; ownLength = true }), in: 5...720, step: 5)
                    }
                }
                Section {
                    if after != nil {
                        Picker("Weeks from their visit", selection: weeks) {
                            ForEach([2, 3, 4, 6], id: \.self) { Text("\($0) weeks").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    DatePicker("Date", selection: $day, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    Toggle("Any time", isOn: $anyTime)
                    if anyTime {
                        DatePicker("Time", selection: $day, displayedComponents: .hourAndMinute)
                    } else if picked.isEmpty {
                        Text("Pick a service to see open times.").foregroundStyle(.brandMuted)
                    } else if loadingTimes {
                        ProgressView()
                    } else if let slots {
                        if slots.isEmpty {
                            Text("Nothing is open that day. Try another date, or turn on Any time.").foregroundStyle(.brandMuted)
                        } else {
                            Picker("Time", selection: $start) {
                                Text("Pick a time").tag(Date?.none)
                                ForEach(slots, id: \.self) { Text($0.formatted(date: .omitted, time: .shortened)).tag(Date?.some($0)) }
                            }
                        }
                    } else {
                        Text("Open times didn't load. Check your connection and change the date to try again.").foregroundStyle(.brandPink)
                    }
                } header: {
                    Text("When")
                } footer: {
                    if anyTime { Text("Lets you book outside your hours or during blocked time. It still won't double book you.") }
                }
                cardAndConfirmation
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(after == nil ? "Add a booking" : "Book next visit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Book") { Task { await save() } }.disabled(!ready) }
                }
            }
            .tint(.brandPink)
            .interactiveDismissDisabled(saving || !picked.isEmpty || !name.isEmpty)
            .task { await load() }
            .task(id: timesKey) { await loadTimes() }
            .task(id: clientID) { await loadCard() }
            .onChange(of: clientID) { _, picked in
                if picked != filledClient { Task { await fill(picked) } }
                filledClient = ""
            }
            .alert("Not booked", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
                Button("OK") {}
            } message: {
                Text(problem)
            }
        }
    }

    private func load() async {
        struct Files: Decodable { let clients: [ClientRef] }
        struct Menu: Decodable { let services: [Service] }
        let menu = await api("/admin/new-booking", "GET", nil)
        let files = await api("/admin/clients", "GET", nil)
        if let list = try? JSONDecoder().decode(Files.self, from: Data(files.body.utf8)).clients {
            clients = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if let list = try? JSONDecoder().decode(Menu.self, from: Data(menu.body.utf8)).services {
            services = list
            loadProblem = files.status == 200 ? "" : "Your clients didn't load, but you can still type their details."
        } else if !Task.isCancelled {
            loadProblem = "Your services didn't load."
        }
        if let after { await fillNext(after) }
    }

    // The same client and services as the visit they just had, with a fill after a full set
    private func fillNext(_ visit: BookingItem) async {
        struct Next: Decodable { let clientId: String; let name: String; let email: String; let phone: String; let services: [String]; let weeks: Int }
        guard picked.isEmpty, name.isEmpty else { return } // Try again keeps what you changed
        let result = await api("/admin/bookings/\(visit.uid)/next", "GET", nil)
        guard result.status == 200, let next = try? JSONDecoder().decode(Next.self, from: Data(result.body.utf8)) else {
            if !Task.isCancelled { loadProblem = result.status == 0 ? "Their details didn't load." : problemText(result.body) }
            return
        }
        if clients.contains(where: { $0.id == next.clientId }) {
            filledClient = next.clientId
            clientID = next.clientId
        }
        name = next.name
        phone = next.phone
        email = next.email
        day = weeksOut(next.weeks)
        picked = next.services
    }

    // Fills in what's saved for the client you picked
    private func fill(_ chosen: String) async {
        name = clients.first { $0.id == chosen }?.name ?? ""
        phone = ""
        email = ""
        guard !chosen.isEmpty else { return }
        let result = await api("/admin/clients/\(chosen)", "GET", nil)
        guard clientID == chosen, result.status == 200,
              let client = try? JSONDecoder().decode(Client.self, from: Data(result.body.utf8)) else { return }
        name = client.name
        phone = client.phone
        email = client.email
    }

    // Picks their saved card for you when there is one.
    private func loadCard() async {
        let asked = clientID
        cardLabel = nil
        cardProblem = false
        if cardChoice == .file { cardChoice = .none }
        guard !asked.isEmpty else { return }
        let result = await api("/admin/clients/\(asked)/card", "GET", nil)
        guard asked == clientID, !Task.isCancelled else { return }
        guard result.status == 200, let card = try? JSONDecoder().decode(CardOnFile.self, from: Data(result.body.utf8)) else {
            cardProblem = true
            return
        }
        cardLabel = card.label
        if card.label != nil && cardChoice == .none { cardChoice = .file }
    }

    private func loadTimes() async {
        start = nil
        slots = nil
        guard !picked.isEmpty else {
            minutes = 0
            return
        }
        loadingTimes = true
        struct Reply: Decodable { let minutes: Int; let slots: [String] }
        var parts = URLComponents()
        parts.queryItems = picked.map { URLQueryItem(name: "service", value: $0) } + [URLQueryItem(name: "date", value: isoDay(day))]
            + (ownLength ? [URLQueryItem(name: "minutes", value: String(minutes))] : [])
        // A plus sign would turn into a space.
        let query = (parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        let result = await api("/admin/new-booking?\(query)", "GET", nil)
        if Task.isCancelled { return }
        loadingTimes = false
        guard result.status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) else { return }
        if !ownLength { minutes = reply.minutes }
        slots = reply.slots.compactMap(serverDate)
        // Their usual time, if it's open
        if let after {
            let usual = Calendar.current.dateComponents([.hour, .minute], from: after.startTime)
            start = slots?.first { Calendar.current.dateComponents([.hour, .minute], from: $0) == usual }
        }
    }

    private func save() async {
        dismissKeyboard()
        if cardChoice != .none && !hasEmail {
            problem = cardChoice == .file
                ? "Add their email so they get the cancellation policy, or pick Confirm without a card."
                : "Add their email to send the card link, or pick Confirm without a card."
            return
        }
        saving = true
        defer { saving = false }
        // Any time is to the minute, without leftover seconds.
        let exact = Date(timeIntervalSince1970: (day.timeIntervalSince1970 / 60).rounded(.down) * 60)
        guard let time = anyTime ? exact : start else { return }
        struct Reply: Decodable { let uid: String }
        var body: [String: Any] = [
            "id": id, "clientId": clientID, "name": name, "phone": phone, "email": email.trimmingCharacters(in: .whitespaces),
            "services": picked, "start": time.ISO8601Format(), "anyTime": anyTime,
            "tell": tell || cardChoice == .file, "askCard": cardChoice == .link, "useCard": cardChoice == .file
        ]
        // Only a length you set yourself. The website works out the rest, in case the one on screen is out of date.
        if ownLength { body["minutes"] = minutes }
        let result = await api("/admin/new-booking", "POST", body)
        guard (200...299).contains(result.status), let reply = try? JSONDecoder().decode(Reply.self, from: Data(result.body.utf8)) else {
            problem = result.status == 0 ? "No answer. Tap Book again. It won't be added twice." : problemText(result.body)
            return
        }
        await onAdded(reply.uid, time)
        dismiss()
    }
}

private struct SlotPickerSheet: View {
    let item: BookingItem
    let loadSlots: (BookingItem, Date) async -> [Date]?
    let onPick: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    @State private var slots: [Date]?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $day, in: Date()..., displayedComponents: .date)
                Section("Open times") {
                    if loading {
                        ProgressView()
                    } else if let slots {
                        if slots.isEmpty { Text("No open times this day. Try another date.") }
                        ForEach(slots, id: \.self) { slot in
                            Button(slot.formatted(date: .omitted, time: .shortened)) {
                                onPick(slot)
                                dismiss()
                            }
                        }
                    } else {
                        Text("Couldn't load open times. Close and tap Refresh, then try again.")
                    }
                }
            }
            .navigationTitle("Reschedule")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task(id: day) {
                loading = true
                let result = await loadSlots(item, day)
                if !Task.isCancelled {
                    slots = result
                    loading = false
                }
            }
        }
    }
}

private enum ReceiptField: Hashable {
    case vendor, total, tax
}

private struct ReceiptsTab: View {
    @Binding var vendor: String
    @Binding var total: String
    @Binding var tax: String
    @Binding var category: String
    @Binding var noTax: Bool
    @Binding var capturedPhoto: UIImage?
    @Binding var selectedPhotoItem: PhotosPickerItem?
    @Binding var showCamera: Bool
    let isOCRRunning: Bool
    let isSavingReceipt: Bool
    let statusMessage: String
    let logs: [ReceiptLogEntry]
    let loaded: Bool
    let failed: Bool
    let onSaveReceipt: () -> Void
    let onClearPhoto: () -> Void
    let onUpdateLog: (ReceiptLogEntry) -> Void
    let onDeleteLog: (ReceiptLogEntry) -> Void
    let loadPhoto: @MainActor (ReceiptLogEntry) async -> UIImage?
    let refresh: @MainActor () async -> Void
    @Binding var showInventory: Bool
    @Binding var remindersOn: Bool
    @Binding var stockFrom: String?
    let stock: [StockItem]?
    let stockFailed: Bool
    let loadStock: @MainActor () async -> Void
    let changeStock: @MainActor (String, [String: Any]) async -> String?
    let deleteStock: @MainActor (String) async -> String?

    @State private var restocking: Restock?
    @FocusState private var focusedField: ReceiptField?
    @State private var editingEntry: ReceiptLogEntry?
    @State private var photoEntry: ReceiptLogEntry?

    private var thisYear: [ReceiptLogEntry] {
        logs.filter { Calendar.current.isDate($0.timestamp, equalTo: Date(), toGranularity: .year) }
    }

    private func sum(_ values: [String]) -> String {
        let total = values.compactMap { Double($0.replacingOccurrences(of: ",", with: "")) }.reduce(0, +)
        return String(format: "$%.2f", total)
    }

    private var takePhotoButton: some View {
        Button {
            focusedField = nil
            showCamera = true
        } label: {
            Label("Take Photo", systemImage: "camera.fill")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.brandBg)
        }
        .brandProminentButton()
        .tint(.brandPink)
    }

    private var photoLibraryButton: some View {
        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
            Label("Photo Library", systemImage: "photo.on.rectangle")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.brandPink)
        }
        .buttonStyle(.bordered)
        .tint(.brandPink)
    }

    private var switcher: some View {
        Picker("Show", selection: $showInventory) {
            Text("Receipts").tag(false)
            Text("Inventory").tag(true)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    var body: some View {
        NavigationStack {
            Group {
                if showInventory {
                    InventoryList(
                        switcher: switcher, remindersOn: $remindersOn, stock: stock, failed: stockFailed, load: loadStock, change: changeStock, delete: deleteStock
                    )
                } else {
                    receiptScreen
                }
            }
            .background(Color.brandBg.ignoresSafeArea())
            .navigationTitle("Supplies")
            .fullScreenCover(isPresented: $showCamera) {
                CameraPickerView(image: $capturedPhoto).ignoresSafeArea()
            }
            .sheet(item: $restocking) { restock in
                RestockSheet(store: restock.store, stock: stock, failed: stockFailed, load: loadStock, change: changeStock) {
                    stockFrom = nil
                }
            }
        }
    }

    private var receiptScreen: some View {
            ScrollView {
                switcher
                Columns {
                    if let store = stockFrom {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Add these to inventory?").font(.headline).foregroundStyle(.brandText)
                            Text(store.isEmpty ? "From the receipt you just logged." : "From your \(store) receipt.")
                                .font(.subheadline)
                                .foregroundStyle(.brandMuted)
                            HStack {
                                Button("Add items") { restocking = Restock(store: store) }
                                Button("Not now") { stockFrom = nil }
                            }
                            .buttonStyle(.bordered)
                            .tint(.brandPink)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
                        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Color.brandPink, lineWidth: 1))
                    }

                    if loaded && !logs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            if failed {
                                Text("Couldn't refresh, so this list and the export may be out of date.")
                                    .font(.subheadline)
                                    .foregroundStyle(.brandPink)
                            }
                            Text("This year: \(sum(thisYear.map(\.total))) spent")
                                .font(.headline)
                                .foregroundStyle(.brandText)
                            Text("Tax paid \(sum(thisYear.map(\.taxPaid))). Use-tax review: \(sum(thisYear.filter(\.needsUseTaxReview).map(\.total))) in purchases.")
                                .font(.footnote)
                                .foregroundStyle(.brandMuted)
                            ShareLink("Export all receipts (CSV)", item: CSVExport(logs: logs), preview: SharePreview("receipts.csv"))
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Receipt Capture")
                            .font(.headline)
                            .foregroundStyle(.brandText)

                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) {
                                takePhotoButton
                                photoLibraryButton
                            }
                            VStack(spacing: 12) {
                                takePhotoButton
                                photoLibraryButton
                            }
                        }

                        if let image = capturedPhoto {
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))

                                Button(action: onClearPhoto) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title2)
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.75))
                                }
                                .padding(8)
                            }
                        }

                        if isOCRRunning {
                            HStack(spacing: 8) {
                                ProgressView().tint(.brandPink)
                                Text("Scanning receipt text…").font(.footnote).foregroundStyle(.brandMuted)
                            }
                        }
                    }
                    .padding()
                    .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26)
                            .stroke(Color.brandBorder, lineWidth: 1)
                    )

                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Vendor", text: $vendor)
                            .textFieldStyle(.roundedBorder)
                            .focused($focusedField, equals: .vendor)
                        TextField("Total (USD)", text: $total)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .total)
                        TextField("Tax Paid (USD)", text: $tax)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .tax)

                        Picker("Category", selection: $category) {
                            Text("Supplies").tag("supplies")
                            Text("Equipment").tag("equipment")
                            Text("Retail").tag("retail")
                            Text("Overhead").tag("overhead")
                        }
                        .pickerStyle(.menu)
                        .tint(.brandPink)

                        Toggle(isOn: $noTax) {
                            Text("No sales tax charged")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                            .tint(.brandPink)

                        Button {
                            focusedField = nil
                            dismissKeyboard()
                            onSaveReceipt()
                        } label: {
                            HStack {
                                if isSavingReceipt { ProgressView().tint(.brandBg) }
                                Text("Log Receipt")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(.brandBg)
                        }
                        .brandProminentButton()
                        .tint(.brandPink)
                        .disabled(isSavingReceipt || unreadable(total) || unreadable(tax))

                        if unreadable(total) || unreadable(tax) {
                            Text("Enter the total and tax as numbers, like 12.50.").font(.footnote).foregroundStyle(.brandPink)
                        }

                    }
                    .padding()
                    .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26)
                            .stroke(Color.brandBorder, lineWidth: 1)
                    )
                } right: {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(loaded ? "Logged Receipts (\(logs.count))" : "Logged Receipts")
                            .font(.headline)
                            .foregroundStyle(.brandPink)

                        if !loaded || logs.isEmpty {
                            Text(loaded ? "Logged entries will appear here after you tap Log Receipt."
                                : failed ? "Your receipts didn't load. Check your connection, then pull down to try again."
                                : "Loading your receipts...")
                                .font(.subheadline)
                                .foregroundStyle(.brandMuted)
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 22)
                                        .stroke(Color.brandBorder, lineWidth: 1)
                                )
                        }
                        if !logs.isEmpty {
                            ForEach(logs) { entry in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(entry.vendor)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.brandText)
                                        Spacer()
                                        Text("$\(entry.total)")
                                            .font(.body.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(.brandPink)
                                    }
                                    Text("\(entry.category.capitalized) • Tax $\(entry.taxPaid)\(entry.needsUseTaxReview ? " • WA Use-Tax Review" : "")\(entry.hasPhoto ? " • Photo" : "")")
                                        .font(.caption)
                                        .foregroundStyle(.brandMuted)
                                    if entry.pending == true {
                                        Text(entry.httpStatus >= 300
                                            ? "Not saved yet. Your server didn't accept it. Keep the app open and it will keep trying."
                                            : "Not saved yet. Keep the app open and it will send by itself.")
                                            .font(.caption)
                                            .foregroundStyle(.brandPink)
                                    }
                                    Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.brandMuted)
                                    HStack {
                                        if entry.hasPhoto && (entry.serverId != nil || entry.pending == true) {
                                            Button {
                                                photoEntry = entry
                                            } label: {
                                                Label("Photo", systemImage: "photo")
                                                    .font(.caption.weight(.medium))
                                            }
                                            .buttonStyle(.bordered)
                                            .tint(.brandPink)
                                        }
                                        Button {
                                            editingEntry = entry
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                                .font(.caption.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.brandPink)

                                        Button(role: .destructive) {
                                            onDeleteLog(entry)
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                                .font(.caption.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                    .lineLimit(1)
                                    .fixedSize()
                                }
                                .padding()
                                .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 22)
                                        .stroke(Color.brandBorder, lineWidth: 1)
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                focusedField = nil
            }
            .refreshable { await Task { await refresh() }.value }
            .sheet(item: $photoEntry) { entry in
                ReceiptPhotoSheet(entry: entry, loadPhoto: loadPhoto)
            }
            .sheet(item: $editingEntry) { entry in
                ReceiptEditSheet(entry: entry) { updated in
                    onUpdateLog(updated)
                }
            }
    }
}

// MARK: - Inventory

private struct StockReply: Decodable {
    let items: [StockItem]
}

// Opens the sheet that adds what's on a receipt
private struct Restock: Identifiable {
    let id = UUID()
    let store: String
}

private struct StockItem: Decodable, Identifiable, Hashable {
    static let types = ["Lashes", "Brows", "Waxing", "Facials", "Cleaning and disposables", "Other"]

    let id: String
    var name: String
    var type: String
    var count: Int
    var low: Int? // warns at this many or fewer
    var store: String?
    var priceCents: Int?
    var expires: String? // days, like 2027-03-01
    var opened: String?
    var goodWeeks: Int? // how long it lasts once it's open

    var isLow: Bool { low.map { count <= $0 } ?? false }

    // The day it goes bad: what's printed on it, or how long it lasts once opened, whichever is first.
    var useBy: Date? {
        let printed = expires.map(dayDate)
        let once = opened.map(dayDate).flatMap { day in
            goodWeeks.flatMap { Calendar.current.date(byAdding: .weekOfYear, value: $0, to: day) }
        }
        return [printed, once].compactMap { $0 }.min()
    }

    var daysLeft: Int? {
        useBy.flatMap { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day }
    }

    // Two weeks of warning. Nothing to throw out when there are none left.
    var goingBad: Bool { count > 0 && (daysLeft.map { $0 <= 14 } ?? false) }

    var dateWarning: String {
        guard let daysLeft, let useBy else { return "" }
        let day = useBy.formatted(date: .abbreviated, time: .omitted)
        return daysLeft < 0 ? "Past its date (\(day)). Time to throw it out."
            : daysLeft == 0 ? "Goes bad today." : "Goes bad in \(daysLeft) day\(daysLeft == 1 ? "" : "s") (\(day))."
    }

    var lastBought: String {
        [store.flatMap { $0.isEmpty ? nil : $0 }, priceCents.map { "\(money($0)) each" }].compactMap { $0 }.joined(separator: ", ")
    }
}

// Tap to count by one, or hold to keep going, faster the longer you hold.
private struct CountButton: View {
    let icon: String
    let label: String
    let step: @MainActor () -> Bool // false when it can't go any further

    @State private var pressed = false
    @State private var held = false

    private struct Look: ButtonStyle {
        @Binding var pressed: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(width: 54, height: 44)
                .foregroundStyle(.brandPink)
                .background(Color.brandPink.opacity(configuration.isPressed ? 0.45 : 0.25), in: Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .onChange(of: configuration.isPressed) { _, now in pressed = now }
        }
    }

    var body: some View {
        Button {
            // Letting go after a hold shouldn't count one more.
            if held { held = false } else { _ = step() }
        } label: {
            Image(systemName: icon)
        }
        .buttonStyle(Look(pressed: $pressed))
        .accessibilityLabel(label)
        .task(id: pressed) {
            guard pressed else { return }
            held = false
            try? await Task.sleep(for: .milliseconds(400))
            var times = 0
            while !Task.isCancelled {
                held = true
                guard step() else { return }
                times += 1
                try? await Task.sleep(for: .milliseconds(times < 8 ? 120 : times < 30 ? 50 : 20))
            }
        }
    }
}

// Reminders are set again whenever any of this changes.
private struct ReminderPlan: Hashable {
    let on: Bool
    let stock: [StockItem]?
}

private struct InventoryList<Switcher: View>: View {
    let switcher: Switcher
    @Binding var remindersOn: Bool
    let stock: [StockItem]?
    let failed: Bool
    let load: @MainActor () async -> Void
    let change: @MainActor (String, [String: Any]) async -> String?
    let delete: @MainActor (String) async -> String?

    @State private var editing: StockItem?
    @State private var adding = false
    @State private var blocked = false // notifications are off in iPhone Settings
    @State private var unsent: [String: Int] = [:] // taps that are saved together after a short pause
    @State private var typing: StockItem?
    @State private var typed = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var problem = ""

    private func setReminders(_ on: Bool) {
        remindersOn = on
        KeychainStore.supplyReminders = on
        blocked = false
        guard on else { return SupplyReminders.clear() }
        Task {
            guard await !SupplyReminders.allow() else { return }
            remindersOn = false
            KeychainStore.supplyReminders = false
            SupplyReminders.clear()
            blocked = true
        }
    }

    private var items: [StockItem] {
        (stock ?? []).sorted {
            $0.isLow != $1.isLow ? $0.isLow : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var shopping: [StockItem] { items.filter(\.isLow) }

    // Known types in order, then any others
    private var types: [String] {
        let used = Set(items.map(\.type))
        return StockItem.types.filter(used.contains) + used.subtracting(StockItem.types).sorted()
    }

    private var shoppingText: String {
        "Shopping list\n" + shopping.map { "- \($0.name) (\($0.count) left)" + ($0.lastBought.isEmpty ? "" : ": \($0.lastBought)") }.joined(separator: "\n")
    }

    private func shown(_ item: StockItem) -> Int { item.count + unsent[item.id, default: 0] }

    private func count(_ item: StockItem, by step: Int) -> Bool {
        // The list may have changed since the button was drawn.
        guard let now = stock?.first(where: { $0.id == item.id }), (0...9999).contains(shown(now) + step) else { return false }
        unsent[item.id, default: 0] += step
        return true
    }

    private func sendCounts() {
        for id in unsent.keys {
            let extraTime = ExtraTime()
            Task {
                // Taken off here, right as the real count changes, so the number never flickers.
                if let add = unsent.removeValue(forKey: id), add != 0, let message = await change(id, ["add": add]) {
                    problem = message
                }
                extraTime.end()
            }
        }
    }

    private func saveTyped(_ item: StockItem) {
        guard let number = Int(typed.trimmingCharacters(in: .whitespaces)), (0...9999).contains(number) else {
            Task {
                // Lets the question close first, or this message wouldn't show.
                try? await Task.sleep(for: .seconds(0.4))
                problem = "The count didn't change. Type a whole number from 0 to 9999."
            }
            return
        }
        unsent[item.id] = nil
        save(item, ["set": ["count": number]])
    }

    private func save(_ item: StockItem, _ body: [String: Any]) {
        Task { if let message = await change(item.id, body) { problem = message } }
    }

    private func card(_ content: some View) -> some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.brandBorder, lineWidth: 1))
    }

    private func row(_ item: StockItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    // The edit screen starts from the count on screen.
                    var now = item
                    now.count = shown(item)
                    sendCounts()
                    editing = now
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.body.weight(.semibold)).foregroundStyle(.brandText).multilineTextAlignment(.leading)
                        Text("Edit").font(.caption).foregroundStyle(.brandPink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit \(item.name)")
                CountButton(icon: "minus", label: "Use one \(item.name)") { count(item, by: -1) }
                    .disabled(shown(item) == 0)
                Button {
                    typed = ""
                    typing = item
                } label: {
                    Text("\(shown(item))")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(item.isLow ? .brandPink : .brandText)
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(shown(item)) \(item.name) left")
                .accessibilityHint("Type a new number")
                CountButton(icon: "plus", label: "Add one \(item.name)") { count(item, by: 1) }
            }
            if item.isLow {
                Text(item.count == 0 ? "All out" : "Running low").font(.caption).foregroundStyle(.brandPink)
            }
            if item.goingBad {
                Text(item.dateWarning).font(.caption).foregroundStyle(.brandPink)
            } else if item.count > 0, let day = item.useBy {
                Text("Use by \(day.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.brandMuted)
            }
            if item.goodWeeks != nil && item.count > 0 {
                Button("Opened a new one today") { save(item, ["set": ["opened": isoDay(Date())]]) }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .tint(.brandPink)
                    .disabled(item.opened == isoDay(Date()))
            }
        }
    }

    var body: some View {
        ScrollView {
            switcher
            Columns {
                Button { adding = true } label: {
                    Label("Add an item", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(.brandBg)
                }
                .brandProminentButton()
                .tint(.brandPink)

                if stock == nil || failed {
                    Text(stock == nil
                        ? failed ? "Your inventory didn't load. Check your connection, then pull down to try again." : "Loading your inventory..."
                        : "Couldn't refresh, so these counts may be out of date.")
                        .font(.subheadline)
                        .foregroundStyle(failed ? .brandPink : .brandMuted)
                }
                if !shopping.isEmpty {
                    card(VStack(alignment: .leading, spacing: 10) {
                        Text("Shopping list (\(shopping.count))").font(.headline).foregroundStyle(.brandText)
                        ForEach(shopping) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.name): \(item.count) left").foregroundStyle(.brandText)
                                if !item.lastBought.isEmpty {
                                    Text("Last time: \(item.lastBought)").font(.caption).foregroundStyle(.brandMuted)
                                }
                            }
                        }
                        ShareLink("Share list", item: shoppingText)
                    })
                }
                let bad = items.filter(\.goingBad).sorted { ($0.useBy ?? .distantFuture) < ($1.useBy ?? .distantFuture) }
                if !bad.isEmpty {
                    card(VStack(alignment: .leading, spacing: 10) {
                        Text("Check the date").font(.headline).foregroundStyle(.brandText)
                        ForEach(bad) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).foregroundStyle(.brandText)
                                Text(item.dateWarning).font(.caption).foregroundStyle(.brandPink)
                            }
                        }
                    })
                }
                card(VStack(alignment: .leading, spacing: 8) {
                    Toggle("Supply reminders", isOn: Binding(get: { remindersOn }, set: { setReminders($0) }))
                        .tint(.brandPink)
                        .foregroundStyle(.brandText)
                    Text("Sundays at 6 PM if anything is low, and at 10 AM when something goes bad in 2 weeks or that day. Only on this device.")
                        .font(.caption)
                        .foregroundStyle(.brandMuted)
                    if blocked {
                        Text("Notifications are off for this app.").font(.caption).foregroundStyle(.brandPink)
                        Button("Open iPhone Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .font(.caption)
                    }
                })
            } right: {
                if stock?.isEmpty == true {
                    Text("Nothing here yet. Add what you keep in stock, like lash trays, glue, wax and gloves.")
                        .foregroundStyle(.brandMuted)
                }
                ForEach(types, id: \.self) { type in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(type).font(.headline).foregroundStyle(.brandPink)
                        ForEach(items.filter { $0.type == type }) { card(row($0)) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // Its own task, because redrawing the list cancels the pull-to-refresh one.
        .refreshable { await Task { await load() }.value }
        .task { await load() }
        .reloadOnReturn { await load() }
        // Saves once you stop tapping, or right away if you leave.
        .task(id: unsent) {
            guard !unsent.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            sendCounts()
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { sendCounts() } }
        .onDisappear { sendCounts() }
        .alert(
            "How many \(typing?.name ?? "")?",
            isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } }),
            presenting: typing
        ) { item in
            TextField("\(shown(item)) now", text: $typed).keyboardType(.numberPad)
            Button("Save") { saveTyped(item) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $editing) { item in
            NavigationStack { StockEditor(item: item, store: "", change: change, delete: delete) }.tint(.brandPink)
        }
        .sheet(isPresented: $adding) {
            NavigationStack { StockEditor(item: nil, store: "", change: change, delete: nil) }.tint(.brandPink)
        }
        .alert("Inventory", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") {}
        } message: {
            Text(problem)
        }
    }
}

private struct StockEditor: View {
    let item: StockItem?
    let change: @MainActor (String, [String: Any]) async -> String?
    let delete: (@MainActor (String) async -> String?)?

    @Environment(\.dismiss) private var dismiss
    // One id for a new item, so trying to save again never makes a second one.
    @State private var newID = UUID().uuidString.lowercased()
    @State private var name: String
    @State private var type: String
    @State private var count: Int
    @State private var warns: Bool
    @State private var low: Int
    @State private var store: String
    @State private var price: String
    @State private var hasExpires: Bool
    @State private var expires: Date
    @State private var hasOpened: Bool
    @State private var opened: Date
    @State private var goodWeeks: Int
    @State private var saving = false
    @State private var asking = false
    @State private var problem = ""

    init(
        item: StockItem?, store: String,
        change: @escaping @MainActor (String, [String: Any]) async -> String?,
        delete: (@MainActor (String) async -> String?)?
    ) {
        self.item = item
        self.change = change
        self.delete = delete
        _name = State(initialValue: item?.name ?? "")
        _type = State(initialValue: item?.type ?? StockItem.types[0])
        _count = State(initialValue: item?.count ?? 1)
        _warns = State(initialValue: item.map { $0.low != nil } ?? true)
        _low = State(initialValue: item?.low ?? 1)
        _store = State(initialValue: item?.store ?? store)
        _price = State(initialValue: item?.priceCents.map { String(format: "%.2f", Double($0) / 100) } ?? "")
        _hasExpires = State(initialValue: item?.expires != nil)
        _expires = State(initialValue: item?.expires.map(dayDate) ?? Date())
        _hasOpened = State(initialValue: item?.goodWeeks != nil)
        _opened = State(initialValue: item?.opened.map(dayDate) ?? Date())
        _goodWeeks = State(initialValue: item?.goodWeeks ?? 4)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                Picker("Type", selection: $type) {
                    ForEach(StockItem.types + (StockItem.types.contains(type) ? [] : [type]), id: \.self) { Text($0) }
                }
                Stepper("How many: \(count)", value: $count, in: 0...9999)
            }
            Section {
                Toggle("Tell me when it's low", isOn: $warns)
                if warns { Stepper("Low at \(low) or fewer", value: $low, in: 0...9999) }
            } footer: {
                Text("Low items go on your shopping list.")
            }
            Section("Last time you bought it") {
                TextField("Store", text: $store)
                TextField("Price for one", text: $price).keyboardType(.decimalPad)
                if unreadable(price) { Text("Enter the price as a number, like 12.50.").foregroundStyle(.brandPink) }
            }
            Section {
                Toggle("Has an expiration date", isOn: $hasExpires)
                if hasExpires { DatePicker("Expires", selection: $expires, displayedComponents: .date) }
                Toggle("Goes bad after it's opened", isOn: $hasOpened)
                if hasOpened {
                    DatePicker("Opened", selection: $opened, in: ...Date(), displayedComponents: .date)
                    Stepper("Good for \(goodWeeks) week\(goodWeeks == 1 ? "" : "s")", value: $goodWeeks, in: 1...520)
                }
            } footer: {
                Text("Check the label for how long it lasts. You'll get a warning here 2 weeks before.")
            }
            if item != nil && delete != nil {
                Button("Delete item", role: .destructive) { asking = true }
            }
        }
        .navigationTitle(item == nil ? "New item" : "Edit item")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(saving || unreadable(price) || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Delete \(item?.name ?? "this")? This can't be undone.", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await remove() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Not saved", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
            Button("OK") {}
        } message: {
            Text(problem)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let empty = NSNull()
        var set: [String: Any] = [
            "name": String(name.trimmingCharacters(in: .whitespaces).prefix(80)),
            "type": type,
            "low": warns ? low as Any : empty,
            "store": String(store.trimmingCharacters(in: .whitespaces).prefix(80)),
            "priceCents": dollars(price).map { Int(($0 * 100).rounded()) as Any } ?? empty,
            "expires": hasExpires ? isoDay(expires) as Any : empty,
            "opened": hasOpened ? isoDay(opened) as Any : empty,
            "goodWeeks": hasOpened ? goodWeeks as Any : empty
        ]
        // Only sent if you changed it, so it can't undo a count from your other device.
        if item?.count != count { set["count"] = count }
        if let message = await change(item?.id ?? newID, ["set": set, "create": item == nil]) {
            problem = message
        } else {
            dismiss()
        }
    }

    private func remove() async {
        guard let item, let delete else { return }
        if let message = await delete(item.id) {
            // Lets the question close first, or this message wouldn't show.
            try? await Task.sleep(for: .seconds(0.4))
            problem = message
        } else {
            dismiss()
        }
    }
}

// Adds what's on a receipt: pick how many of each, and what one cost.
private struct RestockSheet: View {
    let store: String
    let stock: [StockItem]?
    let failed: Bool
    let load: @MainActor () async -> Void
    let change: @MainActor (String, [String: Any]) async -> String?
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var adding: [String: Int] = [:]
    @State private var prices: [String: String] = [:]
    @State private var saving = false
    @State private var problem = ""

    private var chosen: [StockItem] { (stock ?? []).filter { adding[$0.id, default: 0] > 0 } }

    private func price(_ item: StockItem) -> Binding<String> {
        Binding(get: { prices[item.id] ?? "" }, set: { prices[item.id] = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("New item") { StockEditor(item: nil, store: store, change: change, delete: nil) }
                } footer: {
                    Text("For something that isn't in your inventory yet.")
                }
                Section("How many did you buy?") {
                    if stock == nil {
                        Text(failed ? "Your inventory didn't load. Close this and try again." : "Loading your inventory...")
                            .foregroundStyle(failed ? .brandPink : .brandMuted)
                    } else if stock?.isEmpty == true {
                        Text("Your inventory is empty. Tap New item to start.").foregroundStyle(.brandMuted)
                    }
                    ForEach((stock ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { item in
                        VStack(alignment: .leading) {
                            Stepper(
                                "\(item.name): \(adding[item.id, default: 0])",
                                value: Binding(get: { adding[item.id, default: 0] }, set: { adding[item.id] = $0 }),
                                in: 0...999
                            )
                            if adding[item.id, default: 0] > 0 {
                                TextField(
                                    item.priceCents.map { "Price for one (last time \(money($0)))" } ?? "Price for one (optional)",
                                    text: price(item)
                                )
                                .keyboardType(.decimalPad)
                                if unreadable(prices[item.id] ?? "") {
                                    Text("Enter the price as a number, like 12.50.").font(.caption).foregroundStyle(.brandPink)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add to inventory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(chosen.isEmpty ? "Done" : "Cancel") {
                        if chosen.isEmpty { onDone() }
                        dismiss()
                    }
                    .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || chosen.isEmpty || chosen.contains { unreadable(prices[$0.id] ?? "") })
                }
            }
            .alert("Not everything saved", isPresented: Binding(get: { !problem.isEmpty }, set: { if !$0 { problem = "" } })) {
                Button("OK") {}
            } message: {
                Text(problem)
            }
            .task { await load() }
        }
        .tint(.brandPink)
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        for item in chosen {
            var set: [String: Any] = [:]
            if !store.isEmpty { set["store"] = String(store.prefix(80)) }
            if let cost = dollars(prices[item.id] ?? "") { set["priceCents"] = Int((cost * 100).rounded()) }
            if let message = await change(item.id, ["add": adding[item.id, default: 0], "set": set]) {
                problem = "\(item.name): \(message) Check its count before you try again."
                return
            }
            // Saved ones go back to zero, so trying again can't add them twice.
            adding[item.id] = 0
            prices[item.id] = nil
        }
        onDone()
        dismiss()
    }
}

private struct ReceiptPhotoSheet: View {
    let entry: ReceiptLogEntry
    let loadPhoto: @MainActor (ReceiptLogEntry) async -> UIImage?
    @State private var photo: UIImage?
    @State private var failed = false
    @State private var zoomed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.brandBg.ignoresSafeArea())
                .navigationTitle(entry.vendor)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    if let photo {
                        ToolbarItem(placement: .primaryAction) {
                            let image = Image(uiImage: photo)
                            ShareLink(item: image, preview: SharePreview(entry.vendor, image: image))
                        }
                    }
                }
        }
        .tint(.brandPink)
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if let photo {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width * (zoomed ? 2.5 : 1))
                        .onTapGesture(count: 2) { withAnimation { zoomed.toggle() } }
                        .accessibilityLabel("Receipt photo from \(entry.vendor)")
                }
            }
        } else if failed {
            VStack(spacing: 12) {
                Text("Couldn't load this photo.").foregroundStyle(.brandText)
                Button("Try again") { Task { await load() } }
                    .brandGlassButton()
            }
        } else {
            ProgressView()
        }
    }

    private func load() async {
        failed = false
        guard let image = await loadPhoto(entry) else {
            failed = true
            return
        }
        photo = image
    }
}

private struct ReceiptEditSheet: View {
    @State var entry: ReceiptLogEntry
    let onSave: (ReceiptLogEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Receipt Details") {
                    TextField("Vendor", text: $entry.vendor)
                    TextField("Total (USD)", text: $entry.total)
                        .keyboardType(.decimalPad)
                    TextField("Tax Paid (USD)", text: $entry.taxPaid)
                        .keyboardType(.decimalPad)
                    Picker("Category", selection: $entry.category) {
                        Text("Supplies").tag("supplies")
                        Text("Equipment").tag("equipment")
                        Text("Retail").tag("retail")
                        Text("Overhead").tag("overhead")
                    }
                    Toggle("No sales tax charged", isOn: $entry.needsUseTaxReview)
                        .tint(.brandPink)
                }
            }
            .tint(.brandPink)
            .navigationTitle("Edit Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(entry)
                        dismiss()
                    }
                    .disabled(unreadable(entry.total) || unreadable(entry.taxPaid))
                }
            }
        }
    }
}

// MARK: - Website traffic

private struct Traffic: Decodable {
    struct Hour: Decodable { let at: String; let count: Int }
    struct Place: Decodable, Identifiable, Sendable {
        let code: String
        let name: String
        let lat: Double?
        let lon: Double?
        let requests: Int
        let checks: Int
        var id: String { code }
    }
    let requests: Int
    let checks: Int
    let errors: Int
    let speedMs: Int
    let hours: [Hour]
    let places: [Place]
}

// The land as dots, from Natural Earth's public domain map. Each row is 2 degrees of latitude,
// written as hex, where a 1 is land. Rows get shorter toward the poles so the dots stay even.
private enum Land {
    struct Dot: Sendable { let sinLat, cosLat, sinLon, cosLon: Double }

    static let dots: [Dot] = {
        var found: [Dot] = []
        for (row, hex) in rows.split(separator: " ").enumerated() {
            let lat = Double(-56 + 2 * row) * .pi / 180
            let count = Int((180 * cos(lat)).rounded())
            let digits = hex.compactMap(\.hexDigitValue)
            for i in 0..<count where i / 4 < digits.count && digits[i / 4] >> (3 - i % 4) & 1 == 1 {
                let lon = (-180 + (Double(i) + 0.5) * 360 / Double(count)) * .pi / 180
                found.append(Dot(sinLat: sin(lat), cosLat: cos(lat), sinLon: sin(lon), cosLon: cos(lon)))
            }
        }
        return found
    }()

    private static let rows = """
    00000000000000000000000000 000000018000000000000000000 00000000c0000000000000000000 00000000300000000000000000000 000000001c00000000000000000000 \
    000000000e00000000000000000000c0 000000000380000000000000000000040 0000000001e00000000000000000004010 00000000007800000000000000000000008 \
    00000000003f000000000000000000038008 00000000001fc00000000000000000003c010 000000000007f00000003000000000303f8000 \
    000000000003fc0000000f8000000003e7f8000 000000000001ff00000007e000000000ffff000 000000000000ffc0000003fc000000003fffe000 \
    0000000000007fe0000000ff000000000ffffc000 0000000000003ff80000007fc300000003fffe000 0000000000001fff0000003ff0c00000007fff8080 \
    0000000000000fffc000001ff8600000000fffc0000 0000000000000fffe000001ffe3800000000ffe0000 0000000000001ffff000000fffcc000000003f300000 \
    0000000000003ffff8000007ffe10000000001c80000 0000000000003ffffc000001fff00000000000640000 0000000000003ffffe000001fff000000000140040000 \
    0000000000003fffff000001fff000000001c00740000 0000000000007fffff000000fff8000000020003ea000 0000000000007ffffe000000fffc00000006100fc2000 \
    0000000000003ffff0000001fffe0000000c720b00000 0000000000003fff80000001fffe0000000c780000000 0000000000001fff80000001ffff8000001c380000000 \
    0000000000001fff00000003ffffc000002c180000000 0000000000001ff800000fcfffffc0004010110000000 0000000000003ff000001fffffffc0008020070000000 \
    0000000000031bc000007fffffff80020008000000000 00000000000200000000fffffff8000600b800000000 00000000001e00000001fffffffe000c01f830000000 \
    0000000000f000000001ffffff9f00380fe080000000 0000000007f090000003ffffff7f00f83f010000000 001000001e2080000007fffffdff01f8fc800000000 \
    004000003c0a0000000ffffffbfe0ffbff00000000 0000000178000000001fffffdff07fffff0000000 00000002f8080000003fffff7f1ffffffe0000000 \
    00000007f8100000003ffffffbfffffff8000000 00000007fe200000003fffffffffffffe000000 0000001fffc0000000ffe61fffffffff0000000 \
    0000007fffc0000000fe007ffffffff0600000 000000ffffc00000007800ffffffffccc0000 000001ffff8000000e097fcffffffcc20000 000007ffff8000003885ff7fffffec00000 \
    000007ffff800000f3b919ffffffe10000 00000fffff000000ebe19fffffff98000 00001fffff400003ffae7ffffffc0000 00003ffffcc0001ffffffffffff000 \
    00007ffff900003ffffffffffe000 0000fffdfc000b7ffffffffff000 0001fffbf00028fffffffff8100 0407ffc7800042ffffffff8300 020ffe1e000213fffffff840 \
    1f7ff8300003cffffffff40 1ffff081000efffffffff0 0ffff48e1037fffffffe dfffe738c1f7ffffff8 9ff5d8f00f9fffffe 1c9ee3e0301fffe8 00bb1f0008ff20 \
    00807c0007000 0041f004700 00bf000000 01bc4100 03e0000 00000
    """
}

// Where a spot on the earth lands on screen. depth is above 0 on the side facing you.
private struct GlobeProjection {
    let center: CGPoint
    let radius: Double
    private let sinLat, cosLat, sinLon, cosLon: Double

    init(lat: Double, lon: Double, size: CGSize) {
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        radius = min(size.width, size.height) / 2 - 8
        sinLat = sin(lat * .pi / 180)
        cosLat = cos(lat * .pi / 180)
        sinLon = sin(lon * .pi / 180)
        cosLon = cos(lon * .pi / 180)
    }

    func point(_ dot: Land.Dot) -> (at: CGPoint, depth: Double) {
        let across = dot.sinLon * cosLon - dot.cosLon * sinLon
        let toward = dot.cosLon * cosLon + dot.sinLon * sinLon
        let x = dot.cosLat * across
        let y = cosLat * dot.sinLat - sinLat * dot.cosLat * toward
        let depth = sinLat * dot.sinLat + cosLat * dot.cosLat * toward
        return (CGPoint(x: center.x + radius * x, y: center.y - radius * y), depth)
    }

    func point(lat: Double, lon: Double) -> (at: CGPoint, depth: Double) {
        let a = lat * .pi / 180, o = lon * .pi / 180
        return point(Land.Dot(sinLat: sin(a), cosLat: cos(a), sinLon: sin(o), cosLon: cos(o)))
    }
}

private struct GlobeCanvas: View, Animatable {
    var lat: Double
    var lon: Double
    let places: [Traffic.Place]
    let selected: String?

    // Lets SwiftUI turn the globe smoothly instead of jumping.
    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(lat, lon) }
        set {
            lat = newValue.first
            lon = newValue.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let globe = GlobeProjection(lat: lat, lon: lon, size: size)
            let edge = CGRect(
                x: globe.center.x - globe.radius, y: globe.center.y - globe.radius,
                width: globe.radius * 2, height: globe.radius * 2
            )
            context.fill(Path(ellipseIn: edge), with: .color(.brandBg))
            context.stroke(Path(ellipseIn: edge), with: .color(.brandBorder), lineWidth: 1)

            // Three shades, brighter toward the middle, so it looks round.
            var shades = [Path(), Path(), Path()]
            let dot = max(1.4, globe.radius / 105)
            for spot in Land.dots {
                let (at, depth) = globe.point(spot)
                guard depth > 0 else { continue }
                shades[min(2, Int(depth * 3))].addEllipse(in: CGRect(x: at.x - dot / 2, y: at.y - dot / 2, width: dot, height: dot))
            }
            for (path, strength) in zip(shades, [0.28, 0.5, 0.72]) {
                context.fill(path, with: .color(.brandPink.opacity(strength)))
            }

            for place in places where place.code != selected { draw(place, on: globe, in: context) }
            if let place = places.first(where: { $0.code == selected }) { draw(place, on: globe, in: context) }
        }
    }

    private func draw(_ place: Traffic.Place, on globe: GlobeProjection, in context: GraphicsContext) {
        guard let placeLat = place.lat, let placeLon = place.lon else { return }
        let (at, depth) = globe.point(lat: placeLat, lon: placeLon)
        guard depth > 0 else { return }
        func circle(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)) }
        let isSelected = place.code == selected
        if isSelected { context.fill(circle(11), with: .color(.brandPink.opacity(0.35))) }
        context.fill(circle(isSelected ? 5.5 : 4), with: .color(isSelected ? .brandPink : .brandText))
        guard isSelected else { return }

        let label = context.resolve(Text(place.name).font(.caption.weight(.semibold)).foregroundStyle(Color.brandText))
        let text = label.measure(in: CGSize(width: 240, height: 40))
        // Above the dot, or below it near the top, and never off the sides.
        let half = text.width / 2 + 10
        let x = min(max(at.x, half), max(half, globe.center.x * 2 - half))
        let y = at.y - 32 < text.height ? at.y + 30 : at.y - 30
        let box = CGRect(x: x - half, y: y - text.height / 2 - 6, width: half * 2, height: text.height + 12)
        context.fill(Path(roundedRect: box, cornerRadius: 8), with: .color(.brandSurfaceElevated))
        context.stroke(Path(roundedRect: box, cornerRadius: 8), with: .color(.brandBorder), lineWidth: 1)
        context.draw(label, at: CGPoint(x: x, y: y))
    }
}

// Drag to turn it, or tap a dot. Picking a place in the list turns it there.
private struct GlobeView: View {
    let places: [Traffic.Place]
    @Binding var selected: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lat = 35.0
    @State private var lon = -105.0
    @State private var start: (lat: Double, lon: Double)?

    var body: some View {
        GeometryReader { box in
            let radius = max(1, min(box.size.width, box.size.height) / 2 - 8)
            GlobeCanvas(lat: lat, lon: lon, places: places, selected: selected)
                .contentShape(Circle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { drag in
                            let from = start ?? (lat, lon)
                            start = from
                            turn(from, drag.translation, radius)
                        }
                        .onEnded { drag in
                            let from = start ?? (lat, lon)
                            start = nil
                            // Keeps gliding a little after you let go.
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) {
                                turn(from, drag.predictedEndTranslation, radius)
                            }
                        }
                )
                .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                    if let code = nearest(to: tap.location, in: box.size) { selected = code }
                })
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: selected) { _, code in
            guard let place = places.first(where: { $0.code == code }), let toLat = place.lat, let toLon = place.lon else { return }
            // The short way around.
            let around = (toLon - lon).remainder(dividingBy: 360)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9)) {
                lat = min(max(toLat - 8, -70), 70)
                lon += around
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Globe showing where requests came in. The wheel below has the same places.")
    }

    private func turn(_ from: (lat: Double, lon: Double), _ moved: CGSize, _ radius: Double) {
        let degrees = 180 / .pi / radius
        lat = min(max(from.lat + moved.height * degrees, -80), 80)
        lon = from.lon - moved.width * degrees
    }

    private func nearest(to tap: CGPoint, in size: CGSize) -> String? {
        let globe = GlobeProjection(lat: lat, lon: lon, size: size)
        let near = places.compactMap { place -> (code: String, away: Double)? in
            guard let placeLat = place.lat, let placeLon = place.lon else { return nil }
            let (at, depth) = globe.point(lat: placeLat, lon: placeLon)
            let away = Double(hypot(at.x - tap.x, at.y - tap.y))
            return depth > 0 && away < 30 ? (code: place.code, away: away) : nil
        }
        return near.min { $0.away < $1.away }?.code
    }
}

private struct TrafficView: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    @State private var days = 1
    @State private var traffic: Traffic?
    @State private var problem = ""
    @State private var needsKey = false
    @State private var loading = false
    @State private var selected: String?

    private struct Bar: Identifiable {
        let at: Date
        let count: Int
        var id: Date { at }
    }

    // One bar an hour for a day, one bar a day for longer.
    private var bars: [Bar] {
        let parser = ISO8601DateFormatter()
        var totals: [Date: Int] = [:]
        for hour in traffic?.hours ?? [] {
            guard let at = parser.date(from: hour.at) else { continue }
            totals[days == 1 ? at : Calendar.current.startOfDay(for: at), default: 0] += hour.count
        }
        return totals.map { Bar(at: $0.key, count: $0.value) }.sorted { $0.at < $1.at }
    }

    var body: some View {
        ScrollView {
            Columns {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Time", selection: $days) {
                        Text("24 hours").tag(1)
                        Text("7 days").tag(7)
                        Text("30 days").tag(30)
                    }
                    .pickerStyle(.segmented)
                    if needsKey { setup }
                    if !problem.isEmpty { Text(problem).font(.subheadline).foregroundStyle(.brandPink) }
                    if let traffic {
                        numbers(traffic)
                        card("Requests over time") { chart }
                    } else if loading {
                        ProgressView().tint(.brandPink).frame(maxWidth: .infinity).padding(40)
                    }
                }
            } right: {
                if let traffic {
                    card("Where they came in") {
                        // As tall as 80% of the width, so the globe is 80% of full size.
                        Color.clear
                            .aspectRatio(1.25, contentMode: .fit)
                            .overlay { GlobeView(places: traffic.places, selected: $selected) }
                        wheel(traffic.places)
                        Text("This is the Cloudflare building each request went through, usually the one closest to the person. Your site's own check runs from anywhere in the world.")
                            .font(.caption).foregroundStyle(.brandMuted)
                    }
                }
            }
            .padding(16)
        }
        .background(Color.brandBg.ignoresSafeArea())
        .navigationTitle("Website traffic")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: days) { await load() }
    }

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(.brandText)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.brandBorder, lineWidth: 1))
    }

    private func number(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.bold()).foregroundStyle(.brandPink).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.brandMuted)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func numbers(_ traffic: Traffic) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                number("Requests", traffic.requests.formatted())
                number("Errors", traffic.errors.formatted())
            }
            HStack(spacing: 10) {
                number("Usual speed", "\(traffic.speedMs.formatted()) ms")
                number("Site's own checks", traffic.checks.formatted())
            }
            Text("Requests include visitors, your app and Stripe. One visit can be several requests.")
                .font(.caption).foregroundStyle(.brandMuted)
        }
    }

    private var chart: some View {
        Chart(bars) { bar in
            BarMark(
                x: .value("Time", bar.at, unit: days == 1 ? .hour : .day),
                y: .value("Requests", bar.count)
            )
            .foregroundStyle(Color.brandPink)
            .cornerRadius(3)
        }
        .chartXAxis {
            AxisMarks(preset: .aligned, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.brandBorder)
                AxisValueLabel(format: days == 1 ? .dateTime.hour() : .dateTime.month().day()).foregroundStyle(Color.brandMuted)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.brandBorder)
                AxisValueLabel().foregroundStyle(Color.brandMuted)
            }
        }
        .frame(height: 180)
    }

    // About four places high. The globe turns to whichever one it stops on.
    private func wheel(_ places: [Traffic.Place]) -> some View {
        VStack(spacing: 4) {
            Picker("Place", selection: $selected) {
                ForEach(places) { place in
                    HStack {
                        Text(place.name).lineLimit(1)
                        Spacer()
                        Text(place.requests > 0 ? place.requests.formatted() : checksText(place.checks))
                            .foregroundStyle(place.requests > 0 ? .brandPink : .brandMuted)
                            .monospacedDigit()
                    }
                    .font(.body)
                    .foregroundStyle(.brandText)
                    .padding(.horizontal, 12)
                    .tag(Optional(place.code))
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(height: 140)
            .clipped()

            if let place = places.first(where: { $0.code == selected }) {
                Text("\(place.requests.formatted()) request\(place.requests == 1 ? "" : "s"), \(checksText(place.checks))")
                    .font(.subheadline).foregroundStyle(.brandMuted)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func checksText(_ count: Int) -> String {
        "\(count.formatted()) site check\(count == 1 ? "" : "s")"
    }

    private var setup: some View {
        card("Connect it once") {
            Text("""
            Cloudflare needs a key that can only read these numbers.

            1. On dash.cloudflare.com, open your profile, then API Tokens.
            2. Create Token, then Create Custom Token.
            3. Under Permissions pick Account, Account Analytics, Read.
            4. Create it and copy the key.
            5. Open your website's Worker, then Settings. Under Variables and Secrets, add a Secret named CF_ANALYTICS_TOKEN and paste the key.
            6. Come back here and pull down to refresh.
            """)
            .font(.subheadline).foregroundStyle(.brandMuted)
            Button("Copy the name CF_ANALYTICS_TOKEN") { UIPasteboard.general.string = "CF_ANALYTICS_TOKEN" }
                .buttonStyle(.bordered).tint(.brandPink)
        }
    }

    private func load() async {
        struct Refused: Decodable { let needsKey: Bool? }
        let asked = days
        loading = true
        let reply = await api("/admin/traffic?days=\(asked)", "GET", nil)
        // You may have picked another range while this loaded.
        guard asked == days, !Task.isCancelled else { return }
        loading = false
        let body = Data(reply.body.utf8)
        if reply.status == 200, let latest = try? JSONDecoder().decode(Traffic.self, from: body) {
            // The wheel always rests on a place, so start on the busiest one.
            if !latest.places.contains(where: { $0.code == selected }) { selected = latest.places.first?.code }
            traffic = latest
            needsKey = false
            problem = ""
            return
        }
        needsKey = (try? JSONDecoder().decode(Refused.self, from: body))?.needsKey == true
        traffic = nil // never show one range's numbers under another
        problem = needsKey ? "" : reply.status == 0 ? "No answer. Check your connection and pull down to try again." : problemText(reply.body)
    }
}

// This version, and a button for a newer one. The iPad isn't on the certificate's list, so only an iPhone can install it.
private struct VersionRow: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)

    private struct Build: Decodable { let version: String?; let install: String? }

    @State private var build: Build?
    @State private var failed = false

    private var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }

    private var update: (version: String, link: URL)? {
        guard !isPad, let build, let version = build.version, let link = build.install.flatMap({ URL(string: $0) }),
              version.compare(current, options: .numeric) == .orderedDescending else { return nil }
        return (version, link)
    }

    var body: some View {
        VStack(spacing: 8) {
            if let update {
                Button { Task { failed = !(await UIApplication.shared.open(update.link)) } } label: {
                    Text("Update to \(update.version)")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(.brandPink)
                Text(failed ? "The update didn't open. Use the install link instead." : "Tap Install when your iPhone asks, then go to your Home Screen to see it finish.")
                    .foregroundStyle(failed ? .brandPink : .brandMuted)
                    .multilineTextAlignment(.center)
            }
            Text("Version \(current)").foregroundStyle(.brandMuted)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity)
        .task { await check() }
        .reloadOnReturn { await check() }
    }

    private func check() async {
        let reply = await api("/admin/app-build", "GET", nil)
        if let latest = try? JSONDecoder().decode(Build.self, from: Data(reply.body.utf8)), reply.status == 200 { build = latest }
    }
}

private struct OpsTab: View {
    let api: @MainActor (String, String, [String: Any]?) async -> (status: Int, body: String)
    @Binding var workerBaseURL: String
    @Binding var tokenInput: String
    let statusMessage: String
    let onSaveToken: () -> Void

    @State private var showToken = false
    @State private var tokenNote = ""

    private func pullToken() {
        dismissKeyboard()
        if let token = KeychainStore.load(), !token.isEmpty {
            tokenInput = token
            tokenNote = "This is the token this device is using."
        } else if let token = KeychainStore.load(fromICloud: true), !token.isEmpty {
            tokenInput = token
            tokenNote = "Found the token from your other device. Tap Save Token to Keychain to use it here."
        } else {
            tokenNote = "No token found on this device or in iCloud Keychain."
        }
    }

    // Clears itself from the clipboard, because this token opens everything.
    private func copyToken() {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: tokenInput]],
            options: [.expirationDate: Date().addingTimeInterval(120)]
        )
        tokenNote = "Copied for 2 minutes."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink {
                        WebsiteEditor(api: api)
                    } label: {
                        Label("Edit website", systemImage: "globe")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        WorkView(api: api)
                    } label: {
                        Label("My Work photos", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        CalendarSettings(api: api)
                    } label: {
                        Label("Calendar and hours", systemImage: "calendar")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        AddressSettings(api: api)
                    } label: {
                        Label("Address and texts", systemImage: "mappin.and.ellipse")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        RebookSettings(api: api)
                    } label: {
                        Label("Rebooking emails", systemImage: "envelope")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        PunchSettings(api: api)
                    } label: {
                        Label("Punch cards", systemImage: "circle.grid.3x3")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    NavigationLink {
                        TrafficView(api: api)
                    } label: {
                        Label("Website traffic", systemImage: "chart.bar.xaxis")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .brandGlassRow()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Cloudflare Worker Connection")
                            .font(.headline)
                            .foregroundStyle(.brandText)

                        TextField("Worker Base URL", text: $workerBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        HStack(spacing: 12) {
                            Group {
                                if showToken {
                                    TextField("Paste Worker Admin Token", text: $tokenInput)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                } else {
                                    SecureField("Paste Worker Admin Token", text: $tokenInput)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            if !tokenInput.isEmpty {
                                Button(showToken ? "Hide token" : "Show token", systemImage: showToken ? "eye.slash" : "eye") {
                                    showToken.toggle()
                                }
                                Button("Copy token", systemImage: "doc.on.doc", action: copyToken)
                            }
                        }
                        .labelStyle(.iconOnly)

                        Button(action: onSaveToken) {
                            Text("Save Token to Keychain")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .foregroundStyle(.brandBg)
                        }
                        .brandProminentButton()
                        .tint(.brandPink)
                        .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button(action: pullToken) {
                            Text("Get Token from Keychain")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .tint(.brandPink)

                        if !tokenNote.isEmpty {
                            Text(tokenNote).font(.footnote).foregroundStyle(.brandMuted)
                        }

                        // Other screens point here when something goes wrong.
                        Text("Last message: \(statusMessage)").font(.footnote).foregroundStyle(.brandMuted)
                    }
                    .padding()
                    .background(Color.brandSurface, in: RoundedRectangle(cornerRadius: 26))
                    .overlay(
                        RoundedRectangle(cornerRadius: 26)
                            .stroke(Color.brandBorder, lineWidth: 1)
                    )

                    VersionRow(api: api)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color.brandBg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Settings")
        }
    }
}

private struct CameraPickerView: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPickerView
        init(_ parent: CameraPickerView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.image = img
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// Keeps the app running for a moment after you leave it.
@MainActor private final class ExtraTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init() {
        task = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

// Versions before 0.52 kept receipts on the phone. This sends any the server doesn't have yet,
// and deletes each one from the phone only after the server has it.
@MainActor enum OldReceipts {
    static let key = "esthetics.receipt.logs.v1"

    struct Waiting {
        var entry: ReceiptLogEntry
        let photo: Data?
    }

    private(set) static var waiting: [Waiting] = {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        // Unreadable means leave it be, in case there's a receipt in there.
        guard let saved = try? JSONDecoder().decode([ReceiptLogEntry].self, from: data) else { return [] }
        let found = saved.compactMap { entry -> Waiting? in
            let photo = try? Data(contentsOf: file(entry.id))
            guard entry.pending == true || entry.serverId == nil || photo != nil else { return nil }
            var entry = entry
            entry.pending = true
            return Waiting(entry: entry, photo: photo)
        }
        keep(found.map(\.entry))
        return found
    }()

    static var photos: [UUID: Data] {
        Dictionary(waiting.compactMap { item in item.photo.map { (item.entry.id, $0) } }) { first, _ in first }
    }

    static func sent(_ id: UUID) {
        // Or a second window on the iPad would send it again.
        waiting.removeAll { $0.entry.id == id }
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode([ReceiptLogEntry].self, from: data) else { return }
        try? FileManager.default.removeItem(at: file(id))
        keep(saved.filter { $0.id != id })
    }

    private static func keep(_ entries: [ReceiptLogEntry]) {
        if entries.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func file(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "receipt-\(id.uuidString).jpg")
    }
}

// Covers the app when you leave it, so the picture iOS saves for the app switcher shows no client info.
// It's a window of its own, so it also covers anything open on top, like a client's file.
@MainActor final class PrivacyCover: NSObject {
    static let shared = PrivacyCover()
    private var covers: [ObjectIdentifier: UIWindow] = [:]

    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(cover), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(uncover), name: UIScene.willEnterForegroundNotification, object: nil)
    }

    @objc private func cover(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene else { return }
        let screen = UIViewController()
        screen.view.backgroundColor = UIColor(Color.brandBg)
        let name = UILabel()
        name.text = "Esthetics Admin"
        name.font = .preferredFont(forTextStyle: .title2)
        name.textColor = UIColor(Color.brandPink)
        name.translatesAutoresizingMaskIntoConstraints = false
        screen.view.addSubview(name)
        NSLayoutConstraint.activate([
            name.centerXAnchor.constraint(equalTo: screen.view.centerXAnchor),
            name.centerYAnchor.constraint(equalTo: screen.view.centerYAnchor)
        ])
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = screen
        window.isHidden = false
        window.layoutIfNeeded()
        covers[ObjectIdentifier(scene)] = window
    }

    @objc private func uncover(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene else { return }
        covers.removeValue(forKey: ObjectIdentifier(scene))?.isHidden = true
    }
}

enum KeychainStore {
    private static let service = "esthetics.admin.worker"
    private static let account = "admin_token"

    private static func item(iCloud: Bool, account: String = KeychainStore.account) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: iCloud
        ]
    }

    private static func write(_ value: String, iCloud: Bool, account: String = KeychainStore.account) -> Bool {
        let query = item(iCloud: iCloud, account: account)
        let change: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, change as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(change) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    // The iCloud copy lets your other device find it. Only this device's copy has to work.
    static func save(_ value: String) -> Bool {
        _ = write(value, iCloud: true)
        return write(value, iCloud: false)
    }

    // Your website's address, only saved if you change it in Settings.
    static var address: String {
        get {
            // Older addresses, from before the website had its own domain
            guard let saved = read(item(iCloud: false, account: "address")), !saved.contains(".workers.dev") else { return defaultWorkerURL }
            return saved
        }
        set {
            if newValue.isEmpty || newValue == defaultWorkerURL {
                SecItemDelete(item(iCloud: false, account: "address") as CFDictionary)
            } else {
                _ = write(newValue, iCloud: false, account: "address")
            }
        }
    }

    // Supply reminders on or off, for this device only
    static var supplyReminders: Bool {
        get { read(item(iCloud: false, account: "supplyReminders")) == "on" }
        set {
            if newValue {
                _ = write("on", iCloud: false, account: "supplyReminders")
            } else {
                SecItemDelete(item(iCloud: false, account: "supplyReminders") as CFDictionary)
            }
        }
    }

    static func load(fromICloud: Bool = false) -> String? { read(item(iCloud: fromICloud)) }

    private static func read(_ item: [String: Any]) -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
