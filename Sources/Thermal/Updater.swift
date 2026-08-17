import Combine
import Sparkle
import SwiftUI

/// Owns the Sparkle controller for the app's lifetime. `ThermalApp` creates
/// one instance and hands `updater` to the `Check for Updates…` menu command.
@MainActor
final class UpdaterController {
    let controller: SPUStandardUpdaterController

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    var updater: SPUUpdater { controller.updater }
}

/// Sparkle's `canCheckForUpdates` is KVO-published on `SPUUpdater`, not a
/// SwiftUI-observable property — this bridges it so the menu item's disabled
/// state tracks it (e.g. while a check is already in flight).
@MainActor
private final class CheckForUpdatesViewModel: ObservableObject {
    @Published var canCheckForUpdates = false
    private var cancellable: AnyCancellable?

    init(updater: SPUUpdater) {
        cancellable = updater.publisher(for: \.canCheckForUpdates)
            .assign(to: \.canCheckForUpdates, on: self)
    }
}

struct CheckForUpdatesCommand: View {
    @StateObject private var viewModel: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _viewModel = StateObject(wrappedValue: CheckForUpdatesViewModel(updater: updater))
    }

    var body: some View {
        Button("Check for Updates…") {
            updater.checkForUpdates()
        }
        .disabled(!viewModel.canCheckForUpdates)
    }
}
