import SwiftUI
import AVFAudio

@main
struct MissAVApp: App {
    @UIApplicationDelegateAdaptor(OrientationPolicy.self) private var orientationPolicy
    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            LibraryTabs()
                .preferredColorScheme(.dark)
        }
    }
}
