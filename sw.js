// عامل التطبيق: لا يخزّن شيئاً من اللعبة، فكل تحديث يصل فوراً
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
const OFFLINE = '<!DOCTYPE html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>عالم الجليد والنار</title>'
  + '<body style="margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0d121c;color:#e8c46a;font-family:sans-serif;text-align:center">'
  + '<div><h2>لا يوجد اتصال بالإنترنت</h2><p style="color:#aab">تحقق من اتصالك ثم أعد المحاولة.</p>'
  + '<button onclick="location.reload()" style="margin-top:10px;padding:10px 22px;border:0;border-radius:10px;background:#c9a24e;color:#111;font-size:15px">أعد المحاولة</button></div></body></html>';
self.addEventListener('fetch', e => {
  if(e.request.mode !== 'navigate') return;
  e.respondWith(fetch(e.request).catch(() => new Response(OFFLINE, { headers: { 'Content-Type': 'text/html; charset=utf-8' } })));
});
