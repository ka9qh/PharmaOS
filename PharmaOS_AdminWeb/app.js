// PharmaOS_AdminWeb — منطق لوحة التحكم الآمنة (XSS-Free + Supabase Auth + Cryptographic Keys)

let allTenantsCache = [];
let activeBranchesPharmacyId = null;

function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function generateCryptoSegment(length) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(length);
  window.crypto.getRandomValues(bytes);
  let out = '';
  for (let i = 0; i < length; i++) {
    out += alphabet[bytes[i] % alphabet.length];
  }
  return out;
}

function generateLicenseKey(prefix = 'PHARMA') {
  return `${prefix}-${generateCryptoSegment(4)}-${generateCryptoSegment(4)}-${generateCryptoSegment(4)}`;
}

function setStatusBadge(text, colorClass) {
  const el = document.getElementById('statusIndicator');
  if (!el) return;
  el.textContent = text;
  el.className = `px-3 py-1 rounded-full text-xs font-bold text-white ${colorClass}`;
}

async function copyText(text, label = 'الكود') {
  try {
    await navigator.clipboard.writeText(text);
    Swal.fire({ toast: true, position: 'top-start', icon: 'success', title: `تم نسخ ${label}`, showConfirmButton: false, timer: 1800 });
  } catch (_) {
    Swal.fire(label, text, 'info');
  }
}

document.addEventListener('DOMContentLoaded', async () => {
  bindStaticEvents();
  await checkAuthAndBootstrap();
});

function bindStaticEvents() {
  document.getElementById('toggleConfigBtn').addEventListener('click', () => {
    const box = document.getElementById('configBox');
    box.classList.toggle('hidden');
    const cfg = window.PharmaOSAdminConfig.get();
    document.getElementById('cfgSupabaseUrl').value = cfg.url;
    document.getElementById('cfgSupabaseAnonKey').value = cfg.key;
  });

  document.getElementById('saveConfigBtn').addEventListener('click', () => {
    const url = document.getElementById('cfgSupabaseUrl').value.trim();
    const key = document.getElementById('cfgSupabaseAnonKey').value.trim();
    if (!url || !key) {
      Swal.fire('تنبيه', 'يرجى إدخال رابط Supabase ومفتاح Publishable Key', 'warning');
      return;
    }
    window.PharmaOSAdminConfig.save(url, key);
    document.getElementById('configBox').classList.add('hidden');
    Swal.fire('تم الحفظ', 'تم تحديث إعدادات الاتصال بنجاح. يمكنك تسجيل الدخول الآن.', 'success');
  });

  document.getElementById('adminLoginForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    await handleAdminLogin();
  });

  document.getElementById('logoutBtn').addEventListener('click', async () => {
    if (window.supabaseClient) {
      await window.supabaseClient.auth.signOut();
    }
    location.reload();
  });

  document.getElementById('newPharmacyForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    await registerNewPharmacy();
  });

  document.getElementById('addBranchForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    await addNewBranch();
  });

  document.getElementById('refreshBtn').addEventListener('click', loadTenants);
  document.getElementById('searchInput').addEventListener('input', applyFiltersAndRender);
  document.getElementById('statusFilter').addEventListener('change', applyFiltersAndRender);
  document.getElementById('closeBranchesBtn').addEventListener('click', closeBranchesModal);
}

async function checkAuthAndBootstrap() {
  if (!window.supabaseClient) {
    document.getElementById('configBox').classList.remove('hidden');
    setStatusBadge('بانتظار إعداد Supabase', 'bg-amber-600');
    return;
  }

  const { data } = await window.supabaseClient.auth.getSession();
  const session = data?.session;
  if (!session) {
    document.getElementById('authGateOverlay').classList.remove('hidden');
    setStatusBadge('مطلوب تسجيل الدخول', 'bg-slate-600');
    return;
  }

  onAuthenticated(session.user);
}

