import Foundation
import os

/// PSN-login zonder wachtwoord: de tv toont een QR-code, de telefoon (PS App) keurt goed.
///
/// Nagebouwd naar chiaki-ng-core (AGPL-3.0), `src/core/psn/auth/qr_sign_in.cpp` en
/// `src/core/psn/auth/sign_in.cpp`, dezelfde route als Akira op de Switch:
///  1. Sony's inlogpagina ophalen en uit de JavaScript-bundel de registratie van
///     "passwordFreeSignin" lezen (client-ID/secret). Kwetsbaar: verandert Sony die pagina,
///     dan breekt dit (`layoutChanged`).
///  2. App-token (client_credentials), dan een ticket met een code van 6 cijfers.
///  3. De goedkeur-link als QR-code tonen; pollen tot Sony een NPSSO geeft.
///  4. Met de NPSSO de Remote Play-login (prompt=none) → code → token → user_id → account-ID.
/// Bewaard wordt de account-ID (door de aanroeper) en, via `PSNMobileAuth`, een refresh-token
/// voor de PlayStation-app-client. De NPSSO zelf wordt nergens opgeslagen.
final class PSNQRSignIn {
	enum Event {
		/// Toon deze link als QR-code; hij verloopt op `expires`.
		case waiting(url: URL, expires: Date)
		/// Goedgekeurd op de telefoon, account wordt opgehaald.
		case signingIn
	}

	struct Account {
		/// base64 van de user_id als 8 bytes little-endian; wat Remote Play nodig heeft
		let accountID: String
		let onlineID: String
	}

	enum SignInError: LocalizedError {
		case layoutChanged(String)
		case rateLimited
		case declined
		case expired
		case offline
		case unavailable(Int)
		case malformed(String)

		var errorDescription: String? {
			switch self {
			case .layoutChanged(let detail): "De inlogpagina van PlayStation is veranderd (\(detail)). Vul de account-ID zelf in."
			case .rateLimited: "PlayStation beperkt het aantal inlogpogingen. Wacht een paar minuten."
			case .declined: "Het inloggen is op je telefoon geweigerd."
			case .expired: "De code is verlopen voordat hij werd goedgekeurd."
			case .offline: "PlayStation is niet bereikbaar. Controleer de verbinding."
			case .unavailable(let status): "PlayStation gaf een onverwacht antwoord (\(status))."
			case .malformed(let what): "Onverwacht antwoord van PlayStation (\(what))."
			}
		}
	}

	private static let log = Logger(subsystem: "ChiakiRemote", category: "psn-qr")

	private static let pageURL = URL(string: "https://my.account.sony.com/sonyacct/signin/")!
	private static let accountSite = "my.account.sony.com"
	private static let tokenURL = URL(string: "https://ca.account.sony.com/api/authz/v3/oauth/token")!
	private static let ticketURL = URL(string: "https://ca.account.sony.com/api/authn/v3/sso/ticket/webSignin")!
	private static let pollURL = URL(string: "https://ca.account.sony.com/api/authn/v3/sso")!
	private static let approvalPage = "https://id.sonyentertainmentnetwork.com/id/PSsignin/"
	private static let authorizeURL = "https://ca.account.sony.com/api/authz/v3/oauth/authorize"
	private static let legacyTokenURL = "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token"
	private static let serviceEntity = "urn:service-entity:psn"
	private static let requiredScope = "oauth:create_authn_ticket_for_web_signin"
	private static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

	// Remote Play-client, dezelfde als chiaki-ng
	private static let rpClientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
	private static let rpClientSecret = "mvaiZkRsAsI1IBkY"
	private static let rpRedirect = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
	private static let rpScope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"

	// Foutcodes bij het pollen
	private static let codePending = 5104
	private static let codeDeclined = 5106
	private static let codeVerification = 4097
	private static let lapsedCodes: Set<Int> = [4421, 4607, 4608, 4621, 5102]
	private static let ticketAttempts = 5

	private let session: URLSession
	private let deviceName: String

