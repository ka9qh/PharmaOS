-- ============================================================================
-- PharmaOS Full Self-Contained Schema + Strict Tenant-Isolated RLS Migration
-- تاريخ التحديث: 2026-12-11
-- ينشئ جميع الجداول من الصفر بشكل آمن (Idempotent) + عزل تام لكل صيدلية على مستوى قاعدة البيانات
-- نفذه كاملاً في Supabase -> SQL Editor -> New Query -> Run
-- ============================================================================

-- 1. جدول الصيدليات الأساسي (كل صيدلية لها رقم ومفتاح ترخيص فريد)
CREATE TABLE IF NOT EXISTS public.pharmacies (
  id BIGSERIAL PRIMARY KEY,
  name TEXT NOT NULL DEFAULT 'صيدلية PharmaOS',
  license_key TEXT NOT NULL UNIQUE,
  license_type TEXT NOT NULL DEFAULT 'single',
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.pharmacies ADD COLUMN IF NOT EXISTS license_type TEXT NOT NULL DEFAULT 'single';
ALTER TABLE public.pharmacies ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT true;

-- ضمان وجود الصيدلية الافتراضية رقم 2 إن لم تكن موجودة
INSERT INTO public.pharmacies (id, name, license_key, license_type, is_active)
VALUES (2, 'صيدلية نموذجية', 'PHARMAOS-COMMERCIAL-LIFETIME', 'single', true)
ON CONFLICT (license_key) DO NOTHING;

-- 2. جدول الفروع والهواتف المقترنة
CREATE TABLE IF NOT EXISTS public.branches (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL REFERENCES public.pharmacies(id) ON DELETE CASCADE,
  name TEXT NOT NULL DEFAULT 'الفرع الرئيسي',
  branch_activation_key TEXT DEFAULT '',
  device_fingerprint TEXT,
  branch_device_fingerprint TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS branch_activation_key TEXT DEFAULT '';
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS device_fingerprint TEXT;
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS branch_device_fingerprint TEXT;
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT true;

-- 3. جدول منع إيقاف Supabase كل 7 أيام (Keep-Alive Heartbeat)
CREATE TABLE IF NOT EXISTS public.supabase_keepalive (
  id INTEGER PRIMARY KEY DEFAULT 1,
  last_ping_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  source TEXT DEFAULT 'github_actions',
  ping_count BIGINT NOT NULL DEFAULT 1
);

-- 4. جدول الأجهزة والكاشيرات وهواتف المدير
CREATE TABLE IF NOT EXISTS public.cloud_devices (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  branch_name TEXT NOT NULL DEFAULT 'الفرع الرئيسي',
  device_id TEXT NOT NULL,
  device_name TEXT NOT NULL DEFAULT 'نقطة بيع رئيسية',
  device_role TEXT NOT NULL DEFAULT 'cashier',
  device_token TEXT DEFAULT '',
  hardware_fingerprint TEXT DEFAULT '',
  is_main_server BOOLEAN NOT NULL DEFAULT false,
  is_active BOOLEAN NOT NULL DEFAULT true,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, device_id)
);

-- 5. جداول المبيعات وبنودها
CREATE TABLE IF NOT EXISTS public.cloud_sales (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  device_id TEXT DEFAULT 'POS-01',
  invoice_number TEXT NOT NULL,
  total_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  discount DOUBLE PRECISION NOT NULL DEFAULT 0,
  net_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  payment_method TEXT NOT NULL DEFAULT 'نقدي',
  cashier_name TEXT DEFAULT 'الكاشير',
  customer_name TEXT DEFAULT 'عميل نقدي',
  items_count INTEGER NOT NULL DEFAULT 0,
  status TEXT DEFAULT 'completed',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, invoice_number)
);
ALTER TABLE public.cloud_sales ADD COLUMN IF NOT EXISTS device_id TEXT DEFAULT 'POS-01';
ALTER TABLE public.cloud_sales ADD COLUMN IF NOT EXISTS discount DOUBLE PRECISION DEFAULT 0;
ALTER TABLE public.cloud_sales ADD COLUMN IF NOT EXISTS net_amount DOUBLE PRECISION DEFAULT 0;
ALTER TABLE public.cloud_sales ADD COLUMN IF NOT EXISTS customer_name TEXT DEFAULT 'عميل نقدي';
ALTER TABLE public.cloud_sales ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'completed';