async function handleAdminLogin() {
  if (!window.supabaseClient) {
    document.getElementById('configBox').classList.remove('hidden');
    Swal.fire('إعداد مطلوب', 'يرجى إدخال رابط ومفتاح Supabase أولاً.', 'warning');
    return;
  }

  const email = document.getElementById('adminEmail').value.trim();
  const password = document.getElementById('adminPassword').value;
  const btn = document.getElementById('loginSubmitBtn');
  btn.disabled = true;
  btn.textContent = 'جاري التحقق...';

  try {
    const { data, error } = await window.supabaseClient.auth.signInWithPassword({ email, password });
    if (error || !data?.user) {
      Swal.fire('فشل الدخول', error?.message || 'بيانات الدخول غير صحيحة', 'error');
      return;
    }
    onAuthenticated(data.user);
  } finally {
    btn.disabled = false;
    btn.textContent = 'دخول آمن إلى لوحة الإدارة';
  }
}

function onAuthenticated(user) {
  document.getElementById('authGateOverlay').classList.add('hidden');
  document.getElementById('logoutBtn').classList.remove('hidden');
  const emailEl = document.getElementById('adminUserEmail');
  emailEl.textContent = user.email || '';
  loadTenants();
}

async function loadTenants() {
  if (!window.supabaseClient) return;
  setStatusBadge('جاري التحديث...', 'bg-amber-500');

  const { data, error } = await window.supabaseClient
    .from('pharmacies')
    .select('*')
    .order('created_at', { ascending: false });

  if (error) {
    setStatusBadge('خطأ اتصال', 'bg-red-600');
    Swal.fire('خطأ', 'فشل تحميل بيانات الصيدليات: ' + error.message, 'error');
    return;
  }

  allTenantsCache = Array.isArray(data) ? data : [];
  setStatusBadge('متصل وآمن', 'bg-emerald-600');
  updateStats(allTenantsCache);
  applyFiltersAndRender();
}

function updateStats(data) {
  document.getElementById('totalPharmacies').textContent = String(data.length);
  document.getElementById('activePharmacies').textContent = String(data.filter((d) => d.is_active).length);
  document.getElementById('pausedPharmacies').textContent = String(data.filter((d) => !d.is_active).length);
}

function applyFiltersAndRender() {
  const q = (document.getElementById('searchInput').value || '').trim().toLowerCase();
  const filter = document.getElementById('statusFilter').value;

  const filtered = allTenantsCache.filter((t) => {
    if (filter === 'active' && !t.is_active) return false;
    if (filter === 'paused' && t.is_active) return false;
    if (!q) return true;
    return (
      String(t.name || '').toLowerCase().includes(q) ||
      String(t.license_key || '').toLowerCase().includes(q) ||
      String(t.id || '').includes(q)
    );
  });

  renderTable(filtered);
}

