import SwiftUI

struct AddHostView: View {
	let onAdd: (ConsoleHost) -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var name = "PS5"
	@State private var address = ""

	private var isValid: Bool {
		var addr = in_addr()
		return !name.isEmpty && inet_pton(AF_INET, address, &addr) == 1
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextField("Naam", text: $name)
					TextField("IP-adres (bijv. 192.168.1.20)", text: $address)
						.decimalInput()
						.plainTextInput()
				} footer: {
					Text("Vul het IP-adres van de PS5 op je thuisnetwerk in.")
				}
			}
			.navigationTitle("PS5 toevoegen")
			.inlineNavigationTitle()
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuleren") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Toevoegen") {
						onAdd(ConsoleHost(name: name, address: address))
						dismiss()
					}
					.disabled(!isValid)
				}
			}
		}
	}
}
