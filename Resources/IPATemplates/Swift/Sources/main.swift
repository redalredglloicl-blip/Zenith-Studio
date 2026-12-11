// Zenith Swift subset, transpiled to JavaScriptCore; this is not native swiftc.
var count: Int = 0
let countLabel = Zenith.label(greetingText())

func increment() {
    count += 1
    Zenith.setLabel(countLabel, text: "العدد: \(count)")
}

Zenith.setTitle("عداد Zenith — Swift subset")
Zenith.button("زيادة العداد", action: increment)