function renderTable(data) {
  const tbody = document.getElementById('tenantsTableBody');
  tbody.innerHTML = '';

  if (data.length === 0) {
    tbody.innerHTML = '<tr><td colspan="5" class="text-center py-6 text-slate-400">لا توجد صيدليات مطابقة للبحث.</td></tr>';
    return;
  }

  data.forEach((tenant) => {
    const tr = document.createElement('tr');
    tr.className = 'hover:bg-slate-50';

    const statusBadge = tenant.is_active
      ? '<span class="px-2.5 py-0.5 text-xs font-bold rounded-full bg-emerald-100 text-emerald-800">نشط</span>'
      : tenant.paused_by_admin
        ? '<span class="px-2.5 py-0.5 text-xs font-bold rounded-full bg-amber-100 text-amber-800">معلق</span>'
        : '<span class="px-2.5 py-0.5 text-xs font-bold rounded-full bg-red-100 text-red-800">متوقف</span>';

    const isMulti = tenant.license_type === 'multi' || tenant.license_type === 'multi_branch';
    const licenseTypeAr = isMulti ? 'متعددة الفروع' : 'صيدلية فردية';
    const expStr = tenant.subscription_end ? String(tenant.subscription_end).slice(0, 10) : 'مفتوح';

    // عمود الاسم (مع حماية 100% ضد XSS)
    const tdName = document.createElement('td');
    tdName.className = 'px-4 py-3 text-right';
    const nameTitle = document.createElement('div');
    nameTitle.className = 'font-bold text-slate-900';
    nameTitle.textContent = `${tenant.name || 'بدون اسم'} (#${tenant.id})`;
    const fpSub = document.createElement('div');
    fpSub.className = 'text-xs text-slate-500 font-mono mt-0.5';
    fpSub.textContent = tenant.device_fingerprint ? `الجهاز: ${tenant.device_fingerprint}` : 'غير مربوط بجهاز بعد';
    tdName.appendChild(nameTitle);
    tdName.appendChild(fpSub);

    // عمود مفتاح التفعيل + زر نسخ
    const tdKey = document.createElement('td');
    tdKey.className = 'px-4 py-3 text-right';
    const keyWrap = document.createElement('div');
    keyWrap.className = 'flex items-center gap-2';
    const keyCode = document.createElement('code');
    keyCode.className = 'text-xs bg-slate-100 px-2 py-1 rounded font-mono';
    keyCode.textContent = tenant.license_key || '-';
    const copyBtn = document.createElement('button');
    copyBtn.type = 'button';
    copyBtn.className = 'text-xs text-teal-700 hover:underline font-bold';
    copyBtn.textContent = 'نسخ';
    copyBtn.addEventListener('click', () => copyText(tenant.license_key || '', 'مفتاح التفعيل'));
    keyWrap.appendChild(keyCode);
    keyWrap.appendChild(copyBtn);
    tdKey.appendChild(keyWrap);

    // عمود الحالة
    const tdStatus = document.createElement('td');
    tdStatus.className = 'px-4 py-3 text-right';
    tdStatus.innerHTML = statusBadge;

    // عمود النوع والانتهاء
    const tdMeta = document.createElement('td');
    tdMeta.className = 'px-4 py-3 text-right text-xs';
    tdMeta.innerHTML = `<div class="font-bold">${escapeHtml(licenseTypeAr)}</div><div class="text-slate-500">حتى: ${escapeHtml(expStr)}</div>`;

    // عمود الإجراءات
    const tdActions = document.createElement('td');
    tdActions.className = 'px-4 py-3 text-center';
    const actionsWrap = document.createElement('div');
    actionsWrap.className = 'flex flex-wrap justify-center gap-1.5';

    const toggleBtn = document.createElement('button');
    toggleBtn.type = 'button';
    toggleBtn.className = `text-xs px-3 py-1.5 rounded-lg font-bold text-white ${tenant.is_active ? 'bg-amber-600 hover:bg-amber-700' : 'bg-emerald-600 hover:bg-emerald-700'}`;
    toggleBtn.textContent = tenant.is_active ? 'إيقاف' : 'تفعيل';
    toggleBtn.addEventListener('click', () => toggleStatus(tenant.id, Boolean(tenant.is_active)));
    actionsWrap.appendChild(toggleBtn);

    const branchesBtn = document.createElement('button');
    branchesBtn.type = 'button';
    branchesBtn.className = 'text-xs px-3 py-1.5 rounded-lg font-bold bg-blue-600 hover:bg-blue-700 text-white';
    branchesBtn.textContent = 'الفروع';
    branchesBtn.addEventListener('click', () => openBranchesModal(tenant.id, tenant.name || ''));
    actionsWrap.appendChild(branchesBtn);

    if (tenant.device_fingerprint) {
      const resetFpBtn = document.createElement('button');
      resetFpBtn.type = 'button';
      resetFpBtn.className = 'text-xs px-2.5 py-1.5 rounded-lg font-bold bg-slate-200 hover:bg-slate-300 text-slate-800';
      resetFpBtn.textContent = 'فك الجهاز';
      resetFpBtn.addEventListener('click', () => resetDeviceFingerprint(tenant.id, tenant.name || ''));
      actionsWrap.appendChild(resetFpBtn);
    }

    tdActions.appendChild(actionsWrap);

    tr.appendChild(tdName);
    tr.appendChild(tdKey);
    tr.appendChild(tdStatus);
    tr.appendChild(tdMeta);
    tr.appendChild(tdActions);
    tbody.appendChild(tr);
  });
}

