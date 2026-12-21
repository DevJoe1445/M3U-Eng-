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
    let note: String?
    let last_seen_at: String?
    let login_label: String?
    let login_dns: String?
    let login_user: String?
    let login_pass: String?

    var id: String { device_id }
    var hasLogin: Bool { !(login_user ?? "").isEmpty && !(login_dns ?? "").isEmpty }
}

private struct ServiceItem: Decodable, Identifiable {
    let id: String
    let name: String
    let dns: String
}

private struct AuthResponse: Decodable {
    let access_token: String
}

@MainActor
private final class AdminModel: ObservableObject {
    @Published var devices: [DeviceLicense] = []
    @Published var services: [ServiceItem] = []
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
            await loadServices()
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

    func loadServices() async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try await request(
                path: "/rest/v1/rpc/admin_list_services",
                method: "POST",
                body: Data("{}".utf8),
                token: token
            )
            services = try JSONDecoder().decode([ServiceItem].self, from: data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveService(id: String?, name: String, dns: String) async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        var body: [String: Any] = ["p_name": name, "p_dns": dns]
        body["p_id"] = id ?? NSNull()
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            _ = try await request(
                path: "/rest/v1/rpc/admin_save_service",
                method: "POST",
                body: data,
                token: token
            )
            await loadServices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteService(_ service: ServiceItem) async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try JSONSerialization.data(withJSONObject: ["p_id": service.id])
            _ = try await request(
                path: "/rest/v1/rpc/admin_delete_service",
                method: "POST",
                body: data,
                token: token
            )
            await loadServices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setLogin(mac: String, label: String, dns: String, user: String, pass: String) async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        let body: [String: String] = [
            "p_device_id": mac, "p_label": label, "p_dns": dns, "p_user": user, "p_pass": pass,
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            _ = try await request(
                path: "/rest/v1/rpc/admin_set_device_login",
                method: "POST",
                body: data,
                token: token
            )
            await loadDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setAccess(for device: DeviceLicense, action: String, period: String? = nil) async {
        await setAccess(mac: device.device_id, action: action, period: period)
    }

    func setAccess(mac: String, action: String, period: String? = nil, note: String? = nil) async {
        guard let token = accessToken else { return }
        isLoading = true
        defer { isLoading = false }
        var body: [String: String] = ["p_device_id": mac, "p_action": action]
        if let note { body["p_note"] = note }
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
    @State private var loginDevice: DeviceLicense?
    @StateObject private var model = AdminModel()
    @State private var email = ""
    @State private var password = ""
    @State private var searchQuery = ""
    @State private var newMac = ""
    @State private var showAdd = false

    var body: some View {
        Group {
            if model.isSignedIn {
                TabView {
                    NavigationStack {
                        deviceList
                            .navigationTitle("Aparelhos")
                            .toolbar {
                                ToolbarItemGroup(placement: .navigationBarTrailing) {
                                    Button("Adicionar MAC") { showAdd = true }
                                    Button("Atualizar") { Task { await model.loadDevices() } }
                                }
                            }
                    }
                    .tabItem { Label("Aparelhos", systemImage: "tv") }
                    NavigationStack {
                        ServicesView(model: model)
                            .navigationTitle("Serviços")
                    }
                    .tabItem { Label("Serviços", systemImage: "server.rack") }
                }
            } else {
                NavigationStack {
                    loginForm
                        .navigationTitle("King TV Admin")
                }
            }
        }
        .alert("Adicionar MAC", isPresented: $showAdd) {
            TextField("AA:BB:CC:DD:EE:FF", text: $newMac)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Cancelar", role: .cancel) { newMac = "" }
            Button("Adicionar") {
                let mac = newMac
                newMac = ""
                Task {
                    await model.setAccess(mac: mac, action: "note")
                    await model.loadDevices()
                }
            }
        } message: {
            Text("Cadastre o MAC mostrado na TV para ativá-lo.")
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

    private var loginForm: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 150)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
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
                    Text("Os MACs aparecem quando as TVs abrem o King TV.")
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
                    }
                    HStack {
                        periodButton("3 meses", "3_months", device)
                        periodButton("6 meses", "6_months", device)
                        periodButton("1 ano", "1_year", device)
                    }
                    Button {
                        loginDevice = device
                    } label: {
                        Label(
                            device.hasLogin
                                ? "Login: \(device.login_user ?? "") · \(device.login_label ?? "Servidor")"
                                : "Cadastrar login do cliente",
                            systemImage: "person.badge.key"
                        )
                    }
                    .font(.caption.weight(.semibold))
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
                    Button("Remover da lista", role: .destructive) {
                        Task { await model.setAccess(for: device, action: "delete") }
                    }
                    .font(.caption)
                    .disabled(model.isLoading)
                }
                .padding(.vertical, 6)
            }
        }
        .sheet(item: $loginDevice) { device in
            DeviceLoginEditor(model: model, device: device)
        }
        .searchable(text: $searchQuery, prompt: "Buscar MAC")
        .overlay(alignment: .top) {
            if model.isLoading { ProgressView().padding() }
        }
        .refreshable { await model.loadDevices() }
    }

    private var filteredDevices: [DeviceLicense] {
        let q = searchQuery.filter { $0.isHexDigit }.uppercased()
        guard !searchQuery.isEmpty else { return model.devices }
        return model.devices.filter {
            $0.device_id.localizedCaseInsensitiveContains(searchQuery)
                || (!q.isEmpty && $0.device_id.replacingOccurrences(of: ":", with: "").contains(q))
                || ($0.note ?? "").localizedCaseInsensitiveContains(searchQuery)
        }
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


private struct ServicesView: View {
    @ObservedObject var model: AdminModel
    @State private var editing: ServiceItem?
    @State private var showEditor = false
    @State private var name = ""
    @State private var dns = ""

    var body: some View {
        List {
            Section {
                Button { open(nil) } label: {
                    Label("Cadastrar novo serviço", systemImage: "plus.circle.fill")
                        .font(.headline)
                }
            }
            Section(footer: Text("Estes serviços aparecem no app da TV para o cliente escolher e entrar com usuário e senha.")) {
                if model.services.isEmpty && !model.isLoading {
                    Text("Nenhum serviço cadastrado.").foregroundStyle(.secondary)
                }
                ForEach(model.services) { service in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.name).font(.headline)
                        Text(service.dns)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { open(service) }
                    .swipeActions {
                        Button("Apagar", role: .destructive) {
                            Task { await model.deleteService(service) }
                        }
                    }
                }
            }
        }
        .refreshable { await model.loadServices() }
        .sheet(isPresented: $showEditor) {
            NavigationStack {
                Form {
                    TextField("Nome (ex: King Premium)", text: $name)
                    TextField("DNS (ex: http://servidor.com:8080)", text: $dns)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                }
                .navigationTitle(editing == nil ? "Novo serviço" : "Editar serviço")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { showEditor = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Salvar") {
                            let id = editing?.id
                            let n = name
                            let d = dns
                            showEditor = false
                            Task { await model.saveService(id: id, name: n, dns: d) }
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                                  || dns.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func open(_ service: ServiceItem?) {
        editing = service
        name = service?.name ?? ""
        dns = service?.dns ?? ""
        showEditor = true
    }
}


private struct DeviceLoginEditor: View {
    @ObservedObject var model: AdminModel
    let device: DeviceLicense
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var dns = ""
    @State private var user = ""
    @State private var pass = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Aparelho") {
                    Text(device.device_id)
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                }
                if !model.services.isEmpty {
                    Section("Usar serviço cadastrado") {
                        ForEach(model.services) { service in
                            Button {
                                label = service.name
                                dns = service.dns
                            } label: {
                                HStack {
                                    Text(service.name)
                                    Spacer()
                                    if dns == service.dns { Image(systemName: "checkmark") }
                                }
                            }
                        }
                    }
                }
                Section("Login do cliente") {
                    TextField("Nome do serviço (opcional)", text: $label)
                    TextField("DNS / servidor", text: $dns)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                    TextField("Usuário", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Senha", text: $pass)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Quando o aparelho estiver ativo, o app da TV entra sozinho com esses dados.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if device.hasLogin {
                    Section {
                        Button("Remover login", role: .destructive) {
                            Task {
                                await model.setLogin(mac: device.device_id, label: "", dns: "", user: "", pass: "")
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Login automático")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar") {
                        Task {
                            await model.setLogin(mac: device.device_id, label: label, dns: dns, user: user, pass: pass)
                            dismiss()
                        }
                    }
                    .disabled(dns.trimmingCharacters(in: .whitespaces).isEmpty
                        || user.trimmingCharacters(in: .whitespaces).isEmpty
                        || pass.trimmingCharacters(in: .whitespaces).isEmpty
                        || model.isLoading)
                }
            }
            .onAppear {
                label = device.login_label ?? ""
                dns = device.login_dns ?? ""
                user = device.login_user ?? ""
                pass = device.login_pass ?? ""
            }
            .task { await model.loadServices() }
        }
    }
}
