import SwiftUI

/// Beginscherm in de stijl van Akira (chiaki-ng op de Switch): een kaart per PlayStation met de art
/// van de laatst gespeelde game, daaronder "Recent gespeeld" uit het PSN-account.
/// Beheer (toevoegen, koppelen, verwijderen) blijft in `HostListView`, via de knop Consoles.
struct HomeView: View {
	@Environment(HostStore.self) private var store
	@Environment(AppSettings.self) private var settings
	@Environment(LibraryStore.self) private var library
	@Environment(DeepLinkRouter.self) private var router
	@Environment(\.scenePhase) private var scenePhase
	@State private var showingConsoles = false
	@State private var showingSettings = false
	@State private var showingSignIn = false
	@State private var registering: ConsoleHost?
	@State private var streaming: StreamSession?
	@State private var errorMessage: String?

	var body: some View {
		ZStack {
			HomeBackground()
			ScrollView(.vertical) {
				VStack(alignment: .leading, spacing: 48) {
					header.homeFocusSection()
					if let host = primaryHost {
						ConsoleBanner(
							host: host,
							state: store.states[host.id],
							registration: store.registrations[host.id],
							art: library.banner,
							fallbackArt: library.shelf.first?.imageURL,
							play: { open(host) },
							manage: { showingConsoles = true }
						)
						.homeFocusSection()
						recent(on: host)
					} else {
						noConsole
					}
					StatusLine(library: library.phase)
				}
				.padding(.horizontal, 80)
				.padding(.vertical, 50)
			}
			.scrollClipDisabled()
		}
		.task {
			await store.refreshAll()
			await library.refresh()
			consumeDeepLink()
		}
		.onChange(of: router.pending) { _, _ in consumeDeepLink() }
		.onChange(of: scenePhase) { _, phase in
			guard phase == .active else { return }
			Task {
				await store.refreshAll()
				await library.refresh()
				consumeDeepLink()
			}
		}
		.sheet(isPresented: $showingConsoles) {
			HostListView()
				.onDisappear { Task { await store.refreshAll() } }
		}
		.sheet(isPresented: $showingSettings) { SettingsView() }
		.sheet(isPresented: $showingSignIn) {
			QRSignInView { account in settings.accountID = account.accountID }
		}
		.sheet(item: $registering) { RegisterView(host: $0) }
		.streamPresenter(item: $streaming) { session in
			StreamView(session: session) { streaming = nil }
				.onDisappear {
					Task {
						await store.refreshAll()
						await library.refresh(force: true)
					}
				}
		}
		.alert("Kan niet verbinden", isPresented: Binding { errorMessage != nil } set: { if !$0 { errorMessage = nil } }) {
			Button("OK", role: .cancel) {}
		} message: {
			Text(errorMessage ?? "")
		}
	}

	/// De gekoppelde PlayStation, anders de eerste in de lijst
	private var primaryHost: ConsoleHost? {
		store.hosts.first { store.registrations[$0.id] != nil } ?? store.hosts.first
	}

	// MARK: - Onderdelen

	private var header: some View {
		HStack(alignment: .firstTextBaseline, spacing: 20) {
			Text("Consoles")
				.font(.system(size: 52, weight: .bold))
			Text("Chiaki TV \(Self.version)")
				.font(.callout.weight(.semibold))
				.foregroundStyle(.secondary)
			Spacer()
			TimelineView(.periodic(from: .now, by: 30)) { context in
				Text(context.date, style: .time)
					.font(.title3.monospacedDigit())
					.foregroundStyle(.secondary)
			}
			Button { showingSettings = true } label: {
				Image(systemName: "gearshape")
			}
			.accessibilityLabel("Instellingen")
		}
	}

