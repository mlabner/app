import AppIntents
import SwiftUI

// The actions this app adds to the Shortcuts app, Spotlight and Siri.
// None of them charge, refund or delete anything.

// Asks the open app to show the receipt camera.
@MainActor @Observable final class ShortcutRequests {
    static let shared = ShortcutRequests()
    var openCamera = false
    var openInventory = false // from tapping a supply reminder
}

extension Notification.Name {
    // Sent with "closed" and "hidden", so an open Website screen can't publish the old switches.
    static let servicesChanged = Notification.Name("servicesChanged")
}

private struct ShortcutProblem: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

@MainActor private func callWebsite(_ path: String, _ method: String = "GET", body: [String: Any]? = nil, wait: TimeInterval = 9) async throws -> Data {
    guard UIApplication.shared.isProtectedDataAvailable else {
        throw ShortcutProblem(message: "Unlock your device and try again.")
    }
    guard let token = KeychainStore.load(), !token.isEmpty else {
        throw ShortcutProblem(message: "Open Esthetics Admin and save your token in Settings first.")
    }
    guard let base = workerBase(KeychainStore.address),
          let url = URL(string: base + path) else {
        throw ShortcutProblem(message: "The website address in Settings isn't right.")
    }
    var request = URLRequest(url: url, timeoutInterval: wait)
    request.httpMethod = method
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    guard let (data, response) = try? await privateSession.data(for: request) else {
        throw ShortcutProblem(message: method == "PUT"
            ? "There was no answer, so it may or may not have changed. Check your website."
            : "There was no answer. Check your connection and try again.")
    }
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw ShortcutProblem(message: "That didn't work. Open Esthetics Admin to check.")
    }
    return data
}

private struct Schedule {
    let expected: [BookingItem] // no unfinished bookings and no no-shows
    let unconfirmedToday: Int
    let filesSynced: Bool
}

@MainActor private func loadSchedule() async throws -> Schedule {
    let data = try await callWebsite("/admin/bookings/recent?limit=100")
    guard let reply = try? JSONDecoder().decode(BookingsResponse.self, from: data) else {
        throw ShortcutProblem(message: "Your bookings didn't load. Try again.")
    }
    return Schedule(
        expected: reply.bookings
            .filter { $0.pending != true && $0.absent != true }
            .sorted { $0.startTime < $1.startTime },
        unconfirmedToday: reply.bookings.filter { $0.pending == true && Calendar.current.isDateInToday($0.startTime) }.count,
        filesSynced: reply.clientFilesSynced != false
    )
}

struct TodaysBookingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's bookings"
    static let description = IntentDescription("Tells you who's coming today and when.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let schedule = try await loadSchedule()
        let today = schedule.expected.filter { Calendar.current.isDateInToday($0.startTime) }
        let lines = today.map {
            "\($0.startTime.formatted(date: .omitted, time: .shortened)): \($0.clientName ?? "No name"), \($0.services)"
        }
        let count = today.count == 1 ? "1 booking today." : "\(today.count) bookings today."
        let waiting = schedule.unconfirmedToday
        let more = waiting == 0 ? [] : ["\(waiting) more \(waiting == 1 ? "isn't" : "aren't") confirmed yet."]
        let text = ((today.isEmpty ? ["Nothing booked today."] : [count] + lines) + more).joined(separator: "\n")
        return .result(value: text, dialog: "\(text)")
    }
}

struct NextClientIntent: AppIntent {
    static let title: LocalizedStringResource = "Next client"
    static let description = IntentDescription("Tells you your next client's name, service, time and allergies.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    private struct File: Decodable { let allergies: String }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Stays on the current client for 30 minutes after their start time, like the Today tab.
        let schedule = try await loadSchedule()
        guard let next = schedule.expected.first(where: { $0.startTime > Date().addingTimeInterval(-30 * 60) }) else {
            return .result(value: "No clients coming up.", dialog: "No clients coming up.")
        }
        let time = next.startTime.formatted(date: .omitted, time: .shortened)
        let day = Calendar.current.isDateInToday(next.startTime) ? "today"
            : next.startTime.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let text = "\(next.clientName ?? "No name"), \(next.services), \(day) at \(time). \(await allergies(next))"
            + (schedule.filesSynced ? "" : " Answers from new bookings may not be in client files yet, so check the booking too.")
        return .result(value: text, dialog: "\(text)")
    }