	init(deviceName: String) {
		let config = URLSessionConfiguration.ephemeral
		config.httpShouldSetCookies = false
		config.httpCookieAcceptPolicy = .never
		config.timeoutIntervalForRequest = 20
		session = URLSession(configuration: config)
		self.deviceName = deviceName
	}

	/// Loopt de hele login door. `onEvent` krijgt de QR-link (ook bij een nieuwe code).
	func run(onEvent: @escaping @MainActor (Event) -> Void) async throws -> Account {
		let registration = try await registration()
		var token = try await applicationToken(registration)
		var attempts = 0
		while true {
			try Task.checkCancellation()
			attempts += 1
			if attempts > Self.ticketAttempts { throw SignInError.expired }
			let ticket = try await openTicket(token)
			await onEvent(.waiting(url: ticket.approvalURL, expires: Date().addingTimeInterval(ticket.expiresIn)))
			switch try await settle(token: token, ticket: ticket) {
			case .approved(let npsso):
				await onEvent(.signingIn)
				let signedIn = try await account(npsso: npsso)
				// Zelfde NPSSO ook naar de PlayStation-app-client: "recent gespeeld" en game-art.
				// Niet fataal: koppelen en spelen werken ook zonder.
				do {
					try await PSNMobileAuth.shared.link(npsso: npsso)
				} catch {
					Self.log.error("PSN-bibliotheek niet gekoppeld: \(error.localizedDescription)")
				}
				return signedIn
			case .lapsed:
				continue
			case .verification:
				token = try await applicationToken(registration)
			}
		}
	}

	// MARK: - Stap 1: registratie uit Sony's inlogpagina

	struct Registration {
		let clientID: String
		let clientSecret: String
		let scope: String
	}

	private func registration() async throws -> Registration {
		let (pageData, pageStatus) = try await send(URLRequest(url: Self.pageURL))
		guard pageStatus == 200, let page = String(data: pageData, encoding: .utf8) else {
			throw SignInError.unavailable(pageStatus)
		}
		let bundleURL = try Self.bundleURL(in: page)
		let (bundleData, bundleStatus) = try await send(URLRequest(url: bundleURL))
		guard bundleStatus == 200, let bundle = String(data: bundleData, encoding: .utf8) else {
			throw SignInError.unavailable(bundleStatus)
		}
		return try Self.registration(in: bundle)
	}

	/// De ene `<script src=".../assets/app.bundle.js">` op de pagina, op Sony's eigen site.
	static func bundleURL(in page: String) throws -> URL {
		var found: URL?
		var rest = page[...]
		while let tag = rest.range(of: "<script") {
			guard let close = rest[tag.upperBound...].firstIndex(of: ">") else { break }
			let attributes = rest[tag.upperBound..<close]
			rest = rest[close...]
			guard let src = attributes.range(of: " src=") else { continue }
			var value = attributes[src.upperBound...]
			guard let quote = value.first, quote == "\"" || quote == "'" else { continue }
			value = value.dropFirst()
			guard let end = value.firstIndex(of: quote) else { continue }
			let source = String(value[..<end])
			guard source.hasSuffix("/assets/app.bundle.js") else { continue }
			guard !source.contains(".."),
			      let url = URL(string: source, relativeTo: pageURL)?.absoluteURL,
			      url.scheme == "https", url.host?.lowercased() == accountSite
			else { throw SignInError.layoutChanged("bundel buiten Sony's site") }
			if let found, found != url { throw SignInError.layoutChanged("meer dan één bundel") }
			found = url
		}
		guard let found else { throw SignInError.layoutChanged("geen bundel op de pagina") }
		return found
	}