	@ViewBuilder
	private func recent(on host: ConsoleHost) -> some View {
		VStack(alignment: .leading, spacing: 24) {
			Text("Recent gespeeld op \(host.name)")
				.font(.title3.weight(.bold))
			switch library.phase {
			case .signedOut:
				signInPrompt
			case .loading where library.shelf.isEmpty:
				HStack(spacing: 16) {
					ProgressView()
					Text("Games ophalen bij PlayStation…").foregroundStyle(.secondary)
				}
				.frame(height: 200)
			case .failed(let message) where library.shelf.isEmpty:
				VStack(alignment: .leading, spacing: 16) {
					Text(message).foregroundStyle(.secondary)
					Button("Opnieuw proberen") { Task { await library.refresh(force: true) } }
				}
			default:
				if library.shelf.isEmpty {
					Text("Nog niets gespeeld op dit account.").foregroundStyle(.secondary)
				} else {
					ScrollView(.horizontal) {
						LazyHStack(alignment: .top, spacing: 40) {
							ForEach(library.shelf) { game in
								GameTile(game: game) { open(host) }
							}
						}
						.padding(.vertical, 24)
					}
					.scrollClipDisabled()
					.homeFocusSection()
				}
			}
		}
	}

	private var signInPrompt: some View {
		HStack(spacing: 32) {
			Image(systemName: "qrcode")
				.font(.system(size: 60))
				.foregroundStyle(.secondary)
			VStack(alignment: .leading, spacing: 10) {
				Text("Log in bij PlayStation om je recent gespeelde games en hun artwork hier te zien.")
				Text("Inloggen gaat met de QR-code en je telefoon. Was je al ingelogd met een oudere versie, doe het dan één keer opnieuw.")
					.font(.callout)
					.foregroundStyle(.secondary)
			}
			Spacer()
			Button("Inloggen met QR-code") { showingSignIn = true }
		}
		.padding(32)
		.background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 24))
	}

	private var noConsole: some View {
		VStack(alignment: .leading, spacing: 20) {
			Text("Nog geen PlayStation toegevoegd").font(.title2.weight(.bold))
			Text("Chiaki zoekt hem op je thuisnetwerk.").foregroundStyle(.secondary)
			Button("PS5 toevoegen") { showingConsoles = true }
		}
		.padding(48)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 28))
	}

	private static var version: String {
		Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
	}

	/// Voert een via deep link (Top Shelf) gevraagde actie uit. Bij "spelen" pas als de consoles
	/// geladen zijn; anders blijft de actie staan en proberen we het na de refresh opnieuw.
	private func consumeDeepLink() {
		switch router.pending {
		case .consoles:
			router.pending = nil
			showingConsoles = true
		case .play:
			guard let host = primaryHost else { return }
			router.pending = nil
			open(host)
		case nil:
			break
		}
	}

	// MARK: - Spelen (zelfde gedrag als de lijst)

	/// Niet gekoppeld: koppelen. Rustmodus: wekken en dan verbinden. Aan: meteen verbinden.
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

// MARK: - Consolekaart

private struct ConsoleBanner: View {
	let host: ConsoleHost
	let state: ProbeState?
	let registration: RegisteredConsole?
	let art: BannerArt?
	let fallbackArt: URL?
	let play: () -> Void
	let manage: () -> Void

	private static let height: CGFloat = 460

