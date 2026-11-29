import SwiftUI

/// Welkomstscherm bij de eerste start: uitleg, dan in drie stappen account → PS5 → koppelen.
/// Opzet naar Akira (chiaki-ng op de Switch), kleuren van het logo (Design/logo).
/// Elke stap ziet wat er al is (account-ID, PS5, koppeling), zodat een bestaande installatie
/// er in een paar klikken doorheen is. Opnieuw te openen via Instellingen.
struct WelcomeView: View {
	let onFinish: () -> Void

	@Environment(HostStore.self) private var store
	@Environment(AppSettings.self) private var settings
	@State private var step: Step = .welcome
	@State private var showingQRSignIn = false
	@State private var showingManualID = false
	@State private var showingAdd = false
	@State private var registering: ConsoleHost?

	enum Step: Int {
		case welcome, account, console, pair
	}

	var body: some View {
		ZStack {
			Brand.backdrop
			VStack(spacing: 40) {
				switch step {
				case .welcome: welcome
				case .account: account
				case .console: console
				case .pair: pair
				}
			}
			.frame(maxWidth: 1400)
			.padding(.horizontal, 80)
			.padding(.vertical, 60)
			.animation(.easeInOut(duration: 0.25), value: step)
		}
		.preferredColorScheme(.dark)
		.sheet(isPresented: $showingQRSignIn) {
			QRSignInView { account in settings.accountID = account.accountID }
		}
		.sheet(isPresented: $showingManualID) { ManualAccountIDView() }
		.sheet(isPresented: $showingAdd) { AddHostView { store.add($0) } }
		.sheet(item: $registering, onDismiss: { store.reloadRegistrations() }) { RegisterView(host: $0) }
	}

	// MARK: - Stap 0: welkom

	private var welcome: some View {
		VStack(spacing: 44) {
			Image("WelcomeLogo")
				.resizable()
				.scaledToFit()
				.frame(maxHeight: 340)
				.accessibilityLabel("Chiaki TV")
			Text("Speel je PS5 op de Apple TV")
				.font(.title2.weight(.semibold))
				.foregroundStyle(Brand.text)

			VStack(alignment: .leading, spacing: 22) {
				Requirement(icon: "wifi", text: "PS5 en Apple TV op hetzelfde thuisnetwerk")
				Requirement(icon: "playstation.logo", text: "Op de PS5: Instellingen › Systeem › Remote Play aan")
				Requirement(icon: "gamecontroller", text: "Een DualSense of DualShock gekoppeld aan de Apple TV")
			}
			.padding(36)
			.background(Brand.panel, in: RoundedRectangle(cornerRadius: 28))

#if os(tvOS)
			// De PS-knop zelf houdt tvOS voor zichzelf (Apple-menu), ook met preferredSystemGestureState
			Label("PS-knop nodig, bijv. om de PS5 uit te zetten? Druk touchpad + OPTIONS tegelijk.",
				systemImage: "lightbulb")
				.font(.callout)
				.foregroundStyle(.secondary)
#endif

			HStack(spacing: 30) {
				Button("Aan de slag") { step = .account }
					.brandPrimary()
				Button("Overslaan") { onFinish() }
			}
		}
	}

	// MARK: - Stap 1: account

	private var account: some View {
		VStack(spacing: 40) {
			StepHeader(number: 1, title: "Je PlayStation-account",
				text: "Voor het koppelen is je PSN-account-ID nodig. Je wachtwoord komt niet in de app.")

			HStack(alignment: .top, spacing: 40) {
				ChoiceTile(icon: "qrcode", title: "QR-code", badge: "Aanbevolen",
					text: "Scan de code met je telefoon en keur goed in de PS App. Niets typen.") {
					showingQRSignIn = true
				}
				ChoiceTile(icon: "character.cursor.ibeam", title: "Account-ID invullen", badge: "Zonder Sony-login",
					text: "Zelf intikken: hoofdlettergevoelig, 12 tekens, eindigt op =.") {
					showingManualID = true
				}
			}

			if !settings.accountID.isEmpty {
				Done(text: "Account-ID bekend")
			}
			navigation(back: .welcome, next: .console, canContinue: !settings.accountID.isEmpty)
		}
	}

	// MARK: - Stap 2: PS5

	private var console: some View {
		VStack(spacing: 40) {
			StepHeader(number: 2, title: "Je PS5 toevoegen",
				text: "De app zoekt hem op je thuisnetwerk. Hij mag aan staan of in rustmodus.")

			if store.hosts.isEmpty {
				ChoiceTile(icon: "magnifyingglass", title: "PS5 zoeken", badge: nil,
					text: "Lukt zoeken niet, dan kun je daar ook zelf het IP-adres invullen.") {
					showingAdd = true
				}
				.frame(maxWidth: 640)
			} else {
				VStack(spacing: 18) {
					ForEach(store.hosts) { host in
						Done(text: "\(host.name) · \(host.address)")
					}
				}
				Button("Nog een toevoegen", systemImage: "plus") { showingAdd = true }
			}
			navigation(back: .account, next: .pair, canContinue: !store.hosts.isEmpty)
		}
	}

	// MARK: - Stap 3: koppelen

