import SwiftUI

struct ContentView: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.purple, Color.black],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
            WebView(url: URL(string: "https://kadgram.pages.dev")!)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