CREATE TABLE IF NOT EXISTS public.cloud_sale_items (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  invoice_number TEXT NOT NULL,
  medicine_id BIGINT NOT NULL DEFAULT 0,
  medicine_name TEXT NOT NULL,
  barcode TEXT DEFAULT '',
  quantity INTEGER NOT NULL DEFAULT 1,
  unit TEXT DEFAULT 'حبة',
  unit_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 6. جداول المشتريات والمرتجعات المستقلة
CREATE TABLE IF NOT EXISTS public.cloud_purchases (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  purchase_number TEXT NOT NULL,
  supplier_id BIGINT,
  supplier_name TEXT NOT NULL DEFAULT 'مورد',
  supplier_invoice_ref TEXT DEFAULT '-',
  total_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  paid_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  remaining_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  items_count INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'received',
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, purchase_number)
);

CREATE TABLE IF NOT EXISTS public.cloud_purchase_items (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  purchase_number TEXT NOT NULL,
  medicine_id BIGINT NOT NULL DEFAULT 0,
  medicine_name TEXT NOT NULL,
  batch_number TEXT DEFAULT '-',
  expiry_date TEXT DEFAULT '-',
  quantity INTEGER NOT NULL DEFAULT 0,
  unit_cost DOUBLE PRECISION NOT NULL DEFAULT 0,
  selling_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_cost DOUBLE PRECISION NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.cloud_returns (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  return_type TEXT NOT NULL DEFAULT 'مرتجع عميل',
  reference_number TEXT NOT NULL DEFAULT '-',
  customer_or_supplier TEXT DEFAULT '-',
  medicine_name TEXT NOT NULL DEFAULT 'صنف',
  quantity INTEGER NOT NULL DEFAULT 0,
  total_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  settlement_method TEXT DEFAULT 'refund',
  payment_method TEXT DEFAULT 'نقدي',
  reason TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, local_id)
);

