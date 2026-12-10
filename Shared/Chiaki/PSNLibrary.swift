import Foundation
import os

/// Een game uit de speelgeschiedenis van het account.
struct PlayedGame: Codable, Identifiable, Hashable {
	enum Platform: String, Codable { case ps5, ps4, other }

	var id: String { titleID }
	let titleID: String
	let name: String
	/// Vierkante cover
	let imageURL: URL?
	let platform: Platform
	let lastPlayed: Date?
	let conceptID: String?
}

/// Artwork voor de banner. Gelaagd (achtergrond + personage + logo) als de PlayStation Store dat
/// heeft, anders alleen een brede cover.
struct BannerArt: Codable, Equatable {
	let titleID: String
	let background: URL?
	let hero: URL?
	let logo: URL?
}

/// Sony's speelgeschiedenis en store-artwork, met een token van `PSNMobileAuth`.
/// Nagebouwd naar chiaki-ng-core (AGPL-3.0): `src/core/psn/rest/gamelist/gamelist.cpp`,
/// `src/core/psn/graphql/sender.cpp` en `src/core/catalog/adapters/ps/store_details.hpp`.
enum PSNLibrary {
	enum LibraryError: LocalizedError {
		case unavailable(Int)
		case malformed(String)

		var errorDescription: String? {
			switch self {
			case .unavailable(let status): "PlayStation gaf een onverwacht antwoord (\(status))."
			case .malformed(let what): "Onverwacht antwoord van PlayStation (\(what))."
			}
		}
	}

	private static let log = Logger(subsystem: "ChiakiRemote", category: "psn-library")
	private static let gamelistURL = "https://m.np.playstation.com/api/gamelist/v2/users/me/titles"
	private static let graphqlURL = "https://m.np.playstation.com/api/graphql/v1/op"
	/// Persisted query `metGetConceptById` (chiaki-ng-core, authenticated/operations.hpp)
	private static let conceptQueryHash = "84b113e0c67e763f2f8bb2dbfc8f3d6cbc116d4c54ee33bf5cc42204ffde0feb"
	private static let appName = "PlayStationApp"
	private static let appVersion = "26.9.2"

	private static let session: URLSession = {
		let config = URLSessionConfiguration.ephemeral
		config.timeoutIntervalForRequest = 20
		config.httpCookieAcceptPolicy = .never
		return URLSession(configuration: config)
	}()

	// MARK: - Speelgeschiedenis

	/// De laatst gespeelde games, nieuwste eerst. Eén pagina (50) is genoeg voor de rij.
	static func playedGames() async throws -> [PlayedGame] {
		var url = URLComponents(string: gamelistURL)!
		url.queryItems = [URLQueryItem(name: "limit", value: "50"), URLQueryItem(name: "offset", value: "0")]
		var request = URLRequest(url: url.url!)
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		let data = try await authorized(request)
		guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
		      let titles = reply["titles"] as? [[String: Any]]
		else { throw LibraryError.malformed("titles") }
		let games = titles.compactMap(game)
		return games.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
	}

	private static func game(_ title: [String: Any]) -> PlayedGame? {
		guard let titleID = title["titleId"] as? String, !titleID.isEmpty else { return nil }
		let name = nonEmpty(title["localizedName"]) ?? nonEmpty(title["name"]) ?? titleID
		let image = (nonEmpty(title["localizedImageUrl"]) ?? nonEmpty(title["imageUrl"])).flatMap(URL.init(string:))
		let platform: PlayedGame.Platform = switch (title["category"] as? String) ?? "" {
		case "ps5_native_game": .ps5
		case "ps4_game": .ps4
		default: .other
		}
		let concept = title["concept"] as? [String: Any]
		let conceptID = (concept?["id"] as? NSNumber)?.stringValue ?? nonEmpty(concept?["id"])
		return PlayedGame(titleID: titleID, name: name, imageURL: image, platform: platform,
		                  lastPlayed: (title["lastPlayedDateTime"] as? String).flatMap(date), conceptID: conceptID)
	}

	// MARK: - Artwork

