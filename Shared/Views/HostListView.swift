import SwiftUI

struct HostListView: View {
	@Environment(HostStore.self) private var store
	@Environment(AppSettings.self) private var settings
	@Environment(\.scenePhase) private var scenePhase
	@State private var showingAdd = false
	@State private var showingImporter = false
	@State private var importing: ChiakiImportRequest?
	@State private var showingSettings = false
	@State private var registering: ConsoleHost?
	@State private var streaming: StreamSession?
	@State private var errorMessage: String?

	var body: some View {
		NavigationStack {
			List {
				ForEach(store.hosts) { host in
					Button { open(host) } label: {
						HostRow(host: host, state: store.states[host.id], registered: store.registrations[host.id] != nil)
					}
					.foregroundStyle(.primary)
					.contextMenu { menu(for: host) }
				}
				.onDelete(perform: store.remove)
			}
			.overlay {
				if store.hosts.isEmpty {
					ContentUnavailableView {
						Label("Nog geen PS5 toegevoegd", systemImage: "playstation.logo")
					} description: {
						Text("Kies PS5 toevoegen: de app zoekt hem op je thuisnetwerk.")
					} actions: {
						Button("PS5 toevoegen") { showingAdd = true }
#if !os(tvOS)
						// tvOS heeft geen bestandskiezer
						Button("Importeren uit chiaki-ng") { showingImporter = true }
#endif
					}
				}
			}
			.navigationTitle("Chiaki")
			.toolbar {
				ToolbarItem(placement: .platformLeading) {
					Button("Instellingen", systemImage: "gearshape") { showingSettings = true }
				}
				ToolbarItem(placement: .primaryAction) {
					Menu {
						Button("Toevoegen via IP", systemImage: "plus") { showingAdd = true }
#if !os(tvOS)
						Button("Importeren uit chiaki-ng…", systemImage: "square.and.arrow.down") { showingImporter = true }
#endif
					} label: {
						Label("Toevoegen", systemImage: "plus")
					}
				}
#if os(macOS)
				// 맥에는 당겨서 새로고침이 없다
				ToolbarItem(placement: .primaryAction) {
					Button("Vernieuwen", systemImage: "arrow.clockwise") { Task { await store.refreshAll() } }
						.keyboardShortcut("r")
				}
#endif
			}
			.refreshable { await store.refreshAll() }
			.task { await store.refreshAll() }
			// 다른 기기에서 등록한 키가 iCloud 키체인으로 넘어왔을 수 있다
			.onChange(of: scenePhase) { _, phase in
				if phase == .active { Task { await store.refreshAll() } }
			}
			.sheet(isPresented: $showingAdd) {
				AddHostView { store.add($0) }
			}
			.sheet(isPresented: $showingSettings) { SettingsView() }
			.sheet(item: $registering) { RegisterView(host: $0) }
			.sheet(item: $importing) { ImportView(request: $0) }
			.chiakiFileImporter(isPresented: $showingImporter) { result in
				do {
					importing = try ChiakiImportRequest.load(result.get())
				} catch {
					errorMessage = error.localizedDescription
				}
			}
			.streamPresenter(item: $streaming) { session in
				StreamView(session: session) { streaming = nil }
					.onDisappear { Task { await store.refreshAll() } }
			}
			.alert("Kan niet verbinden", isPresented: Binding { errorMessage != nil } set: { if !$0 { errorMessage = nil } }) {
				Button("OK", role: .cancel) {}
			} message: {
				Text(errorMessage ?? "")
			}
		}
	}

	@ViewBuilder
	private func menu(for host: ConsoleHost) -> some View {
		Button("Status vernieuwen", systemImage: "arrow.clockwise") {
			Task { await store.refresh(host) }
		}
		if store.registrations[host.id] != nil {
			Button("Aanzetten", systemImage: "power") {
				Task { _ = await store.wake(host) }
			}
			Button("Opnieuw koppelen", systemImage: "key") { registering = host }
			Button("Ontkoppelen", systemImage: "key.slash", role: .destructive) {
				store.setRegistration(nil, for: host)
			}
		} else {
			Button("Koppelen", systemImage: "key") { registering = host }
		}
		Button("Verwijderen", systemImage: "trash", role: .destructive) { store.remove(host) }
	}

	/// 탭: 미등록이면 등록, 휴식 모드면 깨운 뒤 접속, 켜져 있으면 바로 접속
	private func open(_ host: ConsoleHost) {
		store.reloadRegistrations()
		guard store.registrations[host.id] != nil else {
			registering = host
			return
		}
		switch store.states[host.id] {
		case .online(let status) where status.power == .ready:
			startStream(host)
		case .online(let status) where status.power == .standby:
			Task {
				if await store.wake(host) { startStream(host) }
			}
		case .checking, .waking:
			break
		default:
			Task {
				await store.refresh(host)
				if case .online(let status) = store.states[host.id], status.power == .ready { startStream(host) }
			}
		}
	}

	private func startStream(_ host: ConsoleHost) {
		guard let registration = store.registrations[host.id] else { return }
		do {
			streaming = try StreamSession(host: host, registration: registration, settings: settings.stream)
		} catch {
			errorMessage = error.localizedDescription
		}
	}
}

private struct HostRow: View {
	let host: ConsoleHost
	let state: ProbeState?
	let registered: Bool

	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: "playstation.logo")
				.font(.title2)
				.foregroundStyle(.secondary)
			VStack(alignment: .leading, spacing: 2) {
				Text(host.name).font(.headline)
				Text(host.address).font(.caption.monospaced()).foregroundStyle(.secondary)
				if !registered {
					Text("Klik om te koppelen").font(.caption).foregroundStyle(.tint)
				} else if case .online(let status) = state, let app = status.runningApp {
					Text(app).font(.caption).foregroundStyle(.secondary)
				}
			}
			Spacer()
			StatusBadge(state: state)
		}
		.padding(.vertical, 4)
		.contentShape(Rectangle())
	}
}

private struct StatusBadge: View {
	let state: ProbeState?

	var body: some View {
		switch state {
		case .checking, nil:
			ProgressView()
		case .waking:
			HStack(spacing: 6) {
				ProgressView()
				badge("Wordt aangezet", .orange)
			}
		case .online(let status):
			switch status.power {
			case .ready: badge("Aan", .green)
			case .standby: badge("Rustmodus", .orange)
			case .unknown: badge("Onbekend", .gray)
			}
		case .unreachable:
			badge("Geen antwoord", .red)
		}
	}

	private func badge(_ text: String, _ color: Color) -> some View {
		Text(text)
			.font(.caption.weight(.semibold))
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.background(color.opacity(0.15), in: Capsule())
			.foregroundStyle(color)
	}
}

private extension View {
	/// fileImporter bestaat niet op tvOS; daar is importeren uit chiaki-ng niet mogelijk.
	@ViewBuilder
	func chiakiFileImporter(isPresented: Binding<Bool>, onCompletion: @escaping (Result<URL, Error>) -> Void) -> some View {
#if os(tvOS)
		self
#else
		fileImporter(isPresented: isPresented, allowedContentTypes: ChiakiImportRequest.contentTypes, onCompletion: onCompletion)
#endif
	}
}
