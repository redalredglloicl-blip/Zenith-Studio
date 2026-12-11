# تسجيل الدخول إلى GitHub في Zenith Studio

يستخدم بناء IPA تدفق OAuth Device Flow الرسمي. لا توجد كلمة مرور أو Client
Secret داخل التطبيق. Client ID العام الافتراضي هو
`Ov23liyxpCZhzjWRYrJY`، ويمكن استبداله من نافذة تسجيل الدخول إذا كان لديك
OAuth App خاص بك مع تفعيل Device Flow.

يرسل التطبيق `POST https://github.com/login/device/code` بصيغة
`application/x-www-form-urlencoded`، مع `client_id` و`scope=repo`، ورأسي
`Accept: application/json` و`Content-Type: application/x-www-form-urlencoded`.
ثم يرسل طلبات polling إلى
`POST https://github.com/login/oauth/access_token` متضمّنة `client_id` و
`device_code` و
`grant_type=urn:ietf:params:oauth:grant-type:device_code`.

تُحلل استجابة JSON أو form-encoded. يستمر `authorization_pending` وفق الفترة
التي يعيدها GitHub، ويزيد `slow_down` الفترة خمس ثوانٍ على الأقل. أخطاء انتهاء
الصلاحية والرفض وClient ID وDevice Flow وأخطاء HTTP/الشبكة تظهر بالعربية
وتنهي التدفق. تُحفظ بيانات الجهاز والفترة والمهلة في `NSUserDefaults` كي
يستأنف التطبيق polling فور عودته من Safari أو ظهوره مجدداً.

لا يُحفظ التوكن إلا بعد التحقق منه عبر `GET https://api.github.com/user` مع
`Authorization: Bearer`. بعد الحفظ يُقرأ من Keychain بنفس خدمة GitHub والحساب
ويُقارن بالتوكن قبل عرض «متصل». التوكن لا يُكتب في ملف المشروع.

بعد التحقق يعرض التطبيق مستودعات الحساب لاختيار مستودع المزامنة. يحتاج رفع
المشروع صلاحية محتويات المستودع المناسبة؛ يمكن تغيير المستودع لاحقاً من إعدادات
بناء IPA.
