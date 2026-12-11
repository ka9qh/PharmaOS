// إعدادات ومفاتيح الربط بالسيرفر السحابي Supabase - PharmaOS Owner App
// نصوص صريحة وثابتة (Hardcoded Constants) لضمان عدم فقدانها في نسخ الـ Release المترجمة

class SupabaseConfig {
  /// رابط مشروع Supabase المعتمد
  static const String url = 'https://bwgilcmzffcwdcxhfyfk.supabase.co';

  /// المفتاح العام المعتمد (Publishable Key)
  static const String anonKey =
      'sb_publishable_fS45ChjUqSx9LV3IBjny_A_kv048V16';

  /// مهلة الاتصال الافتراضية الذكية المناسبة للإنترنت الضعيف لمنع تجميد الشاشات
  static const Duration requestTimeout = Duration(seconds: 10);

  /// مهلة الاتصال بالسوكت/المصافحة الأولية
  static const Duration connectionTimeout = Duration(seconds: 30);
}
