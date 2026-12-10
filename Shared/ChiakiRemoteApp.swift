import ChiakiCore
import SwiftUI

@main
struct ChiakiRemoteApp: App {
	@State private var store = HostStore()
	@State private var settings = AppSettings()
	@State private var library = LibraryStore()
	@State private var router = DeepLinkRouter()
	/// Welkomstscherm gezien (of overgeslagen); terug op false via Instellingen
	@AppStorage("welcomeDone") private var welcomeDone = false

	init() {
		let err = chiaki_lib_init()
		precondition(err == CHIAKI_ERR_SUCCESS, "chiaki_lib_init 실패: \(String(cString: chiaki_error_string(err)))")
#if DEBUG
		if CommandLine.arguments.contains("-cloudSelfTest") { CloudSelfTest.run() }
#endif
	}

	var body: some Scene {
		WindowGroup {
			Group {
				if welcomeDone {
					HomeView()
				} else {
					WelcomeView { welcomeDone = true }
				}
			}
			.environment(store)
			.environment(settings)
			.environment(library)
			.environment(router)
			.onOpenURL { router.handle($0) }
		}
#if os(macOS)
		.defaultSize(width: 1280, height: 760)
#endif
	}
}