	/// Banner-art van een game uit de PlayStation Store; nil als de store niets bruikbaars heeft.
	static func bannerArt(for game: PlayedGame) async throws -> BannerArt? {
		guard let conceptID = game.conceptID else { return nil }
		let variables = try String(decoding: JSONSerialization.data(withJSONObject: ["conceptId": conceptID]), as: UTF8.self)
		let extensions = try String(decoding: JSONSerialization.data(withJSONObject: [
			"persistedQuery": ["version": 1, "sha256Hash": conceptQueryHash],
		]), as: UTF8.self)
		var url = URLComponents(string: graphqlURL)!
		url.percentEncodedQuery = [
			("operationName", "metGetConceptById"),
			("variables", variables),
			("extensions", extensions),
		].map { "\($0)=\(strict($1))" }.joined(separator: "&")
		var request = URLRequest(url: url.url!)
		request.setValue("\(appName)/\(appVersion)", forHTTPHeaderField: "X-Psn-App-Ver")
		request.setValue(appName, forHTTPHeaderField: "apollographql-client-name")
		request.setValue(appVersion, forHTTPHeaderField: "apollographql-client-version")
		request.setValue("false", forHTTPHeaderField: "disable_query_whitelist")
		request.setValue(storeLocale, forHTTPHeaderField: "x-psn-store-locale-override")
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		let data = try await authorized(request)
		guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
		      let payload = reply["data"] as? [String: Any],
		      let concept = payload["conceptRetrieve"] as? [String: Any]
		else {
			log.error("geen conceptRetrieve voor \(conceptID)")
			return nil
		}
		var media = images(in: concept["media"])
		if let product = concept["defaultProduct"] as? [String: Any] { media += images(in: product["media"]) }
		func first(_ role: String) -> URL? { media.first { $0.role == role }?.url }

		let logo = first("LOGO")
		if let background = first("BACKGROUND_LAYER_ART"), let hero = first("HERO_CHARACTER") {
			return BannerArt(titleID: game.titleID, background: background, hero: hero, logo: logo)
		}
		if let cover = first("GAMEHUB_COVER_ART") ?? first("MASTER") ?? first("BACKGROUND_LAYER_ART") {
			return BannerArt(titleID: game.titleID, background: cover, hero: nil, logo: logo)
		}
		return nil
	}

	/// Store-media: elke entry met `role`, `type` en `url`, ook geneste `media`.
	private static func images(in value: Any?) -> [(role: String, url: URL)] {
		guard let entries = value as? [[String: Any]] else { return [] }
		var found: [(role: String, url: URL)] = []
		for entry in entries {
			if let role = entry["role"] as? String, (entry["type"] as? String) == "IMAGE",
			   let url = nonEmpty(entry["url"]).flatMap(URL.init(string:)) {
				found.append((role, url))
			}
			found += images(in: entry["media"])
		}
		return found
	}

	/// PS-afbeeldingen kunnen in een kleinere breedte (`?w=`), scheelt veel bij een rij covers.
	static func sized(_ url: URL?, width: Int) -> URL? {
		guard let url, url.host == "image.api.playstation.com", url.query == nil else { return url }
		return URL(string: url.absoluteString + "?w=\(width)")
	}

	// MARK: - Hulp

	private static func authorized(_ request: URLRequest) async throws -> Data {
		for attempt in 0..<2 {
			var signed = request
			let token = try await PSNMobileAuth.shared.token()
			signed.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
			let (data, response) = try await fetch(signed)
			let status = (response as? HTTPURLResponse)?.statusCode ?? 0
			if (status == 401 || status == 403) && attempt == 0 {
				// token verlopen of ingetrokken: één keer verversen en opnieuw
				await PSNMobileAuth.shared.invalidate()
				continue
			}
			guard status == 200 else { throw LibraryError.unavailable(status) }
			return data
		}
		throw LibraryError.unavailable(401)
	}

	private static func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
		do {
			return try await session.data(for: request)
		} catch let error as URLError where error.code == .cancelled {
			throw CancellationError()
		} catch is CancellationError {
			throw CancellationError()
		} catch {
			throw PSNMobileAuth.AuthError.offline
		}
	}

	/// bijv. "nl-NL"
	private static var storeLocale: String {
		let language = Locale.current.language.languageCode?.identifier ?? "en"
		let region = Locale.current.region?.identifier ?? "US"
		return "\(language)-\(region)"
	}

	private static func strict(_ value: String) -> String {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")
		return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
	}

	private static func nonEmpty(_ value: Any?) -> String? {
		guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
		return text
	}

	/// "2026-11-30T19:22:11.45Z", met of zonder fracties
	private static func date(_ text: String) -> Date? {
		let precise = ISO8601DateFormatter()
		precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		return precise.date(from: text) ?? ISO8601DateFormatter().date(from: text)
	}
}
