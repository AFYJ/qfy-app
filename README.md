# QFY — دليل التشغيل

بدون إعداد يعمل التطبيق بالوضع التجريبي. لتشغيله لأشخاص حقيقيين:

## 1. الخادم (Supabase، له خطة مجانية)
1. أنشئ مشروعاً في https://supabase.com
2. SQL Editor: الصق محتوى `supabase.sql` كاملاً واضغط Run (مرة واحدة).
3. Project Settings > API Keys: انسخ Project URL والمفتاح العام (publishable/anon) إلى `config.js`.
   لا تضع المفتاح السري (secret/service_role) في التطبيق أبداً.

## 2. الاستضافة
ارفع المجلد كله إلى استضافة ثابتة مع HTTPS (مثل Netlify أو Vercel أو Cloudflare Pages).

## 3. العناوين
Authentication > URL Configuration: ضع رابط موقعك في Site URL و Redirect URLs.

## 4. دخول Google
1. في Google Cloud Console أنشئ OAuth Client من نوع Web application.
2. في Authorized redirect URIs ضع الرابط الظاهر في Supabase > Authentication > Providers > Google.
3. انسخ Client ID و Client Secret إلى نفس الصفحة وفعّل Google.

## 5. البريد
خدمة البريد المدمجة في Supabase للتجربة فقط وحدودها قليلة جداً. قبل الإطلاق أضف SMTP خاصاً بك.

## إضافته إلى الهاتف
افتح الرابط ثم "إضافة إلى الشاشة الرئيسية".

## حدود يجب معرفتها قبل الإطلاق
- الخطة المجانية: 1GB للملفات، 50MB للملف الواحد، والمشروع يتوقف بعد أسبوع دون نشاط.
- الفيديو لا يُضغط، وحد الـ60 ثانية يُفحص في التطبيق فقط. فلاتر الفيديو تُطبق عند العرض.
- البلاغات تصل إلى جدول `reports` وتراجعها من لوحة Supabase. لا توجد لوحة إشراف.
- لا إشعارات فورية، والمحادثة تُحدّث بزر التحديث.
- القصص تختفي بعد 24 ساعة لكن ملفاتها لا تُحذف تلقائياً.
- إخفاء عدد الإعجابات إخفاء في الواجهة فقط.
- تنزيل البيانات يشمل حتى 1000 سجل من كل نوع.
- قبل الإطلاق العام: أضف سياسة خصوصية وشروط استخدام وحداً أدنى للعمر.

## البناء والنشر عبر GitHub
كل رفع إلى `main` يفحص الكود وقاعدة البيانات ويجهّز ملف `qfy-web` (تبويب Actions).
للنشر على GitHub Pages: Settings > Pages > Source = GitHub Actions، ثم أضف متغيراً `ENABLE_PAGES` بقيمة `true` في Settings > Secrets and variables > Actions > Variables.
Pages للمستودعات الخاصة يحتاج خطة مدفوعة.