    // Never sounds like "no allergies" when they just couldn't be checked.
    @MainActor private func allergies(_ booking: BookingItem) async -> String {
        let failed = "Their allergies didn't load, so check their client file."
        let list = [["uid": booking.uid, "name": booking.clientName ?? "", "email": booking.email ?? "", "title": booking.title]]
        guard let day = try? await callWebsite("/admin/day", "POST", body: ["bookings": list]),
              let status = try? JSONDecoder().decode(DayReply.self, from: day).results.first else { return failed }
        guard let id = status.clientId else { return "They don't have a client file, so ask about allergies." }
        guard let data = try? await callWebsite("/admin/clients/\(id)"),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return failed }
        let noted = file.allergies.trimmingCharacters(in: .whitespacesAndNewlines)
        return noted.isEmpty ? "No allergies written in their file." : "Allergies: \(noted)"
    }
}

struct AddReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a receipt"
    static let description = IntentDescription("Opens the receipt camera.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        // Something open could have unsaved changes or be waiting for a signature.
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        if windows.contains(where: { $0.rootViewController?.presentedViewController != nil }) {
            throw ShortcutProblem(message: "Close the screen that's open in the app first, so nothing is lost.")
        }
        ShortcutRequests.shared.openCamera = true
        return .result()
    }
}

enum ServicesChoice: String, AppEnum {
    case on, off
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "On or off"
    static let caseDisplayRepresentations: [ServicesChoice: DisplayRepresentation] = [.on: "On", .off: "Off"]
}

private func listed(_ names: [String]) -> String {
    names.count > 6 ? "\(names.count) services" : names.formatted(.list(type: .and))
}

private func isAre(_ names: [String]) -> String { names.count == 1 ? "is" : "are" }

private struct WebsiteServices {
    var site: [String: Any]
    let names: [String] // in the order they're on the website
    let hidden: Set<String>
    let closed: Bool

    @MainActor static func load() async throws -> WebsiteServices {
        let data = try await callWebsite("/admin/site")
        guard let site = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hidden = site["hidden"] as? [String], let services = site["services"] as? [[String: Any]] else {
            throw ShortcutProblem(message: "Your website settings didn't load, so nothing changed.")
        }
        var seen = Set<String>()
        let names = services.compactMap { $0["name"] as? String }.filter { seen.insert($0).inserted }
        return WebsiteServices(site: site, names: names, hidden: Set(hidden), closed: site["closed"] as? Bool ?? false)
    }

    // Everything else on the website goes back exactly as it was.
    @MainActor func save(closed: Bool, hidden: Set<String>) async throws {
        var body = site
        body["services"] = nil
        body["closed"] = closed
        body["hidden"] = Array(hidden)
        _ = try await callWebsite("/admin/site", "PUT", body: body, wait: 15)
        NotificationCenter.default.post(name: .servicesChanged, object: nil, userInfo: ["closed": closed, "hidden": Array(hidden)])
    }
}

// Off keeps each service's own switch, so the ones that were already off stay off when you reopen.
// Turning everything on while booking is already open turns those on too.
@MainActor private func switchAll(_ choice: ServicesChoice) async throws -> String {
    let now = try await WebsiteServices.load()
    if choice == .off {
        try await now.save(closed: true, hidden: now.hidden)
        return "All services are off. Nobody can book until you turn them back on."
    }
    guard now.closed else {
        try await now.save(closed: false, hidden: [])
        return "All services are on."
    }
    try await now.save(closed: false, hidden: now.hidden)
    let stillOff = now.names.filter(now.hidden.contains)
    return stillOff.isEmpty
        ? "All services are back on."
        : "Services are back on. \(listed(stillOff)) \(isAre(stillOff)) still off, like before. Run this again to turn everything on."
}