	var body: some View {
		ZStack(alignment: .leading) {
			artwork
			LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35), .clear],
			               startPoint: .leading, endPoint: .trailing)
			LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .bottom, endPoint: .center)
			details
				.padding(48)
		}
		.frame(maxWidth: .infinity)
		.frame(height: Self.height)
		.clipShape(RoundedRectangle(cornerRadius: 32))
		.overlay(RoundedRectangle(cornerRadius: 32).strokeBorder(.white.opacity(0.12), lineWidth: 1))
		.shadow(color: .black.opacity(0.4), radius: 30, y: 16)
	}

	/// Achtergrond, het focale beeld rechts (personage of cover) en het logo rechtsboven.
	/// Zonder store-art: de cover zacht als ambient-achtergrond én scherp als poster rechts,
	/// zodat de banner ook dan gevuld oogt in plaats van een vage vlek.
	private var artwork: some View {
		GeometryReader { proxy in
			ZStack(alignment: .trailing) {
				RemoteImage(url: PSNLibrary.sized(art?.background ?? fallbackArt, width: 1920))
					.frame(width: proxy.size.width, height: proxy.size.height)
					.clipped()
					.blur(radius: hasStoreBackground ? 0 : 18)
					.overlay(hasStoreBackground ? Color.clear : Color.black.opacity(0.25))
				if let hero = art?.hero {
					AsyncImage(url: PSNLibrary.sized(hero, width: 1200)) { image in
						image.resizable().scaledToFit()
					} placeholder: {
						Color.clear
					}
					.frame(height: proxy.size.height)
					.padding(.trailing, proxy.size.width * 0.08)
				} else if let cover = fallbackArt {
					AsyncImage(url: PSNLibrary.sized(cover, width: 600)) { image in
						image.resizable().scaledToFit()
							.clipShape(RoundedRectangle(cornerRadius: 18))
							.shadow(color: .black.opacity(0.5), radius: 20, y: 10)
					} placeholder: {
						Color.clear
					}
					.frame(height: proxy.size.height * 0.78)
					.padding(.trailing, proxy.size.width * 0.10)
				}
				if let logo = art?.logo {
					VStack {
						AsyncImage(url: PSNLibrary.sized(logo, width: 600)) { image in
							image.resizable().scaledToFit()
						} placeholder: {
							Color.clear
						}
						.frame(maxWidth: 300, maxHeight: 150)
						Spacer()
					}
					.padding(36)
				}
			}
		}
	}

	/// Of PlayStation echte gelaagde banner-art leverde (scherp tonen), of alleen de cover (fallback).
	private var hasStoreBackground: Bool { art?.background != nil }

	private var details: some View {
		VStack(alignment: .leading, spacing: 18) {
			HStack(spacing: 16) {
				Text(platformName)
					.font(.caption.weight(.semibold))
					.tracking(3)
					.foregroundStyle(.white.opacity(0.75))
				StatusPill(state: state, registered: registration != nil)
			}
			Text(host.name)
				.font(.system(size: 56, weight: .bold))
				.lineLimit(1)
			Label(host.address, systemImage: "wifi")
				.font(.callout)
				.foregroundStyle(.white.opacity(0.75))
			Spacer()
			HStack(spacing: 24) {
				Button(action: play) {
					Label(playTitle, systemImage: registration == nil ? "key" : "play.fill")
				}
				.buttonStyle(.borderedProminent)
				Button(action: manage) {
					Label("Consoles", systemImage: "slider.horizontal.3")
				}
			}
		}
		.foregroundStyle(.white)
	}

	/// PS5-targets zijn 1000000 en hoger (libchiaki `ChiakiTarget`)
	private var platformName: String {
		guard let registration else { return "PLAYSTATION" }
		return registration.target >= 1_000_000 ? "PLAYSTATION 5" : "PLAYSTATION 4"
	}

	private var playTitle: String {
		guard registration != nil else { return "Koppelen" }
		if case .online(let status) = state, status.power == .ready { return "Spelen" }
		return "Wekken en spelen"
	}
}

private struct StatusPill: View {
	let state: ProbeState?
	let registered: Bool

	var body: some View {
		let (text, color) = label
		HStack(spacing: 8) {
			Circle().fill(color).frame(width: 12, height: 12)
			Text(text).font(.caption.weight(.semibold))
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 6)
		.background(.black.opacity(0.35), in: Capsule())
	}

	private var label: (String, Color) {
		if !registered { return ("Niet gekoppeld", .gray) }
		switch state {
		case .checking, nil: return ("Kijken…", .gray)
		case .waking: return ("Wordt aangezet", .orange)
		case .online(let status):
			switch status.power {
			case .ready: return ("Aan", .green)
			case .standby: return ("Rustmodus", .yellow)
			case .unknown: return ("Onbekend", .gray)
			}
		case .unreachable: return ("Geen antwoord", .red)
		}
	}
}

