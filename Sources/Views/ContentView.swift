import SwiftUI
import Security
import PhotosUI
import Vision

struct BookingItem: Identifiable, Decodable {
    let uid: String
    let title: String
    let clientName: String?
    let startTime: Date
    let priceCents: Int?

    var id: String { uid }
}

struct ReceiptLogEntry: Identifiable, Codable {
    let id: UUID
    let timestamp: Date
    let vendor: String
    let total: String
    let taxPaid: String
    let category: String
    let needsUseTaxReview: Bool
    let hasPhoto: Bool
    let httpStatus: Int
    let serverResponse: String
}

struct ContentView: View {
    @AppStorage("workerBaseURL") private var workerBaseURL = "https://super-cloud-fdb5.cb4vzq9scc.workers.dev"
    @State private var tokenInput = ""
    @State private var statusMessage = "Ready"

    // Bookings state
    @State private var bookings: [BookingItem] = []
    @State private var selectedBookingUID = ""
    @State private var matchBanner = "Tap Refresh Bookings to load today's schedule."
    @State private var isLoadingBookings = false
    @State private var isChargingNoShow = false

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
    @State private var receiptLogs: [ReceiptLogEntry] = ReceiptLogStore.load()

    var body: some View {
        TabView {
            BookingsTab(
                bookings: $bookings,
                selectedBookingUID: $selectedBookingUID,
                matchBanner: matchBanner,
                isLoadingBookings: isLoadingBookings,
                isChargingNoShow: isChargingNoShow,
                statusMessage: statusMessage,
                onRefresh: { Task { await loadBookings() } },
                onChargeNoShow: { Task { await chargeNoShow() } }
            )
            .tabItem { Label("Bookings", systemImage: "calendar") }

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
                logs: receiptLogs,
                onSaveReceipt: { Task { await saveReceipt() } },
                onClearPhoto: { capturedPhoto = nil }
            )
            .tabItem { Label("Receipts", systemImage: "doc.text.viewfinder") }

            OpsTab(
                workerBaseURL: $workerBaseURL,
                tokenInput: $tokenInput,
                statusMessage: statusMessage,
                onSaveToken: {
                    KeychainStore.save(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines))
                    tokenInput = ""
                    statusMessage = "Saved Worker token to Keychain"
                },
                onDeploy: { Task { await triggerDeploy() } }
            )
            .tabItem { Label("Ops", systemImage: "gearshape") }
        }
        .preferredColorScheme(.dark)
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
        }
    }

    private func loadBookings() async {
        guard let base = normalizedBaseURL() else {
            matchBanner = "Set Worker Base URL in Ops tab."
            return
        }
        isLoadingBookings = true
        defer { isLoadingBookings = false }

        guard let url = URL(string: base + "/admin/bookings/recent?limit=20") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if let token = KeychainStore.load(), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code) else {
                matchBanner = "Bookings fetch returned HTTP \(code). Showing fallback list."
                statusMessage = String(data: data, encoding: .utf8) ?? "HTTP \(code)"
                return
            }

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(BookingsResponse.self, from: data)
            applyNoShowWindowSelection(decoded.bookings)
            statusMessage = "Loaded \(decoded.bookings.count) bookings"
        } catch {
            matchBanner = "Couldn't load bookings; showing last 5 cached/fallback."
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }

    private func applyNoShowWindowSelection(_ items: [BookingItem]) {
        let now = Date()
        let cal = Calendar.current

        let candidates = items
            .filter { cal.isDateInToday($0.startTime) }
            .compactMap { item -> (BookingItem, TimeInterval)? in
                let elapsed = now.timeIntervalSince(item.startTime)
                guard elapsed >= 15 * 60 && elapsed <= 30 * 60 else { return nil }
                return (item, elapsed)
            }
            .sorted { $0.1 < $1.1 }

        if let match = candidates.first?.0 {
            selectedBookingUID = match.uid
            bookings = Array(items.prefix(5))
            let mins = Int(now.timeIntervalSince(match.startTime) / 60)
            matchBanner = "Auto-selected \(match.clientName ?? match.title) (\(mins)m past start) • UID: \(match.uid)"
        } else {
            let recentFive = Array(
                items.sorted { $0.startTime > $1.startTime }.prefix(5)
            )
            bookings = recentFive
            selectedBookingUID = recentFive.first?.uid ?? ""
            matchBanner = "No booking 15–30m past start. Showing last 5 appointments."
        }
    }

    private func chargeNoShow() async {
        guard !selectedBookingUID.isEmpty else {
            statusMessage = "Select or enter a booking UID first"
            return
        }
        isChargingNoShow = true
        defer { isChargingNoShow = false }
        await callWorker(path: "/admin/no-show", body: ["bookingUid": selectedBookingUID])
    }

    private func saveReceipt() async {
        isSavingReceipt = true
        defer { isSavingReceipt = false }

        var payload: [String: Any] = [
            "vendor": receiptVendor,
            "total": receiptTotal,
            "taxPaid": receiptTax,
            "category": receiptCategory,
            "needsUseTaxReview": noTax
        ]
        if let image = capturedPhoto,
           let jpeg = image.jpegData(compressionQuality: 0.72) {
            payload["photoBase64"] = jpeg.base64EncodedString()
            payload["photoMimeType"] = "image/jpeg"
        }

        let result = await callWorker(path: "/admin/receipts", body: payload)
        let entry = ReceiptLogEntry(
            id: UUID(),
            timestamp: Date(),
            vendor: receiptVendor.isEmpty ? "Unknown Vendor" : receiptVendor,
            total: receiptTotal.isEmpty ? "0.00" : receiptTotal,
            taxPaid: receiptTax.isEmpty ? "0.00" : receiptTax,
            category: receiptCategory,
            needsUseTaxReview: noTax,
            hasPhoto: capturedPhoto != nil,
            httpStatus: result.status,
            serverResponse: result.body
        )
        receiptLogs.insert(entry, at: 0)
        ReceiptLogStore.save(receiptLogs)

        if (200...299).contains(result.status) {
            receiptVendor = ""
            receiptTotal = ""
            receiptTax = ""
            noTax = false
            capturedPhoto = nil
            selectedPhotoItem = nil
        }
    }

    private func triggerDeploy() async {
        await callWorker(path: "/admin/deploy", body: ["branch": "main"])
    }

    private func runOCR(on image: UIImage) async {
        guard let cgImage = image.cgImage else { return }
        isOCRRunning = true
        defer { isOCRRunning = false }

        let text: String = await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { req, _ in
                let lines = (req.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
        }

        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if receiptVendor.isEmpty, let first = lines.first {
            receiptVendor = String(first.prefix(40))
        }
        if receiptTotal.isEmpty {
            let nsText = text as NSString
            let pattern = "\\$?([0-9]+\\.[0-9]{2})"
            let regex = try? NSRegularExpression(pattern: pattern)
            let matches = regex?.matches(in: text, range: NSRange(location: 0, length: nsText.length)) ?? []
            let amounts = matches.compactMap { match -> Double? in
                guard match.numberOfRanges > 1 else { return nil }
                let str = nsText.substring(with: match.range(at: 1))
                return Double(str)
            }
            if let maxAmt = amounts.max() {
                receiptTotal = String(format: "%.2f", maxAmt)
            }
        }
        statusMessage = "OCR scanned \(lines.count) lines"
    }

    private func normalizedBaseURL() -> String? {
        let trimmed = workerBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    @discardableResult
    private func callWorker(path: String, body: [String: Any]) async -> (status: Int, body: String) {
        guard let token = KeychainStore.load(), !token.isEmpty else {
            let msg = "Paste Worker token in Ops tab first"
            statusMessage = msg
            return (0, msg)
        }
        guard let base = normalizedBaseURL(), let url = URL(string: base + path) else {
            let msg = "Invalid Worker URL"
            statusMessage = msg
            return (0, msg)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data, encoding: .utf8) ?? ""
            statusMessage = "HTTP \(code): \(text)"
            return (code, text)
        } catch {
            let msg = "Error: \(error.localizedDescription)"
            statusMessage = msg
            return (0, msg)
        }
    }
}