	private var pair: some View {
		VStack(spacing: 40) {
			StepHeader(number: 3, title: "Koppelen",
				text: "Eenmalig per PS5. Kies op de PS5 Instellingen › Systeem › Remote Play › Apparaat koppelen; vul hier de code van 8 cijfers in.")

			VStack(spacing: 18) {
				ForEach(store.hosts) { host in
					if store.registrations[host.id] != nil {
						Done(text: "\(host.name) gekoppeld")
					} else {
						Button("\(host.name) koppelen", systemImage: "key") { registering = host }
					}
				}
			}

			HStack(spacing: 30) {
				Button("Terug") { step = .console }
				Button(allPaired ? "Klaar" : "Later koppelen") { onFinish() }
					.brandPrimary()
			}
		}
		.onAppear { store.reloadRegistrations() }
	}

	private var allPaired: Bool {
		!store.hosts.isEmpty && store.hosts.allSatisfy { store.registrations[$0.id] != nil }
	}

	private func navigation(back: Step, next: Step, canContinue: Bool) -> some View {
		HStack(spacing: 30) {
			Button("Terug") { step = back }
			Button("Verder") { step = next }
				.brandPrimary()
				.disabled(!canContinue)
		}
	}
}

// MARK: - Onderdelen

/// Kleuren van het logo
enum Brand {
	static let lime = Color(red: 0.831, green: 0.871, blue: 0.298)       // #D4DE4C
	static let navy = Color(red: 0.165, green: 0.267, blue: 0.510)       // #2A4482
	static let background = Color(red: 0.055, green: 0.078, blue: 0.125) // #0E1420
	static let glow = Color(red: 0.102, green: 0.153, blue: 0.259)       // #1A2742
	static let panel = navy.opacity(0.22)
	static let text = Color(red: 0.933, green: 0.945, blue: 0.969)       // #EEF1F7

	static var backdrop: some View {
		RadialGradient(colors: [glow, background], center: .center, startRadius: 0, endRadius: 1100)
			.ignoresSafeArea()
	}
}

private struct StepHeader: View {
	let number: Int
	let title: String
	let text: String

	var body: some View {
		VStack(spacing: 18) {
			HStack(spacing: 12) {
				ForEach(1...3, id: \.self) { i in
					Capsule()
						.fill(i <= number ? Brand.lime : Brand.navy)
						.frame(width: i == number ? 64 : 32, height: 10)
				}
			}
			Text("Stap \(number) van 3")
				.font(.callout.weight(.semibold))
				.foregroundStyle(Brand.lime)
			Text(title)
				.font(.title.weight(.bold))
				.foregroundStyle(Brand.text)
			Text(text)
				.font(.body)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.frame(maxWidth: 1000)
		}
	}
}

private struct Requirement: View {
	let icon: String
	let text: String

	var body: some View {
		HStack(spacing: 22) {
			Image(systemName: icon)
				.font(.title3)
				.foregroundStyle(Brand.lime)
				.frame(width: 50)
			Text(text).foregroundStyle(Brand.text)
		}
	}
}

private struct Done: View {
	let text: String

	var body: some View {
		Label(text, systemImage: "checkmark.circle.fill")
			.font(.headline)
			.foregroundStyle(Brand.lime)
	}
}

/// Grote keuzetegel (QR-code / zelf invullen / zoeken)
private struct ChoiceTile: View {
	let icon: String
	let title: String
	let badge: String?
	let text: String
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			VStack(alignment: .leading, spacing: 18) {
				HStack {
					Image(systemName: icon)
						.font(.system(size: 54, weight: .semibold))
						.foregroundStyle(Brand.lime)
					Spacer()
					if let badge {
						Text(badge)
							.font(.caption.weight(.bold))
							.padding(.horizontal, 14)
							.padding(.vertical, 6)
							.background(Brand.lime, in: Capsule())
							.foregroundStyle(Brand.background)
					}
				}
				Text(title)
					.font(.title3.weight(.bold))
					.foregroundStyle(Brand.text)
				Text(text)
					.font(.callout)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			.padding(36)
			.frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
			.background(Brand.panel)
		}
		.tileButtonStyle()
	}
}

/// Account-ID zelf invullen (uitwijk als de QR-login niet werkt)
private struct ManualAccountIDView: View {
	@Environment(AppSettings.self) private var settings
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		@Bindable var settings = settings
		NavigationStack {
			Form {
				Section {
					TextField("bijv. AbCdEfGhIjk=", text: $settings.accountID)
						.font(.body.monospaced())
						.plainTextInput()
				} header: {
					Text("PSN-account-ID")
				} footer: {
					Text("Hoofdlettergevoelig, 12 tekens, eindigt op =. Dezelfde waarde als in chiaki-ng.")
				}
			}
			.navigationTitle("Account-ID invullen")
			.inlineNavigationTitle()
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Klaar") { dismiss() }
				}
			}
		}
	}
}

private extension View {
	/// Hoofdknop in limoen
	func brandPrimary() -> some View {
		buttonStyle(.borderedProminent)
			.tint(Brand.lime)
			.foregroundStyle(Brand.background)
	}

	/// tvOS: kaartstijl (licht op bij focus, kantelt mee); elders een afgeronde tegel
	@ViewBuilder
	func tileButtonStyle() -> some View {
#if os(tvOS)
		buttonStyle(.card)
#else
		buttonStyle(.plain)
			.clipShape(RoundedRectangle(cornerRadius: 24))
#endif
	}
}
