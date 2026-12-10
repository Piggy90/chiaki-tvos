import Foundation
import os
import Security

/// Toegang tot het PSN-account voor "recent gespeeld" en game-art: een token van de
/// PlayStation-app-client, zoals chiaki-ng-core (`src/core/psn/auth/sign_in.cpp`) en
/// akira-companion (`internal/psn/auth_mobile.go`) dat doen.
///
/// Bij het inloggen met de QR-code levert Sony een NPSSO. Die wordt hier één keer ingewisseld
/// voor een refresh-token; alleen dát wordt bewaard, niet de NPSSO (die geeft veel meer toegang).
/// Het refresh-token staat in de Keychain van dit apparaat, niet in iCloud: Sony geeft bij elke
/// verversing een nieuw token, twee apparaten met één token zouden elkaar uitloggen.
actor PSNMobileAuth {
	static let shared = PSNMobileAuth()
	/// Gepost (op de main thread) als er is in- of uitgelogd.
	static let changed = Notification.Name("PSNMobileAuthChanged")

	enum AuthError: LocalizedError {
		case signedOut
		case expired
		case offline
		case unavailable(Int)
		case malformed(String)

		var errorDescription: String? {
			switch self {
			case .signedOut: "Niet ingelogd bij PlayStation."
			case .expired: "De PlayStation-login is verlopen. Log opnieuw in met de QR-code."
			case .offline: "PlayStation is niet bereikbaar."
			case .unavailable(let status): "PlayStation gaf een onverwacht antwoord (\(status))."
			case .malformed(let what): "Onverwacht antwoord van PlayStation (\(what))."
			}
		}
	}

	private static let log = Logger(subsystem: "ChiakiRemote", category: "psn-mobile")

	private static let authorizeURL = "https://ca.account.sony.com/api/authz/v3/oauth/authorize"
	private static let tokenURL = URL(string: "https://ca.account.sony.com/api/authz/v3/oauth/token")!
	private static let clientID = "09515159-7237-4370-9b40-3806e67c0891"
	private static let clientSecret = "ucPjka5tntB2KqsP"
	private static let redirect = "com.scee.psxandroid.scecompcall://redirect"
	private static let scope = "psn:mobile.v2.core psn:clientapp"
	private static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"

	private var accessToken: String?
	private var accessExpiry = Date.distantPast
	private let session: URLSession

	private init() {
		let config = URLSessionConfiguration.ephemeral
		config.httpShouldSetCookies = false
		config.httpCookieAcceptPolicy = .never
		config.timeoutIntervalForRequest = 20
		session = URLSession(configuration: config)
	}

	/// Er staat een refresh-token; zegt niets over of het nog geldig is.
	nonisolated static var isSignedIn: Bool { TokenVault.read() != nil }

	/// NPSSO (net uit de QR-login) → autorisatiecode → tokens. Bewaart het refresh-token.
	func link(npsso: String) async throws {
		var authorize = URLComponents(string: Self.authorizeURL)!
		authorize.queryItems = [
			URLQueryItem(name: "access_type", value: "offline"),
			URLQueryItem(name: "client_id", value: Self.clientID),
			URLQueryItem(name: "redirect_uri", value: Self.redirect),
			URLQueryItem(name: "response_type", value: "code"),
			URLQueryItem(name: "scope", value: Self.scope),
		]
		var request = URLRequest(url: authorize.url!)
		request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
		request.setValue("npsso=\(npsso)", forHTTPHeaderField: "Cookie")
		let (_, status, response) = try await send(request, followRedirects: false)
		guard [302, 303, 307, 308].contains(status) else { throw AuthError.unavailable(status) }
		guard let location = response.value(forHTTPHeaderField: "Location"),
		      location.hasPrefix(Self.redirect),
		      let code = URLComponents(string: location)?.queryItems?.first(where: { $0.name == "code" })?.value,
		      !code.isEmpty
		else { throw AuthError.malformed("autorisatiecode") }

		try await exchange([
			"grant_type": "authorization_code",
			"code": code,
			"redirect_uri": Self.redirect,
		])
		await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
	}

	/// Een geldig toegangstoken; ververst met het refresh-token als dat nodig is.
	func token() async throws -> String {
		if let accessToken, accessExpiry.timeIntervalSinceNow > 60 { return accessToken }
		guard let refresh = TokenVault.read() else { throw AuthError.signedOut }
		try await exchange([
			"grant_type": "refresh_token",
			"refresh_token": refresh,
			"scope": Self.scope,
		])
		guard let accessToken else { throw AuthError.malformed("toegangstoken") }
		return accessToken
	}

	/// Een dienst weigerde het token (401/403): de volgende aanvraag ververst eerst.
	func invalidate() {
		accessToken = nil
		accessExpiry = .distantPast
	}

	func signOut() async {
		invalidate()
		TokenVault.delete()
		await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
	}

	private func exchange(_ fields: [String: String]) async throws {
		var fields = fields
		fields["token_format"] = "jwt"
		var request = URLRequest(url: Self.tokenURL)
		request.httpMethod = "POST"
		request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
		let basic = Data("\(Self.clientID):\(Self.clientSecret)".utf8).base64EncodedString()
		request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
		request.httpBody = Self.form(fields)
		let (data, status, _) = try await send(request)
		if fields["grant_type"] == "refresh_token", status == 400 || status == 401 {
			// invalid_grant: refresh-token verlopen of ingetrokken
			Self.log.error("refresh-token geweigerd (\(status)), uitgelogd")
			invalidate()
			TokenVault.delete()
			await MainActor.run { NotificationCenter.default.post(name: Self.changed, object: nil) }
			throw AuthError.expired
		}
		guard status == 200 else { throw AuthError.unavailable(status) }
		guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
		      let access = reply["access_token"] as? String, !access.isEmpty
		else { throw AuthError.malformed("tokens") }
		let lifetime = (reply["expires_in"] as? NSNumber)?.doubleValue ?? 3600
		accessToken = access
		accessExpiry = Date().addingTimeInterval(lifetime)
		if let refresh = reply["refresh_token"] as? String, !refresh.isEmpty {
			TokenVault.write(refresh)
		} else if TokenVault.read() == nil {
			throw AuthError.malformed("refresh-token")
		}
	}

	// MARK: - HTTP

	private func send(_ request: URLRequest, followRedirects: Bool = true) async throws -> (Data, Int, HTTPURLResponse) {
		var request = request
		request.httpShouldHandleCookies = false
		do {
			let (data, response) = followRedirects
				? try await session.data(for: request)
				: try await session.data(for: request, delegate: NoRedirect())
			guard let http = response as? HTTPURLResponse else { throw AuthError.offline }
			return (data, http.statusCode, http)
		} catch let error as AuthError {
			throw error
		} catch is CancellationError {
			throw CancellationError()
		} catch let error as URLError where error.code == .cancelled {
			throw CancellationError()
		} catch {
			Self.log.error("verzoek mislukt: \(error.localizedDescription)")
			throw AuthError.offline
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
}

/// Het refresh-token in de Keychain, alleen op dit apparaat.
private enum TokenVault {
	private static let service = "ChiakiRemote.psn"
	private static let account = "mobileRefreshToken"

	private static var query: [String: Any] {
		[kSecClass as String: kSecClassGenericPassword,
		 kSecAttrService as String: service,
		 kSecAttrAccount as String: account]
	}

	static func read() -> String? {
		var query = query
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: AnyObject?
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
		      let data = result as? Data
		else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func write(_ token: String) {
		SecItemDelete(query as CFDictionary)
		var add = query
		add[kSecValueData as String] = Data(token.utf8)
		add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		SecItemAdd(add as CFDictionary, nil)
	}

	static func delete() {
		SecItemDelete(query as CFDictionary)
	}
}
