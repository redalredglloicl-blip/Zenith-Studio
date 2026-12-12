# ربط GitHub في Zenith Studio

## المسار الحالي (2026-12-13)

- يُطلب رمز الجهاز من `https://github.com/login/device/code` بلا أي Client Secret داخل التطبيق.
- تُعرض صفحة `https://github.com/login/device` داخل التطبيق عبر `ASWebAuthenticationSession` (تشارك جلسة Safari وتدعم التحقق بخطوتين) بدل فتح Safari الخارجي، مع تفضيل `verification_uri_complete` لتعبئة الرمز مسبقًا.
- يستمر الاستطلاع على `https://github.com/login/oauth/access_token` أثناء عرض الجلسة، وتُلغى الجلسة تلقائيًا عند نجاح الربط أو فشله.
- أخطاء OAuth التي يعيدها GitHub مع HTTP 400 (مثل `authorization_pending` و`slow_down`) تُعامل كحالة OAuth لا كعطل شبكة، ويظهر رمز الخطأ وحالة HTTP في رسالة عربية عند الفشل النهائي.

## تدقيق OAuth App

- Client ID في الشفرة `Ov23liyxpCZhzjWRYrJY` مطابق لتطبيق **Zenith Studio** وDevice Flow مفعّل فيه.
- النطاق `repo` فقط: لازم لقراءة وكتابة المستودعات الخاصة وتشغيل Actions فيها. لا يُطلب `workflow`، لذا رفع ملفات `.github/workflows` عبر API قد يتطلب نطاقًا إضافيًا إن احتاجه المشروع لاحقًا.
- Homepage URL أصبحت `https://github.com/redalredglloicl-blip` وAuthorization callback URL أصبحت `zenithstudio://oauth/github` بدل رابط المستودع الخاص الذي كان يعيد 404 لمن لا يملك صلاحية عليه بعد إدخال الرمز.
- لا حاجة لجعل المستودع عامًا لعمل الربط.

## لماذا لا Web OAuth كامل؟

تبادل رمز Web OAuth في GitHub OAuth Apps يتطلب Client Secret، وتضمينه في IPA يجعله قابلًا للاستخراج. لذلك يبقى Device Grant (بلا سر) مع عرض الصفحة داخل التطبيق.
