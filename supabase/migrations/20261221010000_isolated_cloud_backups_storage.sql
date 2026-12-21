-- ============================================================================
-- PharmaOS Isolated Cloud Backups Migration (2026-12-21)
-- إنشاء حاوية التخزين السحابي المعزولة `backups` وسياسات RLS الصارمة حسب رمز التفعيل
--
-- الضمانات الأمنية والمعمارية:
-- 1. كل صيدلية معزولة 100% عبر x-license-key -> public.pharmaos_authorized_pharmacy_id().
-- 2. مسار النسخة السحابية الوحيدة لكل صيدلية/فرع:
--      pharmacy_<pharmacy_id>/branch_<branch_id>/latest_backup.pharmaos_backup
--    بحيث تُستبدل النسخة السابقة تلقائياً (UPSERT) دون تراكم أو امتلاء مساحة Supabase أبداً.
-- 3. في الصيدليات متعددة الفروع، كل فرع له ملفه المعزول داخل مجلد الصيدلية بدون خلط أو دمج.
-- 4. يمنع منعاً باتاً على أي صيدلية قراءة أو كتابة أو حذف نسخة صيدلية أخرى.
-- ============================================================================

-- 1. إنشاء حاوية التخزين الخاصة (غير عامة public=false لحماية بيانات الصيدليات)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'backups',
  'backups',
  false,
  52428800, -- 50 MB max per backup file
  ARRAY['application/octet-stream', 'application/gzip', 'application/x-gzip']
)
ON CONFLICT (id) DO UPDATE SET
  public = false,
  file_size_limit = 52428800;

-- 2. دالة مساعدة تستخرج معرف الصيدلية المصرح به من مسار الملف في Storage
--    تقبل المسارين:
--      pharmacy_<id>/branch_<branch_id>/latest_backup.pharmaos_backup
--      أو <id>/latest_backup.pharmaos_backup (توافق عكسي)
CREATE OR REPLACE FUNCTION public.pharmaos_backup_object_belongs_to_tenant(object_name TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    public.pharmaos_authorized_pharmacy_id() IS NOT NULL
    AND (
      object_name LIKE ('pharmacy_' || public.pharmaos_authorized_pharmacy_id()::text || '/%')
      OR object_name LIKE (public.pharmaos_authorized_pharmacy_id()::text || '/%')
    );
$$;

-- 3. سياسات RLS على storage.objects لحاوية backups
DROP POLICY IF EXISTS pharmaos_backups_tenant_select ON storage.objects;
DROP POLICY IF EXISTS pharmaos_backups_tenant_insert ON storage.objects;
DROP POLICY IF EXISTS pharmaos_backups_tenant_update ON storage.objects;
DROP POLICY IF EXISTS pharmaos_backups_tenant_delete ON storage.objects;

CREATE POLICY pharmaos_backups_tenant_select ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id = 'backups'
    AND public.pharmaos_backup_object_belongs_to_tenant(name)
  );

CREATE POLICY pharmaos_backups_tenant_insert ON storage.objects
  FOR INSERT TO anon, authenticated
  WITH CHECK (
    bucket_id = 'backups'
    AND public.pharmaos_backup_object_belongs_to_tenant(name)
  );

CREATE POLICY pharmaos_backups_tenant_update ON storage.objects
  FOR UPDATE TO anon, authenticated
  USING (
    bucket_id = 'backups'
    AND public.pharmaos_backup_object_belongs_to_tenant(name)
  )
  WITH CHECK (
    bucket_id = 'backups'
    AND public.pharmaos_backup_object_belongs_to_tenant(name)
  );

CREATE POLICY pharmaos_backups_tenant_delete ON storage.objects
  FOR DELETE TO anon, authenticated
  USING (
    bucket_id = 'backups'
    AND public.pharmaos_backup_object_belongs_to_tenant(name)
  );

-- 4. ترقية جدول cloud_backups_history ليحتفظ بصف واحد محدث لكل (pharmacy_id, branch_id)
ALTER TABLE public.cloud_backups_history
  ADD COLUMN IF NOT EXISTS storage_object_path TEXT,
  ADD COLUMN IF NOT EXISTS file_hash TEXT,
  ADD COLUMN IF NOT EXISTS file_size_bytes BIGINT DEFAULT 0,
  ADD COLUMN IF NOT EXISTS device_code TEXT,
  ADD COLUMN IF NOT EXISTS branch_name TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();

-- تنظيف أي سجلات مكررة قبل إنشاء الفهرس الفريد (يبقي أحدث نسخة لكل صيدلية+فرع)
DELETE FROM public.cloud_backups_history a
USING public.cloud_backups_history b
WHERE a.pharmacy_id = b.pharmacy_id
  AND COALESCE(a.branch_id, 0) = COALESCE(b.branch_id, 0)
  AND (a.created_at < b.created_at OR (a.created_at = b.created_at AND a.id::text < b.id::text));

CREATE UNIQUE INDEX IF NOT EXISTS uq_cloud_backups_history_pharmacy_branch
  ON public.cloud_backups_history (pharmacy_id, COALESCE(branch_id, 0));

-- 5. ضمان سياسات RLS صارمة لجدول cloud_backups_history (معزول 100% برمز التفعيل)
ALTER TABLE public.cloud_backups_history ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS pharmaos_cbh_tenant_select ON public.cloud_backups_history;
DROP POLICY IF EXISTS pharmaos_cbh_tenant_insert ON public.cloud_backups_history;
DROP POLICY IF EXISTS pharmaos_cbh_tenant_update ON public.cloud_backups_history;
DROP POLICY IF EXISTS pharmaos_cbh_tenant_delete ON public.cloud_backups_history;

CREATE POLICY pharmaos_cbh_tenant_select ON public.cloud_backups_history
  FOR SELECT TO anon, authenticated
  USING (pharmacy_id = public.pharmaos_authorized_pharmacy_id());

CREATE POLICY pharmaos_cbh_tenant_insert ON public.cloud_backups_history
  FOR INSERT TO anon, authenticated
  WITH CHECK (pharmacy_id = public.pharmaos_authorized_pharmacy_id());

CREATE POLICY pharmaos_cbh_tenant_update ON public.cloud_backups_history
  FOR UPDATE TO anon, authenticated
  USING (pharmacy_id = public.pharmaos_authorized_pharmacy_id())
  WITH CHECK (pharmacy_id = public.pharmaos_authorized_pharmacy_id());

CREATE POLICY pharmaos_cbh_tenant_delete ON public.cloud_backups_history
  FOR DELETE TO anon, authenticated
  USING (pharmacy_id = public.pharmaos_authorized_pharmacy_id());

GRANT SELECT, INSERT, UPDATE, DELETE ON public.cloud_backups_history TO anon, authenticated;
