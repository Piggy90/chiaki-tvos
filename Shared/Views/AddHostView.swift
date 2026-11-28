import SwiftUI

struct AddHostView: View {
	let onAdd: (ConsoleHost) -> Void

	@Environment(HostStore.self) private var store
	@Environment(\.dismiss) private var dismiss
	@State private var name = "PS5"
	@State private var address = ""
	@State private var scanning = false
	@State private var found: [DiscoveredConsole] = []
	@State private var scanned = false

	private var isValid: Bool {
		var addr = in_addr()
		return !name.isEmpty && inet_pton(AF_INET, address, &addr) == 1
	}

	/// Gevonden consoles die nog niet in de lijst staan
	private var newConsoles: [DiscoveredConsole] {
		let known = Set(store.hosts.map(\.address))
		return found.filter { !known.contains($0.address) }
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					if scanning {
						HStack(spacing: 16) {
							ProgressView()
							Text("Zoeken op je thuisnetwerk…").foregroundStyle(.secondary)
						}
					} else if newConsoles.isEmpty {
						Text(scanned ? "Geen nieuwe PlayStation gevonden. Staat hij aan of in rustmodus, en op hetzelfde netwerk?" : " ")
							.foregroundStyle(.secondary)
					}
					ForEach(newConsoles) { console in
						Button {
							onAdd(ConsoleHost(name: console.name, address: console.address))
							dismiss()
						} label: {
							HStack {
								Image(systemName: "playstation.logo")
								VStack(alignment: .leading) {
									Text(console.name)
									Text("\(console.isPS5 ? "PS5" : "PS4") · \(console.address) · \(Self.label(console.power))")
										.font(.caption)
										.foregroundStyle(.secondary)
								}
							}
						}
					}
					if !scanning {
						Button("Opnieuw zoeken", systemImage: "arrow.clockwise") { Task { await scan() } }
					}
				} header: {
					Text("Gevonden op je netwerk")
				}

				Section {
					TextField("Naam", text: $name)
					TextField("IP-adres (bijv. 192.168.1.20)", text: $address)
						.decimalInput()
						.plainTextInput()
					Button("Toevoegen") {
						onAdd(ConsoleHost(name: name, address: address))
						dismiss()
					}
					.disabled(!isValid)
				} header: {
					Text("Of zelf invullen")
				} footer: {
					Text("Alleen nodig als hij hierboven niet verschijnt. Tip: geef de PS5 in je router een vast IP-adres.")
				}
			}
			.navigationTitle("PS5 toevoegen")
			.inlineNavigationTitle()
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuleren") { dismiss() }
				}
			}
			.task { await scan() }
		}
	}

	private func scan() async {
		scanning = true
		found = await ConsoleDiscovery.scan()
		scanning = false
		scanned = true
	}

	private static func label(_ power: ConsoleStatus.Power) -> String {
		switch power {
		case .ready: "aan"
		case .standby: "rustmodus"
		case .unknown: "onbekend"
		}
	}
}
