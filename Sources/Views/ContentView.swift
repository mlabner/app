import SwiftUI
import Security

struct ContentView: View {
    @AppStorage("workerBaseURL") private var workerBaseURL = "https://super-cloud-fdb5.cb4vzq9scc.workers.dev"
    @State private var tokenInput = ""
    @State private var statusMessage = "Ready"
    @State private var bookingUID = ""
    @State private var receiptVendor = ""
    @State private var receiptTotal = ""
    @State private var receiptTax = ""
    @State private var receiptCategory = "supplies"
    @State private var noTax = false

    var body: some View {
        TabView {
            ScheduleTab(
                bookingUID: $bookingUID,
                statusMessage: $statusMessage,
                onChargeNoShow: chargeNoShow
            )
            .tabItem { Label("Bookings", systemImage: "calendar") }

            ReceiptsTab(
                vendor: $receiptVendor,
                total: $receiptTotal,
                tax: $receiptTax,
                category: $receiptCategory,
                noTax: $noTax,
                statusMessage: $statusMessage,
                onSaveReceipt: saveReceipt
            )
            .tabItem { Label("Receipts", systemImage: "doc.text.viewfinder") }

            DeployAuthTab(
                workerBaseURL: $workerBaseURL,
                tokenInput: $tokenInput,
                statusMessage: $statusMessage,
                onSaveToken: {
                    KeychainStore.save(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines))
                    tokenInput = ""
                    statusMessage = "Saved Worker token to Keychain"
                },
                onDeploy: triggerDeploy
            )
            .tabItem { Label("Ops", systemImage: "gearshape") }
        }
    }

    private func chargeNoShow() {
        Task {
            await callWorker(path: "/admin/no-show", body: ["bookingUid": bookingUID])
        }
    }

    private func saveReceipt() {
        Task {
            await callWorker(path: "/admin/receipts", body: [
                "vendor": receiptVendor,
                "total": receiptTotal,
                "taxPaid": receiptTax,
                "category": receiptCategory,
                "needsUseTaxReview": noTax
            ])
        }
    }

    private func triggerDeploy() {
        Task {
            await callWorker(path: "/admin/deploy", body: ["branch": "main"])
        }
    }

    private func callWorker(path: String, body: [String: Any]) async {
        guard let token = KeychainStore.load(), !token.isEmpty else {
            statusMessage = "Paste Worker token in Ops tab first"
            return
        }
        guard let url = URL(string: workerBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) + path) else {
            statusMessage = "Invalid Worker URL"
            return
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
        } catch {
            statusMessage = "Error: \(error.localizedDescription)"
        }
    }
}

private struct ScheduleTab: View {
    @Binding var bookingUID: String
    @Binding var statusMessage: String
    let onChargeNoShow: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Cal.com Booking UID", text: $bookingUID)
                Button("Charge 50% No-Show Fee", action: onChargeNoShow)
                Text(statusMessage).font(.footnote).foregroundStyle(.secondary)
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
    @Binding var statusMessage: String
    let onSaveReceipt: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Vendor", text: $vendor)
                TextField("Total", text: $total).keyboardType(.decimalPad)
                TextField("Tax Paid", text: $tax).keyboardType(.decimalPad)
                Picker("Category", selection: $category) {
                    Text("Supplies").tag("supplies")
                    Text("Equipment").tag("equipment")
                    Text("Retail").tag("retail")
                    Text("Overhead").tag("overhead")
                }
                Toggle("No sales tax charged (WA use-tax check)", isOn: $noTax)
                Button("Log Receipt", action: onSaveReceipt)
                Text(statusMessage).font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Receipts")
        }
    }
}

private struct DeployAuthTab: View {
    @Binding var workerBaseURL: String
    @Binding var tokenInput: String
    @Binding var statusMessage: String
    let onSaveToken: () -> Void
    let onDeploy: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Worker Base URL", text: $workerBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Paste Worker Admin Token", text: $tokenInput)
                Button("Save Token to Keychain", action: onSaveToken)
                Button("Trigger GitHub Deploy", action: onDeploy)
                Text(statusMessage).font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Ops")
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
