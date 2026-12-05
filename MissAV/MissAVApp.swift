import SwiftUI
import AVFAudio

@main
struct MissAVApp: App {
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
