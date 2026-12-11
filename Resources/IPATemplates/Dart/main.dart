// Zenith Dart subset, transpiled to JavaScriptCore; this is not Flutter/pub/AOT.
var count = 0;
final countLabel = Zenith.label("اضغط الزر لزيادة العداد");

void increment() {
    count += 1;
    Zenith.setLabel(countLabel, "العدد: $count");
}

void main() {
    Zenith.setTitle("عداد Zenith — Dart subset");
    Zenith.button("زيادة العداد", increment);
}
