-- ============================================================================
-- PharmaOS Expiring OTA Updates on Supabase Storage + Auto Cleanup (TTL)
-- يحفظ التحديثات لفترة محدودة (افتراضياً 7 أيام) ثم يحذف الملفات تلقائياً
-- لتوفير مساحة Supabase بالكامل (0 MB بعد انتهاء المهلة)
-- ============================================================================

-- 1) إنشاء Bucket عام باسم updates في Supabase Storage (حد الملف 50MB)
INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES ('updates', 'updates', true, 52428800)
ON CONFLICT (id) DO UPDATE
SET public = true,
    file_size_limit = 52428800;

-- 2) دالة مساعدة للتحقق من مفتاح نشر التحديثات (يمنع أي شخص عشوائي من تعديل ملفات التحديث)
CREATE OR REPLACE FUNCTION public.pharmaos_ota_publish_authorized()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  hdr JSONB;
  k TEXT;
BEGIN
  hdr := COALESCE(NULLIF(current_setting('request.headers', true), ''), '{}')::jsonb;
  k := TRIM(COALESCE(hdr ->> 'x-ota-publish-key', ''));
  RETURN k = 'PHARMAOS-OTA-PUBLISH-2026';
EXCEPTION WHEN OTHERS THEN
  RETURN FALSE;
END;
$$;

GRANT EXECUTE ON FUNCTION public.pharmaos_ota_publish_authorized() TO anon, authenticated;

-- 3) سياسات التخزين لـ Bucket updates (قراءة عامة للجميع + رفع/تعديل/حذف بمفتاح النشر فقط)
DROP POLICY IF EXISTS pharmaos_updates_public_read ON storage.objects;
DROP POLICY IF EXISTS pharmaos_updates_publish_insert ON storage.objects;
DROP POLICY IF EXISTS pharmaos_updates_publish_update ON storage.objects;
DROP POLICY IF EXISTS pharmaos_updates_publish_delete ON storage.objects;

CREATE POLICY pharmaos_updates_public_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'updates');

CREATE POLICY pharmaos_updates_publish_insert ON storage.objects
  FOR INSERT TO anon, authenticated
  WITH CHECK (bucket_id = 'updates' AND public.pharmaos_ota_publish_authorized());

CREATE POLICY pharmaos_updates_publish_update ON storage.objects
  FOR UPDATE TO anon, authenticated
  USING (bucket_id = 'updates' AND public.pharmaos_ota_publish_authorized())
  WITH CHECK (bucket_id = 'updates' AND public.pharmaos_ota_publish_authorized());

CREATE POLICY pharmaos_updates_publish_delete ON storage.objects
  FOR DELETE TO anon, authenticated
  USING (bucket_id = 'updates' AND public.pharmaos_ota_publish_authorized());

-- 4) جدول بيانات الإصدارات المؤقتة (صف واحد فقط لكل منصة: desktop و mobile)
CREATE TABLE IF NOT EXISTS public.app_releases (
  platform TEXT PRIMARY KEY CHECK (platform IN ('desktop', 'mobile')),
  version TEXT NOT NULL,
  build_number INTEGER NOT NULL DEFAULT 1,
  release_date TEXT NOT NULL DEFAULT to_char(NOW() AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
  download_url TEXT NOT NULL DEFAULT '',
  storage_object_path TEXT,
  changelog_ar TEXT NOT NULL DEFAULT '',
  sha256 TEXT,
  package_size_bytes BIGINT NOT NULL DEFAULT 0,
  is_mandatory BOOLEAN NOT NULL DEFAULT FALSE,
  auto_update BOOLEAN NOT NULL DEFAULT TRUE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  ttl_days INTEGER NOT NULL DEFAULT 7,
  published_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '7 days'),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

GRANT ALL ON public.app_releases TO anon, authenticated;
ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS pharmaos_releases_public_read ON public.app_releases;
DROP POLICY IF EXISTS pharmaos_releases_publish_write ON public.app_releases;

CREATE POLICY pharmaos_releases_public_read ON public.app_releases
  FOR SELECT TO anon, authenticated
  USING (true);

CREATE POLICY pharmaos_releases_publish_write ON public.app_releases
  FOR ALL TO anon, authenticated
  USING (public.pharmaos_ota_publish_authorized())
  WITH CHECK (public.pharmaos_ota_publish_authorized());

-- 5) دالة الحذف التلقائي للتحديثات منتهية الصلاحية من Storage وقاعدة البيانات لتوفير المساحة 100%
CREATE OR REPLACE FUNCTION public.cleanup_expired_app_releases()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, storage
AS $$
DECLARE
  rec RECORD;
  cleaned_count INTEGER := 0;
BEGIN
  FOR rec IN
    SELECT platform, storage_object_path
    FROM public.app_releases
    WHERE is_active = TRUE
      AND expires_at <= NOW()
  LOOP
    IF rec.storage_object_path IS NOT NULL AND length(trim(rec.storage_object_path)) > 0 THEN
      DELETE FROM storage.objects
      WHERE bucket_id = 'updates'
        AND name = rec.storage_object_path;
    END IF;

    UPDATE public.app_releases
    SET is_active = FALSE,
        download_url = '',
        storage_object_path = NULL,
        package_size_bytes = 0,
        updated_at = NOW()
    WHERE platform = rec.platform;

    cleaned_count := cleaned_count + 1;
  END LOOP;

  -- حذف أي ملفات يتيمة في bucket updates أقدم من 14 يوماً احتياطياً
  DELETE FROM storage.objects
  WHERE bucket_id = 'updates'
    AND created_at < (NOW() - INTERVAL '14 days')
    AND name NOT IN (
      SELECT storage_object_path
      FROM public.app_releases
      WHERE is_active = TRUE AND storage_object_path IS NOT NULL
    );

  RETURN cleaned_count;
END;
$$;

GRANT EXECUTE ON FUNCTION public.cleanup_expired_app_releases() TO anon, authenticated;

