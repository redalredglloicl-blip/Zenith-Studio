// JavaScriptCore app. See LANGUAGES.md for the native Zenith bridge and require().
Zenith.setTitle("عداد Zenith");
var count = 0;
var countLabel = Zenith.label("اضغط الزر لزيادة العداد");
var input = Zenith.textField("اكتب اسمك");
Zenith.button("زيادة العداد", function () {
    count += 1;
    Zenith.setLabel(countLabel, "العدد: " + count);
});
Zenith.button("تحية", function () {
    var name = Zenith.getText(input) || "صديق Zenith";
    Zenith.alert("مرحباً " + name + "!");
});
