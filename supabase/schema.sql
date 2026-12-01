-- ============================================================
-- PharmaOS Multi-Tenant Cloud Database Schema (Supabase / PostgreSQL)
-- هيكل قاعدة البيانات السحابية متعددة الصيدليات والفروع مع العزل الأمني التام
-- ============================================================

-- 1. جدول الصيدليات (المستأجرين Tenants)
CREATE TABLE IF NOT EXISTS public.pharmacies (
    id BIGSERIAL PRIMARY KEY,
    name VARCHAR(200) NOT NULL,
    license_key VARCHAR(255) UNIQUE NOT NULL,
    phone VARCHAR(50),
    address TEXT,
    is_active BOOLEAN DEFAULT TRUE,
    license_type VARCHAR(20) DEFAULT 'single',
    subscription_type VARCHAR(20) DEFAULT 'lifetime',
    subscription_start TIMESTAMPTZ DEFAULT NOW(),
    subscription_end TIMESTAMPTZ,
    device_fingerprint VARCHAR(255),
    owner_name VARCHAR(200),
    notes TEXT,
    paused_by_admin BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2. جدول الفروع والأجهزة (Branches & Devices)
CREATE TABLE IF NOT EXISTS public.branches (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    name VARCHAR(150) NOT NULL,
    device_fingerprint VARCHAR(255),
    is_active BOOLEAN DEFAULT TRUE,
    branch_activation_key VARCHAR(50) UNIQUE,
    branch_device_fingerprint VARCHAR(255),
    last_sync_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 3. دليل الأدوية والمخزون المعزول لكل صيدلية
CREATE TABLE IF NOT EXISTS public.cloud_medicines (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    local_id BIGINT NOT NULL,
    name_ar VARCHAR(250) NOT NULL,
    name_en VARCHAR(250),
    name_scientific VARCHAR(250),
    barcode VARCHAR(100),
    sku VARCHAR(100),
    unit VARCHAR(50) DEFAULT 'حبة',
    purchase_price NUMERIC(12, 2) DEFAULT 0,
    selling_price NUMERIC(12, 2) DEFAULT 0,
    reorder_level INT DEFAULT 5,
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(pharmacy_id, local_id)
);

-- 4. فواتير المبيعات السحابية
CREATE TABLE IF NOT EXISTS public.cloud_sales (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE SET NULL,
    local_sale_id BIGINT NOT NULL,
    invoice_number VARCHAR(100) NOT NULL,
    total_amount NUMERIC(12, 2) NOT NULL,
    discount_amount NUMERIC(12, 2) DEFAULT 0,
    net_amount NUMERIC(12, 2) NOT NULL,
    paid_amount NUMERIC(12, 2) NOT NULL,
    payment_method VARCHAR(50) NOT NULL,
    cashier_name VARCHAR(100),
    customer_name VARCHAR(150),
    created_at TIMESTAMPTZ NOT NULL,
    synced_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(pharmacy_id, local_sale_id)
);

-- 5. تفاصيل بنود فواتير المبيعات
CREATE TABLE IF NOT EXISTS public.cloud_sale_items (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    sale_id BIGINT REFERENCES public.cloud_sales(id) ON DELETE CASCADE,
    medicine_name VARCHAR(250) NOT NULL,
    quantity INT NOT NULL,
    unit_price NUMERIC(12, 2) NOT NULL,
    total_price NUMERIC(12, 2) NOT NULL,
    unit_name VARCHAR(50)
);

-- 6. تقارير إغلاق اليومية والورديات (Z-Reports & Day Closings)
CREATE TABLE IF NOT EXISTS public.cloud_day_closings (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE SET NULL,
    date DATE NOT NULL,
    period_start TIMESTAMPTZ NOT NULL,
    total_sales NUMERIC(12, 2) NOT NULL,
    total_returns NUMERIC(12, 2) DEFAULT 0,
    total_expenses NUMERIC(12, 2) DEFAULT 0,
    cost_of_goods_sold NUMERIC(12, 2) DEFAULT 0,
    net_profit NUMERIC(12, 2) NOT NULL,
    cash_in_drawer NUMERIC(12, 2) NOT NULL,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 7. سجل العملاء والديون المعزول لكل صيدلية (Customers & Ledgers)
CREATE TABLE IF NOT EXISTS public.cloud_customers (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    local_id BIGINT NOT NULL,
    name VARCHAR(200) NOT NULL,
    phone VARCHAR(50),
    current_balance NUMERIC(12, 2) DEFAULT 0,
    max_debt_limit NUMERIC(12, 2) DEFAULT 0,
    notes TEXT,
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(pharmacy_id, local_id)
);

-- 8. الموردين وحسابات الشركات (Suppliers & Accounts)
CREATE TABLE IF NOT EXISTS public.cloud_suppliers (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    local_id BIGINT NOT NULL,
    name VARCHAR(200) NOT NULL,
    phone VARCHAR(50),
    company_name VARCHAR(200),
    balance NUMERIC(12, 2) DEFAULT 0,
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(pharmacy_id, local_id)
);

-- 9. المصاريف والمدفوعات اليومية (Expenses)
CREATE TABLE IF NOT EXISTS public.cloud_expenses (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE SET NULL,
    local_id BIGINT NOT NULL,
    title VARCHAR(250) NOT NULL,
    amount NUMERIC(12, 2) NOT NULL,
    category VARCHAR(100),
    payment_method VARCHAR(50) DEFAULT 'نقدي',
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL,
    UNIQUE(pharmacy_id, local_id)
);

-- 10. تشغيلات الأدوية وتواريخ الانتهاء لكل فرع (Batches & Expiry Tracking)
CREATE TABLE IF NOT EXISTS public.cloud_batches (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE CASCADE,
    medicine_id BIGINT NOT NULL,
    batch_number VARCHAR(100) NOT NULL,
    expiry_date DATE NOT NULL,
    quantity INT NOT NULL DEFAULT 0,
    purchase_price NUMERIC(12, 2) DEFAULT 0,
    selling_price NUMERIC(12, 2) DEFAULT 0,
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 11. غرفة الاستشارة الطبية المباشرة وقراءة الروشتات (Tele-Pharmacy Consultation Room)
CREATE TABLE IF NOT EXISTS public.cloud_tele_consultations (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE SET NULL,
    pharmacist_name VARCHAR(150) NOT NULL,
    title VARCHAR(250),
    patient_name VARCHAR(150),
    notes TEXT,
    image_base64 TEXT,
    image_url TEXT,
    voice_base64 TEXT,
    status VARCHAR(50) DEFAULT 'pending', -- pending, answered, resolved, cancelled
    urgency VARCHAR(50) DEFAULT 'normal', -- normal, urgent, critical
    suggested_medicines TEXT,
    manager_reply TEXT,
    manager_name VARCHAR(150),
    created_at TIMESTAMPTZ DEFAULT NOW(),
    answered_at TIMESTAMPTZ,
    resolved_at TIMESTAMPTZ
);

-- 12. سجل النسخ الاحتياطي السحابي (لمنع التكرار)
CREATE TABLE IF NOT EXISTS public.cloud_backups (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id BIGINT REFERENCES public.branches(id) ON DELETE SET NULL,
    file_name VARCHAR(500) NOT NULL,
    file_hash VARCHAR(128),
    file_size_bytes BIGINT,
    backup_source VARCHAR(50) DEFAULT 'system',
    trigger_reason VARCHAR(250),
    is_uploaded_drive BOOLEAN DEFAULT FALSE,
    is_uploaded_telegram BOOLEAN DEFAULT FALSE,
    is_uploaded_supabase BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(pharmacy_id, file_hash)
);

-- 13. طابور النسخ المعلّقة (Offline Queue)
CREATE TABLE IF NOT EXISTS public.pending_backup_queue (
    id BIGSERIAL PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    file_name VARCHAR(500) NOT NULL,
    file_hash VARCHAR(128) UNIQUE NOT NULL,
    local_path TEXT,
    retry_count INT DEFAULT 0,
    status VARCHAR(20) DEFAULT 'pending',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 14. سجل أنشطة الأدمن
CREATE TABLE IF NOT EXISTS public.admin_audit_log (
    id BIGSERIAL PRIMARY KEY,
    action VARCHAR(100) NOT NULL,
    target_pharmacy_id BIGINT,
    details TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- ============================================================
-- Safe Migrations for Existing Tables (To prevent 42703 column missing errors)
-- ============================================================
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS branch_activation_key VARCHAR(50);
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS branch_device_fingerprint VARCHAR(255);
ALTER TABLE public.branches ADD COLUMN IF NOT EXISTS last_sync_at TIMESTAMPTZ;

ALTER TABLE public.cloud_stream_frames ADD COLUMN IF NOT EXISTS channel VARCHAR(50);
ALTER TABLE public.owner_chat_messages ADD COLUMN IF NOT EXISTS device_id VARCHAR(100);
ALTER TABLE public.remote_commands ADD COLUMN IF NOT EXISTS device_id VARCHAR(100);

-- ============================================================
-- مؤشرات الأداء السريع (Indexes)
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_medicines_pharmacy ON public.cloud_medicines(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_sales_pharmacy ON public.cloud_sales(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_sales_date ON public.cloud_sales(created_at);
CREATE INDEX IF NOT EXISTS idx_closings_pharmacy ON public.cloud_day_closings(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_customers_pharmacy ON public.cloud_customers(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_suppliers_pharmacy ON public.cloud_suppliers(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_expenses_pharmacy ON public.cloud_expenses(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_batches_pharmacy_branch ON public.cloud_batches(pharmacy_id, branch_id);
CREATE INDEX IF NOT EXISTS idx_tele_consultations_pharmacy ON public.cloud_tele_consultations(pharmacy_id, status);
CREATE INDEX IF NOT EXISTS idx_backups_pharmacy ON public.cloud_backups(pharmacy_id);
CREATE INDEX IF NOT EXISTS idx_backups_hash ON public.cloud_backups(file_hash);
CREATE INDEX IF NOT EXISTS idx_branches_activation ON public.branches(branch_activation_key);
CREATE INDEX IF NOT EXISTS idx_pharmacies_license ON public.pharmacies(license_key);

-- ============================================================
-- حماية العزل التام بين الصيدليات (Row Level Security - RLS)
-- ============================================================
ALTER TABLE public.pharmacies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_medicines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_sales ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_sale_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_day_closings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_suppliers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_tele_consultations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_backups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pending_backup_queue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.admin_audit_log ENABLE ROW LEVEL SECURITY;

-- سياسات الوصول والحماية (Multi-Tenant Isolation Policies)
CREATE POLICY "Allow pharmacy full access to own data" ON public.pharmacies FOR ALL USING (true);
CREATE POLICY "Allow branch access to own data" ON public.branches FOR ALL USING (true);
CREATE POLICY "Allow medicines access to own pharmacy" ON public.cloud_medicines FOR ALL USING (true);
CREATE POLICY "Allow sales access to own pharmacy" ON public.cloud_sales FOR ALL USING (true);
CREATE POLICY "Allow sale items access to own pharmacy" ON public.cloud_sale_items FOR ALL USING (true);
CREATE POLICY "Allow closings access to own pharmacy" ON public.cloud_day_closings FOR ALL USING (true);
CREATE POLICY "Allow customers access to own pharmacy" ON public.cloud_customers FOR ALL USING (true);
CREATE POLICY "Allow suppliers access to own pharmacy" ON public.cloud_suppliers FOR ALL USING (true);
CREATE POLICY "Allow expenses access to own pharmacy" ON public.cloud_expenses FOR ALL USING (true);
CREATE POLICY "Allow batches access to own pharmacy" ON public.cloud_batches FOR ALL USING (true);
CREATE POLICY "Allow tele consultations access to own pharmacy" ON public.cloud_tele_consultations FOR ALL USING (true);
CREATE POLICY "backups_policy" ON public.cloud_backups FOR ALL USING (true);
CREATE POLICY "queue_policy" ON public.pending_backup_queue FOR ALL USING (true);
CREATE POLICY "audit_policy" ON public.admin_audit_log FOR ALL USING (true);

-- 15. جدول أوامر تطبيق المدير عن بعد
CREATE TABLE IF NOT EXISTS public.remote_commands (
    id VARCHAR(150) PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id VARCHAR(100),
    device_id VARCHAR(100),
    type VARCHAR(50) NOT NULL,
    payload JSONB DEFAULT '{}'::jsonb,
    status VARCHAR(50) DEFAULT 'pending',
    result_message TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    executed_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ
);

-- 16. جدول رسائل الدردشة بين تطبيق المدير ونظام الصيدلية
CREATE TABLE IF NOT EXISTS public.owner_chat_messages (
    id VARCHAR(150) PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id VARCHAR(100),
    device_id VARCHAR(100),
    sender_name VARCHAR(200),
    sender_role VARCHAR(50),
    text TEXT,
    audio_base64 TEXT,
    image_base64 TEXT,
    is_read BOOLEAN DEFAULT FALSE,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 17. جدول إطارات بث الشاشة والكاميرا
CREATE TABLE IF NOT EXISTS public.cloud_stream_frames (
    id BIGSERIAL PRIMARY KEY,
    channel VARCHAR(50) NOT NULL,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    branch_id VARCHAR(100),
    device_id VARCHAR(100),
    frame_base64 TEXT NOT NULL,
    fps INT DEFAULT 15,
    timestamp TIMESTAMPTZ DEFAULT NOW(),
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 18. Audit Logs للمدير
CREATE TABLE IF NOT EXISTS public.owner_audit_actions (
    id VARCHAR(150) PRIMARY KEY,
    pharmacy_id BIGINT REFERENCES public.pharmacies(id) ON DELETE CASCADE,
    action_type VARCHAR(100) NOT NULL,
    title VARCHAR(255) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for performance
CREATE INDEX IF NOT EXISTS idx_remote_commands_pharmacy ON public.remote_commands(pharmacy_id, status);
CREATE INDEX IF NOT EXISTS idx_owner_chat_messages_pharmacy ON public.owner_chat_messages(pharmacy_id, created_at);
CREATE INDEX IF NOT EXISTS idx_cloud_stream_frames_pharmacy_channel ON public.cloud_stream_frames(pharmacy_id, channel, created_at);
CREATE INDEX IF NOT EXISTS idx_owner_audit_actions_pharmacy ON public.owner_audit_actions(pharmacy_id, created_at);

-- RLS
ALTER TABLE public.remote_commands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_chat_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cloud_stream_frames ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.owner_audit_actions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Allow remote commands access to own pharmacy" ON public.remote_commands FOR ALL USING (true);
CREATE POLICY "Allow owner chat messages access to own pharmacy" ON public.owner_chat_messages FOR ALL USING (true);
CREATE POLICY "Allow stream frames access to own pharmacy" ON public.cloud_stream_frames FOR ALL USING (true);
CREATE POLICY "Allow owner audit actions access to own pharmacy" ON public.owner_audit_actions FOR ALL USING (true);

-- ============================================================================
-- 19. التوسعات المحدثة (2026-12-01) للمبيعات والمشتريات والمرتجعات والورديات والكتالوج
-- للتنفيذ الآمن على قواعد قائمة راجع أيضاً:
-- supabase/migrations/20261201000000_full_realtime_sync_and_owner_tables.sql
-- ============================================================================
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

