-- ============================================================================
-- PharmaOS Comprehensive Sync, Live Video Stream & Owner App Schema Migration
-- تاريخ التحديث: 2026-12-01
-- ملف آمن وقابل لإعادة التشغيل بدون أخطاء (Idempotent SQL)
-- نفذه في Supabase SQL Editor (Project -> SQL Editor -> New Query -> Run)
-- ============================================================================

-- 1. توسيع وتوحيد جدول الأوامر السحابية لدعم type/payload و command_type/command_payload
CREATE TABLE IF NOT EXISTS public.remote_commands (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT DEFAULT 2,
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

ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS branch_id BIGINT DEFAULT 2;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS type TEXT;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS payload JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS command_type TEXT;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS command_payload JSONB DEFAULT '{}'::jsonb;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS result JSONB;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS result_message TEXT;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS error_message TEXT;
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS executed_at TIMESTAMPTZ;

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

-- 2. توسيع جدول المبيعات وبنود الفواتير
ALTER TABLE IF EXISTS public.cloud_sales ADD COLUMN IF NOT EXISTS discount DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_sales ADD COLUMN IF NOT EXISTS net_amount DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_sales ADD COLUMN IF NOT EXISTS customer_name TEXT DEFAULT 'عميل نقدي';
ALTER TABLE IF EXISTS public.cloud_sales ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'completed';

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

-- 3. جداول فواتير الشراء والمرتجعات المستقلة (منفصلة تماماً عن المبيعات)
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

-- 4. توسيع جدول الأدوية المتزامنة بالمخزون بكامل الحقول والتسعير متعدد الوحدات
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS name_scientific TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS medicine_type TEXT DEFAULT 'أدوية أخرى';
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS category_name TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS company_name TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS supplier_name TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS qty_per_strip INTEGER DEFAULT 1;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS strip_selling_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS strip_purchase_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS qty_per_pack INTEGER DEFAULT 1;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS pack_selling_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS pack_purchase_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS qty_per_carton INTEGER DEFAULT 1;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS carton_selling_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS carton_purchase_price DOUBLE PRECISION DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS reserve_field1 TEXT;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS reserve_field2 TEXT;
ALTER TABLE IF EXISTS public.cloud_medicines ADD COLUMN IF NOT EXISTS reserve_field3 TEXT;

-- 5. جداول الورديات، الوصفات، المحافظ، النواقص، والموظفين
CREATE TABLE IF NOT EXISTS public.cloud_shifts (
  id BIGSERIAL PRIMARY KEY,
  pharmacy_id BIGINT NOT NULL DEFAULT 2,
  branch_id BIGINT NOT NULL DEFAULT 2,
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

-- توسيع cloud_stream_frames و owner_chat_messages لضمان قبول مفاتيح سطح المكتب والموبايل
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS channel TEXT DEFAULT 'screen';
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS stream_type TEXT DEFAULT 'screen';
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS frame_data TEXT;
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS frame_base64 TEXT;
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS fps INTEGER DEFAULT 0;
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS device_id TEXT DEFAULT 'dev-main';
ALTER TABLE IF EXISTS public.cloud_stream_frames ADD COLUMN IF NOT EXISTS timestamp TIMESTAMPTZ DEFAULT now();

ALTER TABLE IF EXISTS public.owner_chat_messages ADD COLUMN IF NOT EXISTS sender TEXT DEFAULT 'owner';
ALTER TABLE IF EXISTS public.owner_chat_messages ADD COLUMN IF NOT EXISTS sender_type TEXT DEFAULT 'owner';
ALTER TABLE IF EXISTS public.owner_chat_messages ADD COLUMN IF NOT EXISTS message TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.owner_chat_messages ADD COLUMN IF NOT EXISTS message_text TEXT DEFAULT '';
ALTER TABLE IF EXISTS public.owner_chat_messages ADD COLUMN IF NOT EXISTS read_at TIMESTAMPTZ;

-- 5.5 جداول منع توقف سوبا بيس (Keep-Alive) وإدارة الأجهزة والفروع المتعددة
CREATE TABLE IF NOT EXISTS public.supabase_keepalive (
  id INTEGER PRIMARY KEY DEFAULT 1,
  last_ping_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  source TEXT DEFAULT 'github_actions',
  ping_count BIGINT NOT NULL DEFAULT 1
);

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

ALTER TABLE IF EXISTS public.pharmacies ADD COLUMN IF NOT EXISTS license_type TEXT DEFAULT 'single';
ALTER TABLE IF EXISTS public.cloud_sales ADD COLUMN IF NOT EXISTS device_id TEXT DEFAULT 'POS-01';
ALTER TABLE IF EXISTS public.cloud_shifts ADD COLUMN IF NOT EXISTS device_id TEXT DEFAULT 'POS-01';
ALTER TABLE IF EXISTS public.remote_commands ADD COLUMN IF NOT EXISTS device_id TEXT;

-- 6. منح الصلاحيات الكاملة وسياسات الوصول + تفعيل البث اللحظي بشكل آمن
DO $$
DECLARE
  tbl TEXT;
  tables TEXT[] := ARRAY[
    'supabase_keepalive',
    'pharmacies',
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
    'cloud_backups_history'
  ];
BEGIN
  FOREACH tbl IN ARRAY tables LOOP
    IF to_regclass('public.' || tbl) IS NOT NULL THEN
      EXECUTE format('GRANT ALL ON public.%I TO anon, authenticated', tbl);
      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'pharmaos_open_policy_' || tbl, tbl);
      EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO anon, authenticated USING (true) WITH CHECK (true)', 'pharmaos_open_policy_' || tbl, tbl);
      BEGIN
        EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
      EXCEPTION WHEN duplicate_object THEN
        NULL;
      END;
    END IF;
  END LOOP;
END $$;

GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;

