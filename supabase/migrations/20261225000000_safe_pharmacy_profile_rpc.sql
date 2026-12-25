-- ============================================================================
-- PharmaOS Safe Pharmacy Profile Update RPC (2026-12-25)
-- يسمح للصيدلية المفعّلة والنشطة فقط بتحديث (اسم الصيدلية / رقم التواصل / العنوان)
-- في جدول public.pharmacies عبر x-license-key مع إبقاء القفل الأمني الكامل على
-- is_active و license_key و license_type و INSERT/DELETE بدون أي ثغرة.
-- نفّذ هذا الملف مرة واحدة في Supabase -> SQL Editor -> New Query -> Run
-- ============================================================================

ALTER TABLE public.pharmacies ADD COLUMN IF NOT EXISTS phone TEXT DEFAULT '';
ALTER TABLE public.pharmacies ADD COLUMN IF NOT EXISTS address TEXT DEFAULT '';
ALTER TABLE public.pharmacies ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();

CREATE OR REPLACE FUNCTION public.pharmaos_update_pharmacy_profile(
  p_name TEXT,
  p_phone TEXT DEFAULT NULL,
  p_address TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pharmacy_id BIGINT;
  v_clean_name TEXT;
  v_clean_phone TEXT;
  v_clean_address TEXT;
  v_row RECORD;
BEGIN
  -- 1. التحقق الصارم من صلاحية الترخيص ونشاط الصيدلية (يرفض الموقوفة أو الملغاة تلقائياً)
  v_pharmacy_id := public.pharmaos_authorized_pharmacy_id();
  IF v_pharmacy_id IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED_OR_INACTIVE_LICENSE' USING ERRCODE = '42501';
  END IF;

  -- 2. التحقق من صحة اسم الصيدلية
  v_clean_name := trim(COALESCE(p_name, ''));
  IF length(v_clean_name) < 2 OR length(v_clean_name) > 200 THEN
    RAISE EXCEPTION 'INVALID_PHARMACY_NAME' USING ERRCODE = '22023';
  END IF;

  v_clean_phone := CASE WHEN p_phone IS NULL THEN NULL ELSE left(trim(p_phone), 50) END;
  v_clean_address := CASE WHEN p_address IS NULL THEN NULL ELSE left(trim(p_address), 300) END;

  -- 3. تحديث حقول التعريف فقط (name, phone, address, updated_at) — ممنوع مساس is_active أو license_key
  UPDATE public.pharmacies
  SET
    name = v_clean_name,
    phone = COALESCE(v_clean_phone, phone),
    address = COALESCE(v_clean_address, address),
    updated_at = now()
  WHERE id = v_pharmacy_id
    AND is_active = true
  RETURNING id, name, phone, address, updated_at
  INTO v_row;

  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'PHARMACY_NOT_FOUND_OR_INACTIVE' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'pharmacy_id', v_row.id,
    'name', v_row.name,
    'phone', COALESCE(v_row.phone, ''),
    'address', COALESCE(v_row.address, ''),
    'updated_at', v_row.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.pharmaos_update_pharmacy_profile(TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.pharmaos_update_pharmacy_profile(TEXT, TEXT, TEXT) TO anon, authenticated;
