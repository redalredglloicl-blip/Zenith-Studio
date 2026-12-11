# تسجيل الدخول إلى GitHub في Zenith Studio
تستخدم شاشة بناء IPA تدفق GitHub OAuth Device Flow الرسمي، دون كلمة مرور ودون توكن يدوي ودون Client Secret داخل التطبيق. تُحفظ جلسة GitHub في Keychain فقط.
## إعداد لمرة واحدة (Client ID)
لا يوجد Client ID مضمّن في المستودع حاليًا، لذلك لا يمكن إتمام تسجيل دخول حقيقي قبل هذا الإعداد:
1. افتح GitHub Settings ثم Developer settings ثم OAuth Apps وأنشئ OAuth App باسم Zenith Studio.
2. فعّل Enable Device Flow في إعدادات OAuth App.
3. في التطبيق: بناء IPA ثم تسجيل الدخول إلى GitHub، وأدخل Client ID فقط مرة واحدة. لا تُدخل Client Secret أبدًا.
بديل للمطوّر: ضع Client ID في قيمة GitHubOAuthClientID في Info.plist المولّد من scripts/build.py قبل البناء.
بعد الموافقة في GitHub يعرض التطبيق مستودعات الحساب لاختيار مستودع المزامنة، ويمكن تغييره لاحقًا من زر اختيار / تغيير مستودع GitHub.