async function registerNewPharmacy() {
  const name = document.getElementById('pharmacyName').value.trim();
  const licenseType = document.getElementById('licenseType').value;
  const subType = document.getElementById('subType').value;
  const deviceFingerprint = document.getElementById('deviceFingerprint').value.trim();

  if (!name) {
    Swal.fire('تنبيه', 'يرجى إدخال اسم الصيدلية', 'warning');
    return;
  }

  const licenseKey = generateLicenseKey('PHARMA');
  const validUntil = new Date();
  if (subType === 'trial_3d') validUntil.setDate(validUntil.getDate() + 3);
  else if (subType === 'monthly') validUntil.setMonth(validUntil.getMonth() + 1);
  else if (subType === 'yearly') validUntil.setFullYear(validUntil.getFullYear() + 1);
  else if (subType === 'lifetime') validUntil.setFullYear(validUntil.getFullYear() + 100);

  const { error } = await window.supabaseClient
    .from('pharmacies')
    .insert([
      {
        name,
        license_key: licenseKey,
        is_active: true,
        license_type: licenseType,
        subscription_type: subType,
        subscription_end: validUntil.toISOString(),
        device_fingerprint: deviceFingerprint || null,
      },
    ])
    .select();

  if (error) {
    Swal.fire('خطأ', 'فشل تسجيل الصيدلية: ' + error.message, 'error');
    return;
  }

  await Swal.fire({
    icon: 'success',
    title: 'تم إصدار الرخصة بنجاح',
    text: `مفتاح التفعيل: ${licenseKey}`,
    confirmButtonText: 'نسخ المفتاح وإغلاق',
  });
  await copyText(licenseKey, 'مفتاح التفعيل');
  document.getElementById('newPharmacyForm').reset();
  loadTenants();
}

async function toggleStatus(id, isActive) {
  const newStatus = !isActive;
  const actionText = newStatus ? 'تفعيل' : 'إيقاف';

  const result = await Swal.fire({
    title: `تأكيد ال${actionText}`,
    text: `هل أنت متأكد من ${actionText} هذه الصيدلية؟`,
    icon: 'warning',
    showCancelButton: true,
    confirmButtonText: 'نعم',
    cancelButtonText: 'إلغاء',
  });
  if (!result.isConfirmed) return;

  const { error } = await window.supabaseClient
    .from('pharmacies')
    .update({ is_active: newStatus, paused_by_admin: !newStatus })
    .eq('id', id);

  if (error) {
    Swal.fire('خطأ', 'حدث خطأ أثناء التحديث: ' + error.message, 'error');
    return;
  }

  await window.supabaseClient.from('admin_audit_log').insert([
    {
      action: newStatus ? 'RESUME_TENANT' : 'PAUSE_TENANT',
      target_pharmacy_id: id,
      details: JSON.stringify({ previous_is_active: isActive, new_is_active: newStatus }),
    },
  ]);

  Swal.fire('تم بنجاح', `تم ${actionText} الصيدلية بنجاح`, 'success');
  loadTenants();
}

async function resetDeviceFingerprint(id, pharmacyName) {
  const result = await Swal.fire({
    title: 'فك ارتباط الجهاز؟',
    text: `سيُسمح لصيدلية "${pharmacyName}" بالتفعيل على جهاز جديد عند الفتح القادم.`,
    icon: 'question',
    showCancelButton: true,
    confirmButtonText: 'نعم، فك الارتباط',
    cancelButtonText: 'إلغاء',
  });
  if (!result.isConfirmed) return;

  const { error } = await window.supabaseClient
    .from('pharmacies')
    .update({ device_fingerprint: null })
    .eq('id', id);

  if (error) {
    Swal.fire('خطأ', 'تعذر فك ارتباط الجهاز: ' + error.message, 'error');
    return;
  }
  Swal.fire('تم بنجاح', 'تم فك ارتباط الجهاز بنجاح.', 'success');
  loadTenants();
}

function closeBranchesModal() {
  activeBranchesPharmacyId = null;
  document.getElementById('branchesModal').classList.add('hidden');
}

