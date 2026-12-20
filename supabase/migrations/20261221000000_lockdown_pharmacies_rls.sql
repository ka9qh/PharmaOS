-- ============================================================================
-- PharmaOS Security Lockdown Migration (2026-12-21)
-- إغلاق ثغرة إنشاء/تعديل الصيدليات من تطبيقات العملاء (anon/authenticated)
-- بعد تنفيذ هذا الملف في Supabase SQL Editor:
--   1. يستحيل على أي نسخة عميل (حتى النسخ القديمة) إنشاء مفتاح تفعيل أو صيدلية في Supabase
--   2. يستحيل على أي نسخة عميل إعادة تفعيل صيدلية موقوفة (is_active = false)
--   3. التحكم الكامل بجدول pharmacies يصبح حصرياً للوحة تحكم المطور (SuperAdmin - service_role)
-- ============================================================================

-- 1. حذف سياسات الإدخال والتعديل المفتوحة على جدول الصيدليات
DROP POLICY IF EXISTS pharmaos_tenant_insert_pharmacies ON public.pharmacies;
DROP POLICY IF EXISTS pharmaos_tenant_update_pharmacies ON public.pharmacies;
DROP POLICY IF EXISTS "Allow pharmacy full access to own data" ON public.pharmacies;

-- 2. سحب صلاحيات INSERT و UPDATE و DELETE على جدول pharmacies من العملاء (anon / authenticated)
REVOKE INSERT, UPDATE, DELETE ON public.pharmacies FROM anon, authenticated;
GRANT SELECT ON public.pharmacies TO anon, authenticated;

-- 3. إبقاء صلاحية القراءة فقط (SELECT) لسجل الصيدلية المطابق لـ x-license-key للتحقق من حالة التفعيل
DROP POLICY IF EXISTS pharmaos_tenant_select_pharmacies ON public.pharmacies;
CREATE POLICY pharmaos_tenant_select_pharmacies ON public.pharmacies
  FOR SELECT TO anon, authenticated
  USING (license_key = public.pharmaos_request_license_key());

-- 4. التأكد من أن pharmaos_authorized_pharmacy_id() ترفض أي صيدلية موقوفة (is_active = false)
CREATE OR REPLACE FUNCTION public.pharmaos_authorized_pharmacy_id()
RETURNS BIGINT
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.id
  FROM public.pharmacies p
  WHERE p.license_key = public.pharmaos_request_license_key()
    AND p.is_active = true
  LIMIT 1;
$$;
