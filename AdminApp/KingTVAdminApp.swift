import SwiftUI
import Foundation

@main
struct KingTVAdminApp: App {
    var body: some Scene {
        WindowGroup {
            AdminRootView()
        }
    }
}

private struct DeviceLicense: Decodable, Identifiable {
    let device_id: String
    let status: String
    let expires_at: String?
    let created_at: String

    var id: String { device_id }
}

private struct AuthResponse: Decodable {
    let access_token: String
}

@MainActor
private final class AdminModel: ObservableObject {
    @Published var devices: [DeviceLicense] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var isSignedIn = false
    private var accessToken: String?

    private var baseURL: String {
        Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String ?? ""
    }

    private var anonKey: String {
        Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String ?? ""
    }

    func signIn(email: String, password: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let body = try JSONSerialization.data(withJSONObject: [
                "email": email,
                "password": password
            ])
            let data = try await request(
                path: "/auth/v1/token?grant_type=password",
                method: "POST",
                body: body
            )
            accessToken = try JSONDecoder().decode(AuthResponse.self, from: data).access_token
            isSignedIn = true
            await loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadDevices() async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try await request(
                path: "/rest/v1/rpc/admin_list_devices",
                method: "POST",
                body: Data("{}".utf8),
                token: token
            )
            devices = try JSONDecoder().decode([DeviceLicense].self, from: data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setAccess(for device: DeviceLicense, action: String, period: String? = nil) async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        var body: [String: String] = ["p_device_id": device.device_id, "p_action": action]
        if let period { body["p_period"] = period }
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            _ = try await request(
                path: "/rest/v1/rpc/admin_set_device_access",
                method: "POST",
                body: data,
                token: token
            )
            await loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func request(path: String, method: String, body: Data, token: String? = nil) async throws -> Data {
        guard !baseURL.isEmpty, !anonKey.isEmpty,
              let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw AdminError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token ?? anonKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Resposta inválida do Supabase."
            throw AdminError.server(message)
        }
        return data
    }
}

private enum AdminError: LocalizedError {
    case notConfigured
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure SUPABASE_URL e SUPABASE_ANON_KEY no target KingTVAdmin."
        case .server(let message):
            return "Supabase: \(message)"
        }
    }
}

private struct AdminRootView: View {
    @StateObject private var model = AdminModel()
    @State private var email = ""
    @State private var password = ""
    @State private var searchQuery = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.isSignedIn {
                    deviceList
                } else {
                    loginForm
                }
            }
            .navigationTitle("King TV Admin")
            .toolbar {
                if model.isSignedIn {
                    Button("Atualizar") { Task { await model.loadDevices() } }
                }
            }
            .alert("Não foi possível concluir", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    private var loginForm: some View {
        Form {
            Section("Acesso administrativo") {
                TextField("E-mail", text: $email)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .autocorrectionDisabled()
                SecureField("Senha", text: $password)
                Button("Entrar") {
                    Task { await model.signIn(email: email, password: password) }
                }
                .disabled(email.isEmpty || password.isEmpty || model.isLoading)
            }
            Text("A conta precisa estar autorizada em activation_admins no Supabase.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if model.isLoading { ProgressView() }
        }
    }

    private var deviceList: some View {
        List {
            if model.devices.isEmpty && !model.isLoading {
                VStack(spacing: 10) {
                    Label("Nenhum aparelho", systemImage: "tv")
                        .font(.headline)
                    Text("Os códigos aparecerão quando as TVs se conectarem.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            }
            ForEach(filteredDevices) { device in
                VStack(alignment: .leading, spacing: 10) {
                    Text(device.device_id)
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    Label(statusTitle(device.status, device.expires_at), systemImage: statusIcon(device.status))
                        .font(.caption)
                        .foregroundStyle(device.status == "active" ? .green : .secondary)
                    HStack {
                        periodButton("1 dia", "1_day", device)
                        periodButton("7 dias", "7_days", device)
                        periodButton("1 mês", "1_month", device)
                        periodButton("1 ano", "1_year", device)
                    }
                    Button(
                        device.status == "blocked" ? "Desbloquear aparelho" : "Bloquear aparelho",
                        role: device.status == "blocked" ? nil : .destructive
                    ) {
                        Task {
                            await model.setAccess(
                                for: device,
                                action: device.status == "blocked" ? "unblock" : "block"
                            )
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(model.isLoading)
                }
                .padding(.vertical, 6)
            }
        }
        .searchable(text: $searchQuery, prompt: "Código do aparelho")
        .overlay(alignment: .top) {
            if model.isLoading { ProgressView().padding() }
        }

        private var filteredDevices: [DeviceLicense] {
            guard !searchQuery.isEmpty else { return model.devices }
            return model.devices.filter { $0.device_id.localizedCaseInsensitiveContains(searchQuery) }
        }
        .refreshable { await model.loadDevices() }
    }

    private func periodButton(_ title: String, _ period: String, _ device: DeviceLicense) -> some View {
        Button(title) { Task { await model.setAccess(for: device, action: "activate", period: period) } }
            .buttonStyle(.bordered)
            .font(.caption)
            .disabled(model.isLoading)
    }

    private func statusTitle(_ status: String, _ expiry: String?) -> String {
        var title = "Aguardando ativação"
        if status == "blocked" {
            title = "Bloqueado"
        } else if status == "active" {
            title = "Ativo"
            if let expiry, let date = parseDate(expiry), date <= Date() {
                title = "Expirado"
            }
        }
        guard let expiry else { return title }
        let value = parseDate(expiry).map {
            DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short)
        } ?? expiry
        return "\(title) · até \(value)"
    }

    private func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private func statusIcon(_ status: String) -> String {
        switch status {
        case "active": return "checkmark.circle.fill"
        case "blocked": return "nosign"
        default: return "clock"
        }
    }
}
