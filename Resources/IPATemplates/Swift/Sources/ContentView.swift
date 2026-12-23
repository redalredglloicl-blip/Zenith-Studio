import SwiftUI

struct ContentView: View {
    @StateObject private var counter = Counter()

    var body: some View {
        VStack(spacing: 16) {
            Text("العدد: \(counter.count)")
                .font(.largeTitle)
            Button("زيادة العدد") {
                counter.count += 1
            }
        }
        .padding()
    }
}
