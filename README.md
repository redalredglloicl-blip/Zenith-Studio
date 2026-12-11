# Zenith Studio

Zenith Studio تطبيق iOS لبناء مشاريع dylib وIPA على الجهاز، بواجهة عربية فصحى واتجاه من اليمين إلى اليسار.

- معرّف الحزمة: `com.zenith.studio`
- إضافة المشاركة: `com.zenith.studio.share`
- مجموعة التطبيق: `group.com.zenith.studio.share`
- التبويبات: «بناء dylib»، «بناء IPA»، «الإعدادات».
- إصدار SDK الافتراضي للبناء: iOS 26.0، مع بقاء 16.4 اختيارًا يدويًا.
- الطرفية وتثبيت الأدوات متاحان داخل التطبيق.
- ربط GitHub اختياري عند إنشاء المشروع ومن قائمة مشاريع IPA.

## البناء

سير عمل Codemagic في `codemagic.yaml` يبني `Zenith-Studio.ipa` غير موقّع.

## الترخيص والنسب

Zenith Studio مشتق من Dylix للمطوّر yangkok886 / Xuegao، مع الحفاظ على تاريخ Git ونسب GPL. الترخيص GPL-3.0-or-later؛ انظر `LICENSE` و`THIRD_PARTY_NOTICES.md`.
