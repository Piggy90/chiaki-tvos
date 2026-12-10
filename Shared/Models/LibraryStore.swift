import Foundation
import Observation
import os

/// "Recent gespeeld" en de banner van het beginscherm. Houdt een kopie op schijf bij, zodat het
/// scherm bij het starten meteen gevuld is en daarna stil ververst.
@MainActor @Observable
final class LibraryStore {
	enum Phase: Equatable {
		/// Geen PlayStation-login met bibliotheektoegang (oude login of nooit ingelogd)
		case signedOut
		case loading
		case ready
		case failed(String)
	}

	private(set) var phase: Phase
	private(set) var games: [PlayedGame] = []
	private(set) var banner: BannerArt?
	private(set) var updated: Date?

	/// Zoveel covers in de rij, zoals Akira
	static let shelfSize = 12
	/// Niet vaker dan dit vanzelf verversen
	private static let freshness: TimeInterval = 5 * 60
	private static let log = Logger(subsystem: "ChiakiRemote", category: "library")

	@ObservationIgnored private var observer: NSObjectProtocol?
	@ObservationIgnored private var running: Task<Void, Never>?

	init() {
		let cached = Self.readCache()
		let loaded = cached?.games ?? []
		games = loaded
		banner = cached?.banner
		updated = cached?.updated
		phase = PSNMobileAuth.isSignedIn ? (loaded.isEmpty ? .loading : .ready) : .signedOut
		observer = NotificationCenter.default.addObserver(forName: PSNMobileAuth.changed, object: nil, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else { return }
				if PSNMobileAuth.isSignedIn {
					Task { await self.refresh(force: true) }
				} else {
					self.clear()
				}
			}
		}
	}

	/// Games voor de rij: PS5 en PS4 (een PS5 speelt beide), nieuwste eerst.
	var shelf: [PlayedGame] {
		Array(games.filter { $0.platform != .other }.prefix(Self.shelfSize))
	}

	func refresh(force: Bool = false) async {
		guard PSNMobileAuth.isSignedIn else {
			phase = .signedOut
			return
		}
		if !force, let updated, Date().timeIntervalSince(updated) < Self.freshness, phase == .ready { return }
		if let running {
			await running.value
			return
		}
		let task = Task { await load() }
		running = task
		await task.value
		running = nil
	}

	func signOut() async {
		await PSNMobileAuth.shared.signOut()
	}

	private func load() async {
		if games.isEmpty { phase = .loading }
		do {
			let played = try await PSNLibrary.playedGames()
			games = played
			let shelf = shelf
			if shelf.isEmpty {
				banner = nil
			} else if banner == nil || !shelf.contains(where: { $0.titleID == banner?.titleID }) {
				// Niet elke titel heeft gelaagde store-art; pak de eerste recente game die het wél heeft.
				var found: BannerArt?
				for game in shelf.prefix(6) {
					if let art = try? await PSNLibrary.bannerArt(for: game) { found = art; break }
				}
				banner = found
			}
			updated = Date()
			phase = .ready
			writeCache()
		} catch is CancellationError {
			return
		} catch PSNMobileAuth.AuthError.expired, PSNMobileAuth.AuthError.signedOut {
			clear()
		} catch {
			Self.log.error("bibliotheek niet geladen: \(error.localizedDescription)")
			// Oude lijst blijft staan; alleen zonder lijst een foutmelding
			phase = games.isEmpty ? .failed(error.localizedDescription) : .ready
		}
	}

	private func clear() {
		games = []
		banner = nil
		updated = nil
		phase = .signedOut
		try? FileManager.default.removeItem(at: Self.cacheURL)
	}

	// MARK: - Cache

	private struct Cache: Codable {
		var games: [PlayedGame]
		var banner: BannerArt?
		var updated: Date?
	}

	private static var cacheURL: URL {
		FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("psn-library.json")
	}

	private static func readCache() -> Cache? {
		guard PSNMobileAuth.isSignedIn, let data = try? Data(contentsOf: cacheURL) else { return nil }
		return try? JSONDecoder().decode(Cache.self, from: data)
	}

	private func writeCache() {
		guard let data = try? JSONEncoder().encode(Cache(games: games, banner: banner, updated: updated)) else { return }
		try? data.write(to: Self.cacheURL, options: .atomic)
	}
}