@MainActor private func switchSome(_ picked: [String], _ choice: ServicesChoice) async throws -> String {
    let now = try await WebsiteServices.load()
    let missing = picked.filter { !now.names.contains($0) }
    guard missing.isEmpty else {
        throw ShortcutProblem(message: "\(listed(missing)) \(isAre(missing)) not on your website anymore, so nothing changed. Pick your services again.")
    }
    let chosen = now.names.filter(picked.contains)
    if choice == .off {
        try await now.save(closed: now.closed, hidden: now.hidden.union(chosen))
        return "\(listed(chosen)) \(isAre(chosen)) off." + (now.closed ? " All services are off right now too." : "")
    }
    guard now.closed else {
        try await now.save(closed: false, hidden: now.hidden.subtracting(chosen))
        return "\(listed(chosen)) \(isAre(chosen)) on."
    }
    // Everything was off, so only the picked ones come back.
    try await now.save(closed: false, hidden: Set(now.names).subtracting(chosen))
    let added = (now.site["added"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
    return "\(listed(chosen)) \(isAre(chosen)) on, and the rest are still off."
        + (added.isEmpty ? "" : " Services you added yourself show too: \(listed(added)).")
}

struct AllServicesIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn all services on or off"
    static let description = IntentDescription("Shows or hides every service on your website. Bookings you already have stay.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static var parameterSummary: some ParameterSummary { Summary("Turn all services \(\.$choice)") }

    @Parameter(title: "On or off", requestValueDialog: "Turn all services on or off?")
    var choice: ServicesChoice

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try await switchAll(choice)
        return .result(dialog: "\(text)")
    }
}

struct ServiceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Service"
    static let defaultQuery = ServiceQuery()
    static let all = ServiceEntity(id: "All services")

    let id: String // the service's name on the website
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct ServiceQuery: EntityStringQuery {
    // Names are checked against the website when the action runs.
    func entities(for identifiers: [String]) async throws -> [ServiceEntity] {
        identifiers.map { ServiceEntity(id: $0) }
    }

    func suggestedEntities() async throws -> [ServiceEntity] { try await choices() }

    func entities(matching string: String) async throws -> [ServiceEntity] {
        try await choices().filter { $0.id.localizedCaseInsensitiveContains(string) }
    }

    @MainActor private func choices() async throws -> [ServiceEntity] {
        [.all] + (try await WebsiteServices.load().names.map { ServiceEntity(id: $0) })
    }
}

struct ChooseServicesIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn chosen services on or off"
    static let description = IntentDescription("Shows or hides the services you pick on your website. Pick All services to change every one. Bookings you already have stay.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static var parameterSummary: some ParameterSummary { Summary("Turn \(\.$services) \(\.$choice)") }

    @Parameter(title: "Services", requestValueDialog: "Which services?")
    var services: [ServiceEntity]

    @Parameter(title: "On or off", requestValueDialog: "Turn them on or off?")
    var choice: ServicesChoice

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let picked = services.map(\.id)
        guard !picked.isEmpty else { throw ShortcutProblem(message: "Pick at least one service.") }
        let text = picked.contains(ServiceEntity.all.id) ? try await switchAll(choice) : try await switchSome(picked, choice)
        return .result(dialog: "\(text)")
    }
}

struct EstheticsShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .pink

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TodaysBookingsIntent(), phrases: [
            "Today's bookings in \(.applicationName)",
            "Who's booked today in \(.applicationName)"
        ], shortTitle: "Today's bookings", systemImageName: "sun.max")
        AppShortcut(intent: NextClientIntent(), phrases: [
            "Next client in \(.applicationName)",
            "Who's my next client in \(.applicationName)"
        ], shortTitle: "Next client", systemImageName: "person")
        AppShortcut(intent: AddReceiptIntent(), phrases: [
            "Add a receipt in \(.applicationName)"
        ], shortTitle: "Add a receipt", systemImageName: "camera")
        AppShortcut(intent: AllServicesIntent(), phrases: [
            "Turn \(\.$choice) all services in \(.applicationName)",
            "Turn all services \(\.$choice) in \(.applicationName)"
        ], shortTitle: "All services", systemImageName: "power")
        AppShortcut(intent: ChooseServicesIntent(), phrases: [
            "Choose services in \(.applicationName)",
            "Turn some services \(\.$choice) in \(.applicationName)"
        ], shortTitle: "Choose services", systemImageName: "checklist")
    }
}