async function openBranchesModal(pharmacyId, pharmacyName) {
  activeBranchesPharmacyId = pharmacyId;
  document.getElementById('branchesModalTitle').textContent = `فروع الصيدلية: ${pharmacyName}`;
  document.getElementById('branchesModal').classList.remove('hidden');
  await loadBranches(pharmacyId);
}

async function addNewBranch() {
  if (!activeBranchesPharmacyId) return;
  const input = document.getElementById('newBranchName');
  const name = input.value.trim();
  if (!name) return;

  const branchKey = generateLicenseKey('BR');
  const { error } = await window.supabaseClient.from('branches').insert([
    {
      pharmacy_id: activeBranchesPharmacyId,
      name,
      branch_activation_key: branchKey,
      is_active: true,
    },
  ]);

  if (error) {
    Swal.fire('خطأ', 'فشل إضافة الفرع: ' + error.message, 'error');
    return;
  }

  input.value = '';
  await loadBranches(activeBranchesPharmacyId);
}

async function loadBranches(pharmacyId) {
  const tbody = document.getElementById('branchesTableBody');
  tbody.innerHTML = '<tr><td colspan="4" class="text-center py-4 text-slate-400">جاري التحميل...</td></tr>';

  const { data, error } = await window.supabaseClient
    .from('branches')
    .select('*')
    .eq('pharmacy_id', pharmacyId)
    .order('created_at', { ascending: true });

  if (error) {
    tbody.innerHTML = '';
    const tr = document.createElement('tr');
    const td = document.createElement('td');
    td.colSpan = 4;
    td.className = 'text-center py-4 text-red-600';
    td.textContent = `خطأ في التحميل: ${error.message}`;
    tr.appendChild(td);
    tbody.appendChild(tr);
    return;
  }

  if (!data || data.length === 0) {
    tbody.innerHTML = '<tr><td colspan="4" class="text-center py-4 text-slate-400">لا توجد فروع مسجلة بعد.</td></tr>';
    return;
  }

  tbody.innerHTML = '';
  data.forEach((branch) => {
    const tr = document.createElement('tr');

    const tdName = document.createElement('td');
    tdName.className = 'px-4 py-3 font-bold text-right';
    tdName.textContent = branch.name || '-';

    const tdKey = document.createElement('td');
    tdKey.className = 'px-4 py-3 text-right';
    const keyCode = document.createElement('code');
    keyCode.className = 'text-xs bg-slate-100 px-2 py-1 rounded font-mono';
    keyCode.textContent = branch.branch_activation_key || '-';
    tdKey.appendChild(keyCode);

    const tdStatus = document.createElement('td');
    tdStatus.className = 'px-4 py-3 text-right';
    tdStatus.innerHTML = branch.is_active
      ? '<span class="px-2 py-0.5 text-xs font-bold rounded-full bg-emerald-100 text-emerald-800">نشط</span>'
      : '<span class="px-2 py-0.5 text-xs font-bold rounded-full bg-red-100 text-red-800">متوقف</span>';

    const tdAction = document.createElement('td');
    tdAction.className = 'px-4 py-3 text-center';
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = `text-xs px-3 py-1 rounded-lg font-bold text-white ${branch.is_active ? 'bg-amber-600 hover:bg-amber-700' : 'bg-emerald-600 hover:bg-emerald-700'}`;
    btn.textContent = branch.is_active ? 'إيقاف' : 'تفعيل';
    btn.addEventListener('click', () => toggleBranchStatus(branch.id, Boolean(branch.is_active), pharmacyId));
    tdAction.appendChild(btn);

    tr.appendChild(tdName);
    tr.appendChild(tdKey);
    tr.appendChild(tdStatus);
    tr.appendChild(tdAction);
    tbody.appendChild(tr);
  });
}

async function toggleBranchStatus(branchId, isActive, pharmacyId) {
  const { error } = await window.supabaseClient
    .from('branches')
    .update({ is_active: !isActive })
    .eq('id', branchId);

  if (error) {
    Swal.fire('خطأ', 'حدث خطأ أثناء تحديث الفرع: ' + error.message, 'error');
    return;
  }
  await loadBranches(pharmacyId);
}
