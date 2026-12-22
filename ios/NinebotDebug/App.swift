import SwiftUI

@main
struct NinebotDebugApp: App {
    @StateObject private var model: VehicleHandshakeModel
    @StateObject private var flasher: TftFlasherModel

    init() {
        let model = VehicleHandshakeModel()
        _model = StateObject(wrappedValue: model)
        _flasher = StateObject(wrappedValue: TftFlasherModel(ble: model))
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                VehicleHandshakeView()
                    .tabItem { Label("调试", systemImage: "wrench.and.screwdriver") }
                TftFlasherView()
                    .tabItem { Label("TFT 刷机", systemImage: "display") }
            }
            .environmentObject(model)
            .environmentObject(flasher)
        }
    }
}