-- 7. جداول المخزون والأدوية والدفعات
CREATE TABLE IF NOT EXISTS public.cloud_medicines (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  barcode TEXT DEFAULT '',
  name_ar TEXT NOT NULL DEFAULT '',
  name_en TEXT DEFAULT '',
  name_scientific TEXT DEFAULT '',
  medicine_type TEXT DEFAULT 'أدوية أخرى',
  category_name TEXT DEFAULT '',
  company_name TEXT DEFAULT '',
  supplier_name TEXT DEFAULT '',
  selling_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  purchase_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  qty_per_strip INTEGER DEFAULT 1,
  strip_selling_price DOUBLE PRECISION DEFAULT 0,
  strip_purchase_price DOUBLE PRECISION DEFAULT 0,
  qty_per_pack INTEGER DEFAULT 1,
  pack_selling_price DOUBLE PRECISION DEFAULT 0,
  pack_purchase_price DOUBLE PRECISION DEFAULT 0,
  qty_per_carton INTEGER DEFAULT 1,
  carton_selling_price DOUBLE PRECISION DEFAULT 0,
  carton_purchase_price DOUBLE PRECISION DEFAULT 0,
  available_quantity INTEGER NOT NULL DEFAULT 0,
  reorder_level INTEGER NOT NULL DEFAULT 10,
  unit TEXT DEFAULT 'علبة',
  reserve_field1 TEXT,
  reserve_field2 TEXT,
  reserve_field3 TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_batches (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL DEFAULT 0,
  medicine_id BIGINT NOT NULL DEFAULT 0,
  medicine_name TEXT NOT NULL DEFAULT '',
  barcode TEXT DEFAULT '',
  batch_number TEXT DEFAULT '-',
  expiry_date TEXT DEFAULT '2028-01-01',
  quantity INTEGER NOT NULL DEFAULT 0,
  purchase_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  selling_price DOUBLE PRECISION NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 8. الموردين، العملاء، المصاريف، تقفيل اليوميات، الورديات، الوصفات، المحافظ، النواقص، الموظفين
CREATE TABLE IF NOT EXISTS public.cloud_suppliers (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  total_debt DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_purchases DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_paid DOUBLE PRECISION NOT NULL DEFAULT 0,
  represented_companies TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_customers (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  total_debt DOUBLE PRECISION NOT NULL DEFAULT 0,
  notes TEXT DEFAULT '',
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_expenses (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  title TEXT NOT NULL,
  amount DOUBLE PRECISION NOT NULL DEFAULT 0,
  category TEXT DEFAULT 'عام',
  payment_method TEXT DEFAULT 'نقدي',
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_day_closings (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  closing_date TEXT NOT NULL,
  total_sales DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_returns DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_expenses DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_vendor_payments DOUBLE PRECISION NOT NULL DEFAULT 0,
  cost_of_goods_sold DOUBLE PRECISION NOT NULL DEFAULT 0,
  net_profit DOUBLE PRECISION NOT NULL DEFAULT 0,
  cash_in_drawer DOUBLE PRECISION NOT NULL DEFAULT 0,
  closing_user TEXT DEFAULT 'النظام',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, closing_date)
);

CREATE TABLE IF NOT EXISTS public.cloud_shifts (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  device_id TEXT DEFAULT 'POS-01',
  shift_id TEXT NOT NULL,
  shift_number INTEGER NOT NULL DEFAULT 0,
  cashier_name TEXT NOT NULL DEFAULT 'الصندوق الرئيسي',
  is_closed BOOLEAN NOT NULL DEFAULT false,
  opening_cash DOUBLE PRECISION NOT NULL DEFAULT 0,
  expected_cash_in_drawer DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_sales DOUBLE PRECISION NOT NULL DEFAULT 0,
  cash_sales DOUBLE PRECISION NOT NULL DEFAULT 0,
  wallet_sales DOUBLE PRECISION NOT NULL DEFAULT 0,
  credit_sales DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_returns DOUBLE PRECISION NOT NULL DEFAULT 0,
  total_expenses DOUBLE PRECISION NOT NULL DEFAULT 0,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, shift_id)
);
ALTER TABLE public.cloud_shifts ADD COLUMN IF NOT EXISTS device_id TEXT DEFAULT 'POS-01';

CREATE TABLE IF NOT EXISTS public.cloud_prescriptions (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  prescription_number TEXT NOT NULL,
  customer_name TEXT DEFAULT 'مريض',
  doctor_name TEXT DEFAULT '-',
  doctor_specialty TEXT DEFAULT '',
  diagnosis TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  issue_date TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_wallets (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  name TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT true,
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_wanted_items (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  medicine_name TEXT NOT NULL,
  scientific_name TEXT DEFAULT '',
  requested_qty INTEGER NOT NULL DEFAULT 1,
  customer_name TEXT DEFAULT '',
  customer_phone TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  is_fulfilled BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (pharmacy_id, branch_id, local_id)
);

CREATE TABLE IF NOT EXISTS public.cloud_workers (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
  local_id BIGINT NOT NULL,
  name TEXT NOT NULL,
  role TEXT DEFAULT 'صيدلي',
  phone TEXT DEFAULT '',
  base_salary DOUBLE PRECISION NOT NULL DEFAULT 0,
  is_active BOOLEAN NOT NULL DEFAULT true,
  UNIQUE (pharmacy_id, branch_id, local_id)
);

-- 9. الأوامر السحابية، الدردشة، البث المباشر، الاستشارات والروشتات، النسخ الاحتياطي
CREATE TABLE IF NOT EXISTS public.remote_commands (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  device_id TEXT,
  type TEXT,
  payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  command_type TEXT,
  command_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  status TEXT NOT NULL DEFAULT 'pending',
  result JSONB,
  result_message TEXT,
  error_message TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  executed_at TIMESTAMPTZ
);

CREATE OR REPLACE FUNCTION public.sync_remote_commands_columns()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.type IS NULL AND NEW.command_type IS NOT NULL THEN NEW.type := NEW.command_type; END IF;
  IF NEW.command_type IS NULL AND NEW.type IS NOT NULL THEN NEW.command_type := NEW.type; END IF;
  IF (NEW.payload IS NULL OR NEW.payload = '{}'::jsonb) AND NEW.command_payload IS NOT NULL THEN NEW.payload := NEW.command_payload; END IF;
  IF (NEW.command_payload IS NULL OR NEW.command_payload = '{}'::jsonb) AND NEW.payload IS NOT NULL THEN NEW.command_payload := NEW.payload; END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_sync_remote_commands_columns ON public.remote_commands;
CREATE TRIGGER trg_sync_remote_commands_columns
BEFORE INSERT OR UPDATE ON public.remote_commands
FOR EACH ROW EXECUTE FUNCTION public.sync_remote_commands_columns();

CREATE TABLE IF NOT EXISTS public.owner_chat_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  sender TEXT DEFAULT 'owner',
  sender_type TEXT DEFAULT 'owner',
  sender_name TEXT DEFAULT 'المدير',
  message TEXT DEFAULT '',
  message_text TEXT DEFAULT '',
  image_base64 TEXT,
  audio_base64 TEXT,
  read_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.cloud_stream_frames (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  channel TEXT DEFAULT 'screen',
  stream_type TEXT DEFAULT 'screen',
  frame_data TEXT,
  frame_base64 TEXT,
  fps INTEGER DEFAULT 0,
  device_id TEXT DEFAULT 'dev-main',
  timestamp TIMESTAMPTZ DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.tele_consultations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  sender_name TEXT DEFAULT 'الصيدلي المناوب',
  title TEXT DEFAULT 'قراءة روشتة طبية',
  notes TEXT DEFAULT '',
  image_base64 TEXT,
  image_url TEXT,
  status TEXT DEFAULT 'pending',
  urgency TEXT DEFAULT 'normal',
  patient_name TEXT DEFAULT '',
  owner_reply TEXT,
  suggested_medicines JSONB DEFAULT '[]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  replied_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.cloud_tele_consultations (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  pharmacist_name TEXT DEFAULT 'الصيدلي المناوب',
  title TEXT DEFAULT 'قراءة روشتة طبية',
  patient_name TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  image_base64 TEXT,
  image_url TEXT,
  voice_base64 TEXT,
  status TEXT DEFAULT 'pending',
  urgency TEXT DEFAULT 'normal',
  suggested_medicines TEXT,
  manager_reply TEXT,
  manager_name TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  answered_at TIMESTAMPTZ,
  resolved_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS public.cloud_backups_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
  file_name TEXT NOT NULL DEFAULT 'backup.db',
  file_size TEXT DEFAULT '-',
  backup_type TEXT DEFAULT 'auto',
  status TEXT DEFAULT 'completed',
  notes TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================================================
-- 10. عزل تام على مستوى قاعدة البيانات (Database-Level Tenant Isolation RLS)
-- تتحقق الدالة من ترويسة x-license-key وتمنع أي صيدلية من قراءة أو تعديل بيانات صيدلية أخرى
-- ============================================================================
CREATE OR REPLACE FUNCTION public.pharmaos_request_license_key()
RETURNS TEXT AS $$
DECLARE
  hdr JSONB;
BEGIN
  hdr := COALESCE(NULLIF(current_setting('request.headers', true), ''), '{}')::jsonb;
  RETURN NULLIF(TRIM(COALESCE(hdr ->> 'x-license-key', '')), '');
EXCEPTION WHEN OTHERS THEN
  RETURN NULL;
END;
$$ LANGUAGE plpgsql STABLE;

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

GRANT EXECUTE ON FUNCTION public.pharmaos_request_license_key() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pharmaos_authorized_pharmacy_id() TO anon, authenticated;

-- سياسات جدول الصيدليات (كل صيدلية تقرأ وتعدل سجلها فقط، وتسمح بتسجيل صيدلية جديدة فريدة)
GRANT ALL ON public.pharmacies TO anon, authenticated;
ALTER TABLE public.pharmacies ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS pharmaos_open_policy_pharmacies ON public.pharmacies;
DROP POLICY IF EXISTS pharmaos_tenant_select_pharmacies ON public.pharmacies;
DROP POLICY IF EXISTS pharmaos_tenant_insert_pharmacies ON public.pharmacies;
DROP POLICY IF EXISTS pharmaos_tenant_update_pharmacies ON public.pharmacies;
CREATE POLICY pharmaos_tenant_select_pharmacies ON public.pharmacies
  FOR SELECT TO anon, authenticated
  USING (license_key = public.pharmaos_request_license_key());
CREATE POLICY pharmaos_tenant_insert_pharmacies ON public.pharmacies
  FOR INSERT TO anon, authenticated
  WITH CHECK (license_key IS NOT NULL AND length(trim(license_key)) >= 8);
CREATE POLICY pharmaos_tenant_update_pharmacies ON public.pharmacies
  FOR UPDATE TO anon, authenticated
  USING (license_key = public.pharmaos_request_license_key())
  WITH CHECK (license_key = public.pharmaos_request_license_key());

-- سياسة جدول Keep-Alive (للسماح لنبضة GitHub Actions كل 12 ساعة)
GRANT ALL ON public.supabase_keepalive TO anon, authenticated;
ALTER TABLE public.supabase_keepalive ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS pharmaos_open_policy_supabase_keepalive ON public.supabase_keepalive;
DROP POLICY IF EXISTS pharmaos_keepalive_policy ON public.supabase_keepalive;
CREATE POLICY pharmaos_keepalive_policy ON public.supabase_keepalive
  FOR ALL TO anon, authenticated
  USING (id = 1) WITH CHECK (id = 1);

-- سياسات العزل الصارم لكل جداول الصيدليات (pharmacy_id = pharmaos_authorized_pharmacy_id())
DO $$
DECLARE
  tbl TEXT;
  tenant_tables TEXT[] := ARRAY[
    'branches',
    'cloud_devices',
    'remote_commands',
    'owner_chat_messages',
    'cloud_stream_frames',
    'cloud_sales',
    'cloud_sale_items',
    'cloud_purchases',
    'cloud_purchase_items',
    'cloud_returns',
    'cloud_medicines',
    'cloud_batches',
    'cloud_suppliers',
    'cloud_customers',
    'cloud_expenses',
    'cloud_day_closings',
    'cloud_shifts',
    'cloud_prescriptions',
    'cloud_wallets',
    'cloud_wanted_items',
    'cloud_workers',
    'tele_consultations',
    'cloud_tele_consultations',
    'cloud_backups_history'
  ];
BEGIN
  FOREACH tbl IN ARRAY tenant_tables LOOP
    IF to_regclass('public.' || tbl) IS NOT NULL THEN
      EXECUTE format('GRANT ALL ON public.%I TO anon, authenticated', tbl);
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'pharmaos_open_policy_' || tbl, tbl);
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'pharmaos_tenant_isolation_' || tbl, tbl);
      EXECUTE format(
        'CREATE POLICY %I ON public.%I FOR ALL TO anon, authenticated USING (pharmacy_id = public.pharmaos_authorized_pharmacy_id()) WITH CHECK (pharmacy_id = public.pharmaos_authorized_pharmacy_id())',
        'pharmaos_tenant_isolation_' || tbl,
        tbl
      );
      BEGIN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      EXCEPTION WHEN duplicate_object THEN
        NULL;
      END;
    END IF;
  END LOOP;
END $$;

GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
