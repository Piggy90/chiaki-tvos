import SwiftUI

struct RegisterView: View {
	let host: ConsoleHost

	@Environment(HostStore.self) private var store
	@Environment(AppSettings.self) private var settings
	@Environment(\.dismiss) private var dismiss
	@State private var accountID = ""
	@State private var pin = ""
	@State private var isRegistering = false
	@State private var errorMessage: String?

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextField("bijv. AbCdEfGhIjk=", text: $accountID)
						.font(.body.monospaced())
						.plainTextInput()
				} header: {
					Text("PSN-account-ID")
				} footer: {
					Text("Dezelfde base64-waarde als de PSN Account-ID in chiaki-ng. Wordt na één keer invullen bewaard.")
				}

				Section {
					TextField("8 cijfers", text: $pin)
						.font(.body.monospaced())
						.numberInput()
				} header: {
					Text("PIN")
				} footer: {
					Text("Op de PS5: Instellingen › Systeem › Remote Play › Apparaat koppelen. Andere gekoppelde apparaten blijven gewoon werken.")
				}

				if let errorMessage {
					Section {
						Label(errorMessage, systemImage: "exclamationmark.triangle")
							.foregroundStyle(.red)
					}
				}
			}
			.navigationTitle("\(host.name) koppelen")
			.inlineNavigationTitle()
			.disabled(isRegistering)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuleren") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					if isRegistering {
						ProgressView()
					} else {
						Button("Koppelen") { register() }
							.disabled(accountID.isEmpty || pin.count != 8)
					}
				}
			}
			.onAppear { accountID = settings.accountID }
		}
	}

	private func register() {
		isRegistering = true
		errorMessage = nil
		Task {
			do {
				let registration = try await ConsoleRegistrar.register(address: host.address, accountID: accountID, pin: pin)
				settings.accountID = accountID.trimmingCharacters(in: .whitespaces)
				store.setRegistration(registration, for: host)
				dismiss()
			} catch {
				errorMessage = error.localizedDescription
			}
			isRegistering = false
		}
	}
}