// MARK: - Recent gespeeld

private struct GameTile: View {
	let game: PlayedGame
	let action: () -> Void

	private static let side: CGFloat = 250

	var body: some View {
		VStack(alignment: .leading, spacing: 14) {
			Button(action: action) {
				RemoteImage(url: PSNLibrary.sized(game.imageURL, width: 440))
					.frame(width: Self.side, height: Self.side)
					.clipShape(RoundedRectangle(cornerRadius: 18))
			}
			.tileButtonStyle()
			Text(game.name)
				.font(.callout.weight(.semibold))
				.lineLimit(1)
			if let played = game.lastPlayed {
				Label(Self.relative.localizedString(for: played, relativeTo: .now), systemImage: "clock.arrow.circlepath")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
		.frame(width: Self.side)
	}

	/// "1 week geleden"
	private static let relative: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()
}

// MARK: - Onderkant en achtergrond

private struct StatusLine: View {
	let library: LibraryStore.Phase

	var body: some View {
		HStack(spacing: 48) {
			item("IP", LocalAddress.ipv4() ?? "—")
			item("PSN", psn.0, color: psn.1)
			Spacer()
		}
		.font(.caption)
	}

	private var psn: (String, Color) {
		switch library {
		case .signedOut: ("Niet ingelogd", .gray)
		case .loading: ("Bezig…", .gray)
		case .ready: ("Bereikbaar", .green)
		case .failed: ("Niet bereikbaar", .red)
		}
	}

	private func item(_ title: String, _ value: String, color: Color? = nil) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(title).foregroundStyle(.secondary)
			HStack(spacing: 8) {
				if let color { Circle().fill(color).frame(width: 10, height: 10) }
				Text(value).monospacedDigit()
			}
		}
	}
}

/// Diepblauw verloop, zoals Akira
private struct HomeBackground: View {
	var body: some View {
		LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.32), Color(red: 0.05, green: 0.05, blue: 0.18)],
		               startPoint: .topLeading, endPoint: .bottomTrailing)
			.ignoresSafeArea()
	}
}

/// Plaatje van het web dat de hele ruimte vult; grijs vlak zolang het laadt.
private struct RemoteImage: View {
	let url: URL?

	var body: some View {
		AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
			if let image = phase.image {
				image.resizable().scaledToFill()
			} else {
				Rectangle().fill(.white.opacity(0.06))
			}
		}
	}
}

private extension View {
	/// Op de Apple TV de kaartstijl (zweeft en kantelt mee met de focus); elders gewoon.
	@ViewBuilder
	func tileButtonStyle() -> some View {
#if os(tvOS)
		buttonStyle(.card)
#else
		buttonStyle(.plain)
#endif
	}

	/// Groepeert focusbare items zodat de focus-engine er betrouwbaar naartoe en vanaf springt.
	/// Zonder dit blijft de focus in de horizontale games-rij hangen en kun je niet terug omhoog.
	@ViewBuilder
	func homeFocusSection() -> some View {
#if os(tvOS)
		focusSection()
#else
		self
#endif
	}
}

/// Eigen IPv4-adres op het thuisnetwerk (Wi-Fi of ethernet)
enum LocalAddress {
	static func ipv4() -> String? {
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0, let first = list else { return nil }
		defer { freeifaddrs(list) }
		for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
			let entry = pointer.pointee
			let flags = Int32(entry.ifa_flags)
			guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
			      let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET)
			else { continue }
			var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
			guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
			                  nil, 0, NI_NUMERICHOST) == 0
			else { continue }
			let text = String(cString: host)
			if text.hasPrefix("192.168.") || text.hasPrefix("10.") || text.hasPrefix("172.") { return text }
		}
		return nil
	}
}
