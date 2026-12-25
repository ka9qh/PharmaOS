// إعداد اتصال لوحة تحكم الويب PharmaOS_AdminWeb (آمن 100% — بدون أي service_role key في المتصفح)
// يقرأ الإعداد من window.PHARMAOS_CONFIG المحقون من الاستضافة، أو من localStorage عند التشغيل المحلي.
(function initPharmaOSConfig() {
  const STORAGE_URL_KEY = 'pharmaos_adminweb_supabase_url';
  const STORAGE_ANON_KEY = 'pharmaos_adminweb_supabase_anon_key';

  function resolveConfig() {
    const envCfg = window.PHARMAOS_CONFIG || {};
    const url = (envCfg.supabaseUrl || localStorage.getItem(STORAGE_URL_KEY) || '').trim();
    const key = (envCfg.supabasePublishableKey || localStorage.getItem(STORAGE_ANON_KEY) || '').trim();
    return { url, key };
  }

  window.PharmaOSAdminConfig = {
    get: resolveConfig,
    save(url, key) {
      localStorage.setItem(STORAGE_URL_KEY, (url || '').trim());
      localStorage.setItem(STORAGE_ANON_KEY, (key || '').trim());
      return this.connect();
    },
    clear() {
      localStorage.removeItem(STORAGE_URL_KEY);
      localStorage.removeItem(STORAGE_ANON_KEY);
      window.supabaseClient = null;
    },
    connect() {
      const { url, key } = resolveConfig();
      if (!url || !key || typeof window.supabase === 'undefined') {
        window.supabaseClient = null;
        return null;
      }
      window.supabaseClient = window.supabase.createClient(url, key);
      return window.supabaseClient;
    },
  };

  window.PharmaOSAdminConfig.connect();
})();
