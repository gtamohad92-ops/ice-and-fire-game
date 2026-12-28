// دالة إرسال إشعارات الهاتف: تأخذ الإشعارات الجديدة من قاعدة البيانات وترسلها إلى أجهزة اللاعبين
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
webpush.setVapidDetails("https://westeros-world.pages.dev", Deno.env.get("VAPID_PUBLIC_KEY")!, Deno.env.get("VAPID_PRIVATE_KEY")!);

Deno.serve(async () => {
  let sent = 0;
  for (let round = 0; round < 5; round++) {
    const { data, error } = await sb.rpc("push_take", { p_limit: 300 });
    if (error) return new Response(error.message, { status: 500 });
    const jobs = (data ?? []) as { endpoint: string; p256dh: string; auth: string; title: string; body: string; open: string | null }[];
    if (!jobs.length) break;
    const ok: string[] = [], dead: string[] = [];
    await Promise.all(jobs.map(async (j) => {
      try {
        await webpush.sendNotification({ endpoint: j.endpoint, keys: { p256dh: j.p256dh, auth: j.auth } },
          JSON.stringify({ title: j.title, body: j.body, open: j.open }), { TTL: 86400, urgency: "high" });
        ok.push(j.endpoint); sent++;
      } catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        if (code === 404 || code === 410) dead.push(j.endpoint);
      }
    }));
    await sb.rpc("push_done", { p_ok: ok, p_dead: dead });
  }
  return new Response(JSON.stringify({ sent }), { headers: { "Content-Type": "application/json" } });
});