private struct BookingsResponse: Decodable {
    let bookings: [BookingItem]
}

private struct BookingsTab: View {
    @Binding var bookings: [BookingItem]
    @Binding var selectedBookingUID: String
    let matchBanner: String
    let isLoadingBookings: Bool
    let isChargingNoShow: Bool
    let statusMessage: String
    let onRefresh: () -> Void
    let onChargeNoShow: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("No-Show Window (15–30m)")
                                .font(.headline)
                            Spacer()
                            Button {
                                onRefresh()
                            } label: {
                                if isLoadingBookings {
                                    ProgressView()
                                } else {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                }
                            }
                        }
                        Text(matchBanner)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        TextField("Selected Booking UID", text: $selectedBookingUID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))

                        Button(action: onChargeNoShow) {
                            HStack {
                                if isChargingNoShow { ProgressView().tint(.white) }
                                Text("Charge 50% No-Show Fee")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedBookingUID.isEmpty || isChargingNoShow)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recent Appointments")
                            .font(.headline)

                        if bookings.isEmpty {
                            Text("No appointments loaded yet. Pull or tap Refresh.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        } else {
                            ForEach(bookings) { item in
                                Button {
                                    selectedBookingUID = item.uid
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.clientName ?? item.title)
                                                .font(.body.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(item.startTime.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Text(item.uid)
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if selectedBookingUID == item.uid {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.blue)
                                        }
                                    }
                                    .padding()
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("Bookings")
        }
    }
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
    let onSaveReceipt: () -> Void
    let onClearPhoto: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Receipt Capture")
                            .font(.headline)

                        HStack(spacing: 12) {
                            Button {
                                showCamera = true
                            } label: {
                                Label("Take Photo", systemImage: "camera.fill")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)

                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("Photo Library", systemImage: "photo.on.rectangle")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.bordered)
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
                                ProgressView()
                                Text("Scanning receipt text…").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Vendor", text: $vendor)
                            .textFieldStyle(.roundedBorder)
                        TextField("Total (USD)", text: $total)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)
                        TextField("Tax Paid (USD)", text: $tax)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.decimalPad)

                        Picker("Category", selection: $category) {
                            Text("Supplies").tag("supplies")
                            Text("Equipment").tag("equipment")
                            Text("Retail").tag("retail")
                            Text("Overhead").tag("overhead")
                        }
                        .pickerStyle(.menu)

                        Toggle("No sales tax charged (WA use-tax check)", isOn: $noTax)

                        Button(action: onSaveReceipt) {
                            HStack {
                                if isSavingReceipt { ProgressView().tint(.white) }
                                Text("Log Receipt")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isSavingReceipt)

                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Logged Receipts (\(logs.count))")
                            .font(.headline)

                        if logs.isEmpty {
                            Text("Logged entries will appear here after you tap Log Receipt.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        } else {
                            ForEach(logs) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(entry.vendor)
                                            .font(.body.weight(.semibold))
                                        Spacer()
                                        Text("$\(entry.total)")
                                            .font(.body.monospacedDigit().weight(.semibold))
                                    }
                                    Text("\(entry.category.capitalized) • Tax $\(entry.taxPaid)\(entry.needsUseTaxReview ? " • WA Use-Tax Review" : "")\(entry.hasPhoto ? " • Photo" : "")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("\(entry.timestamp.formatted(date: .abbreviated, time: .shortened)) • HTTP \(entry.httpStatus)")
                                        .font(.caption2)
                                        .foregroundStyle(entry.httpStatus == 200 || entry.httpStatus == 201 ? .green : .orange)
                                }
                                .padding()
                                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("Receipts")
            .sheet(isPresented: $showCamera) {
                CameraPickerView(image: $capturedPhoto)
            }
        }
    }
}

private struct OpsTab: View {
    @Binding var workerBaseURL: String
    @Binding var tokenInput: String
    let statusMessage: String
    let onSaveToken: () -> Void
    let onDeploy: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Cloudflare Worker Connection")
                            .font(.headline)

                        TextField("Worker Base URL", text: $workerBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        SecureField("Paste Worker Admin Token", text: $tokenInput)
                            .textFieldStyle(.roundedBorder)

                        Button("Save Token to Keychain", action: onSaveToken)
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)

                        Button("Trigger GitHub Deploy", action: onDeploy)
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)

                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("Ops")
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

enum ReceiptLogStore {
    private static let key = "esthetics.receipt.logs.v1"

    static func load() -> [ReceiptLogEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ReceiptLogEntry].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ logs: [ReceiptLogEntry]) {
        if let data = try? JSONEncoder().encode(logs) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum KeychainStore {
    private static let service = "esthetics.admin.worker"
    private static let account = "admin_token"

    static func save(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