	/// Het platte object `passwordFreeSignin:{...}` in de bundel.
	static func registration(in bundle: String) throws -> Registration {
		let opening = "passwordFreeSignin:{"
		guard let start = bundle.range(of: opening),
		      bundle.range(of: opening, range: start.upperBound..<bundle.endIndex) == nil,
		      let close = bundle[start.upperBound...].firstIndex(of: "}")
		else { throw SignInError.layoutChanged("geen registratie in de bundel") }
		let object = String(bundle[start.upperBound..<close])
		guard !object.contains("{"), member("grantType", in: object) == "client_credentials" else {
			throw SignInError.layoutChanged("andere registratievorm")
		}
		guard let id = member("clientId", in: object).flatMap(unfolded), !id.isEmpty,
		      let secret = member("clientSecret", in: object).flatMap(unfolded), !secret.isEmpty
		else { throw SignInError.layoutChanged("client niet te ontcijferen") }
		guard let scopes = scopes(in: object), scopes.contains(requiredScope) else {
			throw SignInError.layoutChanged("scope ontbreekt")
		}
		return Registration(clientID: id, clientSecret: secret, scope: scopes.joined(separator: " "))
	}

	/// Waarde van `key:"..."` aan het begin van het object of na een komma; precies één keer.
	private static func member(_ key: String, in object: String) -> String? {
		var values: [String] = []
		var search = object.startIndex..<object.endIndex
		while let hit = object.range(of: key + ":", range: search) {
			search = hit.upperBound..<object.endIndex
			let opens = hit.lowerBound == object.startIndex || object[object.index(before: hit.lowerBound)] == ","
			guard opens else { continue }
			let after = object[hit.upperBound...]
			guard after.first == "\"" else { return nil }
			let body = after.dropFirst()
			guard let end = body.firstIndex(of: "\"") else { return nil }
			let text = String(body[..<end])
			if text.contains("\\") { return nil }
			values.append(text)
		}
		return values.count == 1 ? values[0] : nil
	}

	private static func scopes(in object: String) -> [String]? {
		guard let hit = object.range(of: "scopes:["),
		      let end = object[hit.upperBound...].firstIndex(of: "]")
		else { return nil }
		let json = "[" + object[hit.upperBound..<end] + "]"
		return try? JSONDecoder().decode([String].self, from: Data(json.utf8))
	}

