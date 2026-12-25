# PharmaOS Admin Consoles (`PharmaOS_AdminWeb` + `pharmaos_super_admin`)

يوفر نظام **PharmaOS** لوحتَي إدارة متكاملتين للمطوّر/المالك العام لإصدار التراخيص وإدارة الصيدليات والفروع:

## 1. لوحة الويب الآمنة (`PharmaOS_AdminWeb`)
- ملفات الويب الجاهزة للاستضافة الثابتة (Cloudflare Pages / Netlify / Vercel / خادم محلي):
  - `index.html` + `app.js` + `config.js`
- **الضوابط الأمنية المطبّقة:**
  - بوابة تسجيل دخول إجبارية عبر **Supabase Auth** (`signInWithPassword`) — لا تُعرض أي بيانات قبل المصادقة.
  - عدم تضمين أي `service_role` key في المتصفح مطلقاً (يُستخدم `Publishable/Anon Key` فقط عبر `window.PHARMAOS_CONFIG` أو الإعداد المحلي).
  - حماية كاملة ضد **XSS** باستخدام `escapeHtml` وربط الأحداث برمجياً (`addEventListener`) بدلاً من `onclick` المباشر.
  - توليد مفاتيح التفعيل باستخدام `window.crypto.getRandomValues`.
- **المزايا:** إصدار تراخيص جديدة (تجريبي 3 أيام / شهري / سنوي / مدى الحياة)، بحث وفلترة فورية، نسخ المفاتيح، إيقاف/تفعيل الصيدليات مع تسجيل `admin_audit_log`، فك ارتباط بصمة الجهاز (`Reset Fingerprint`)، وإدارة وإضافة الفروع.

### طريقة التشغيل / النشر
حقن الإعداد قبل `config.js` في الاستضافة (أو إدخاله من زر «إعداد رابط Supabase» عند التشغيل المحلي):
```html
<script>
  window.PHARMAOS_CONFIG = {
    supabaseUrl: 'https://YOUR_PROJECT.supabase.co',
    supabasePublishableKey: 'YOUR_PUBLISHABLE_KEY'
  };
</script>
```

## 2. لوحة التحكم المكتبية الرسمية (`pharmaos_super_admin`)
- المسار: `../pharmaos_super_admin` (تطبيق Flutter Windows مستقل مدمج مع حزمة التسليم في `PharmaOS_Release`).
- يُعد **البديل المكتبي الرسمي الكامل** لإدارة التراخيص، تفعيل الأجهزة، إيقاف/حذف الصيدليات، ونشر التحديثات عبر `app_releases`.