	/// Sony's verpakking: base64, bytes omgekeerd, nog een keer base64.
	/// De tussenstap bevat een regeleinde (gemeten 2026-11-29): base64-decoders moeten dat negeren,
	/// anders mislukt het hier terwijl de pagina gewoon klopt.
	static func unfolded(_ encoded: String) -> String? {
		guard let outer = Data(base64Encoded: padded(encoded), options: .ignoreUnknownCharacters) else { return nil }
		let reversed = String(decoding: outer.reversed(), as: UTF8.self)
		guard let inner = Data(base64Encoded: padded(reversed), options: .ignoreUnknownCharacters) else { return nil }
		return String(data: inner, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	/// Alleen base64-tekens houden en aanvullen tot een veelvoud van 4
	private static func padded(_ text: String) -> String {
		let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
		let clean = String(text.filter { allowed.contains($0) })
		let remainder = clean.count % 4
		return remainder == 0 ? clean : clean + String(repeating: "=", count: 4 - remainder)
	}

	// MARK: - Stap 2: app-token en ticket

	private func applicationToken(_ registration: Registration) async throws -> String {
		var request = URLRequest(url: Self.tokenURL)
		request.httpMethod = "POST"
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		request.httpBody = Self.form([
			"grant_type": "client_credentials",
			"client_id": registration.clientID,
			"client_secret": registration.clientSecret,
			"scope": registration.scope,
		])
		let (data, status) = try await send(request)
		if status == 429 { throw SignInError.rateLimited }
		guard status == 200 else { throw SignInError.unavailable(status) }
		guard let token = Self.json(data)?["access_token"] as? String, !token.isEmpty else {
			throw SignInError.malformed("app-token")
		}
		return token
	}

	private struct Ticket {
		let handle: String
		let approvalURL: URL
		let interval: TimeInterval
		let expiresIn: TimeInterval
	}

	private func openTicket(_ token: String) async throws -> Ticket {
		var request = URLRequest(url: Self.ticketURL)
		request.httpMethod = "POST"
		request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try JSONSerialization.data(withJSONObject: ["device_name": deviceName])
		let (data, status, response) = try await sendWithResponse(request)
		if status == 429 { throw SignInError.rateLimited }
		guard status == 201 else { throw SignInError.unavailable(status) }
		guard let reply = Self.json(data),
		      let handle = reply["authentication_ticket"] as? String, !handle.isEmpty,
		      let code = reply["user_code"] as? String, code.count == 6, code.allSatisfy(\.isNumber),
		      let interval = (reply["interval"] as? NSNumber)?.doubleValue, interval > 0, interval <= 600,
		      let expires = (reply["expires_in"] as? NSNumber)?.doubleValue, expires > 0, expires <= 86_400,
		      let correlation = response.value(forHTTPHeaderField: "X-Psn-Correlation-Id")?
		          .trimmingCharacters(in: .whitespaces), !correlation.isEmpty
		else { throw SignInError.malformed("ticket") }
		var url = URLComponents(string: Self.approvalPage)!
		url.queryItems = [
			URLQueryItem(name: "code", value: code),
			URLQueryItem(name: "cid", value: correlation),
			URLQueryItem(name: "service_entity", value: Self.serviceEntity),
			URLQueryItem(name: "elements_visibility", value: "psportal"),
		]
		return Ticket(handle: handle, approvalURL: url.url!, interval: interval, expiresIn: expires)
	}

	// MARK: - Stap 3: pollen tot goedkeuring

	private enum Outcome {
		case approved(npsso: String)
		case lapsed
		case verification
	}

	private func settle(token: String, ticket: Ticket) async throws -> Outcome {
		let deadline = Date().addingTimeInterval(ticket.expiresIn)
		var pause = ticket.interval
		while true {
			let left = deadline.timeIntervalSinceNow
			try await Task.sleep(nanoseconds: UInt64(max(0, min(pause, left)) * 1_000_000_000))
			if Date() >= deadline { return .lapsed }
			pause = ticket.interval

			var request = URLRequest(url: Self.pollURL)
			request.httpMethod = "POST"
			request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try JSONSerialization.data(withJSONObject: [
				"authentication_type": "authentication_ticket",
				"authentication_ticket": ticket.handle,
			])
			let (data, status, response) = try await sendWithResponse(request)
			if status == 429 {
				guard let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init), wait <= 3600 else {
					throw SignInError.rateLimited
				}
				pause = max(ticket.interval, wait)
				continue
			}
			if status == 200 {
				guard let npsso = Self.json(data)?["npsso"] as? String, !npsso.isEmpty else {
					throw SignInError.malformed("npsso")
				}
				return .approved(npsso: npsso)
			}
			guard let code = (Self.json(data)?["error_code"] as? NSNumber)?.intValue else {
				throw SignInError.unavailable(status)
			}
			switch code {
			case Self.codePending where status == 400: continue
			case Self.codeDeclined: throw SignInError.declined
			case Self.codeVerification: return .verification
			case _ where Self.lapsedCodes.contains(code): return .lapsed
			default:
				Self.log.error("onverwachte foutcode bij pollen: \(code)")
				throw SignInError.unavailable(status)
			}
		}
	}

	// MARK: - Stap 4: NPSSO → Remote Play-token → account-ID

	private func account(npsso: String) async throws -> Account {
		let duid = "0000000700410080" + (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
		var authorize = URLComponents(string: Self.authorizeURL)!
		authorize.queryItems = [
			URLQueryItem(name: "client_id", value: Self.rpClientID),
			URLQueryItem(name: "redirect_uri", value: Self.rpRedirect),
			URLQueryItem(name: "scope", value: Self.rpScope),
			URLQueryItem(name: "response_type", value: "code"),
			URLQueryItem(name: "access_type", value: "offline"),
			URLQueryItem(name: "service_entity", value: Self.serviceEntity),
			URLQueryItem(name: "duid", value: duid),
			URLQueryItem(name: "smcid", value: "remoteplay"),
			URLQueryItem(name: "layout_type", value: "popup"),
			URLQueryItem(name: "PlatformPrivacyWs1", value: "minimal"),
			URLQueryItem(name: "no_captcha", value: "true"),
			URLQueryItem(name: "cid", value: UUID().uuidString.lowercased()),
		]
		var request = URLRequest(url: authorize.url!)
		request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
		request.setValue("npsso=\(npsso)", forHTTPHeaderField: "Cookie")
		let (_, status, response) = try await sendWithResponse(request, followRedirects: false)
		guard [302, 303, 307, 308].contains(status) else {
			throw status == 200 ? SignInError.malformed("vraagt om interactief inloggen") : SignInError.unavailable(status)
		}
		guard let location = response.value(forHTTPHeaderField: "Location"),
		      location.hasPrefix(Self.rpRedirect),
		      let code = URLComponents(string: location)?.queryItems?.first(where: { $0.name == "code" })?.value,
		      !code.isEmpty
		else { throw SignInError.malformed("autorisatiecode") }

		var tokenRequest = URLRequest(url: Self.tokenURL)
		tokenRequest.httpMethod = "POST"
		tokenRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		tokenRequest.httpBody = Self.form([
			"grant_type": "authorization_code",
			"code": code,
			"redirect_uri": Self.rpRedirect,
			"scope": Self.rpScope,
			"client_id": Self.rpClientID,
			"client_secret": Self.rpClientSecret,
		])
		let (tokenData, tokenStatus) = try await send(tokenRequest)
		guard tokenStatus == 200 else { throw SignInError.unavailable(tokenStatus) }
		guard let accessToken = Self.json(tokenData)?["access_token"] as? String, !accessToken.isEmpty else {
			throw SignInError.malformed("toegangstoken")
		}

		let escaped = accessToken.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? accessToken
		var infoRequest = URLRequest(url: URL(string: "\(Self.legacyTokenURL)/\(escaped)")!)
		let basic = Data("\(Self.rpClientID):\(Self.rpClientSecret)".utf8).base64EncodedString()
		infoRequest.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
		infoRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
		let (infoData, infoStatus) = try await send(infoRequest)
		guard infoStatus == 200 else { throw SignInError.unavailable(infoStatus) }
		guard let info = Self.json(infoData),
		      let userID = (info["user_id"] as? String).flatMap(UInt64.init)
		else { throw SignInError.malformed("user_id") }
		return Account(accountID: Self.accountID(fromUserID: userID),
		               onlineID: info["online_id"] as? String ?? "")
	}

	/// user_id als 8 bytes little-endian, in base64 (bijv. 4899816365861128996 → JEvMPwal/0M=)
	static func accountID(fromUserID userID: UInt64) -> String {
		withUnsafeBytes(of: userID.littleEndian) { Data($0) }.base64EncodedString()
	}

	// MARK: - HTTP

	private func send(_ request: URLRequest) async throws -> (Data, Int) {
		let (data, status, _) = try await sendWithResponse(request)
		return (data, status)
	}

	private func sendWithResponse(_ request: URLRequest, followRedirects: Bool = true) async throws -> (Data, Int, HTTPURLResponse) {
		var request = request
		request.httpShouldHandleCookies = false
		do {
			let (data, response) = followRedirects
				? try await session.data(for: request)
				: try await session.data(for: request, delegate: NoRedirect())
			guard let http = response as? HTTPURLResponse else { throw SignInError.offline }
			return (data, http.statusCode, http)
		} catch is CancellationError {
			throw CancellationError()
		} catch let error as SignInError {
			throw error
		} catch let error as URLError where error.code == .cancelled {
			throw CancellationError()
		} catch {
			Self.log.error("verzoek mislukt: \(error.localizedDescription)")
			throw SignInError.offline
		}
	}

	private final class NoRedirect: NSObject, URLSessionTaskDelegate {
		func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
		                newRequest request: URLRequest) async -> URLRequest? { nil }
	}

	private static func form(_ fields: [String: String]) -> Data {
		var allowed = CharacterSet.alphanumerics
		allowed.insert(charactersIn: "-._~")
		let body = fields.map { key, value in
			"\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
		}.joined(separator: "&")
		return Data(body.utf8)
	}

	private static func json(_ data: Data) -> [String: Any]? {
		(try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
	}
}
