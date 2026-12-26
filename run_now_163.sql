-- فحص: أين ذهب جيش ديرون بلاكفاير (آخر 7 أيام)
with u as (select id from profiles where username = 'ديرون بلاكفاير' limit 1)
select * from (
  select now() as "الوقت", 'جيشه الآن' as "النوع",
         (select string_agg(un.name_ar || ': ' || a.quantity, '، ' order by un.price_stars desc) from armies a join units un on un.code = a.unit where a.user_id = (select id from u) and a.quantity > 0) as "التفاصيل"
  union all
  select b.created_at, case when b.attacker_id = (select id from u) then 'هاجم ' || coalesce(b.defender_name, '') else 'هوجم من ' || coalesce(b.attacker_name, '') end
         || case when (b.attacker_id = (select id from u)) = b.attacker_won then ' (انتصر)' else ' (هُزم)' end,
         'خسائره: ' || coalesce(case when b.attacker_id = (select id from u) then b.attacker_losses else b.defender_losses end::text, 'لا شيء')
  from battles b where (b.attacker_id = (select id from u) or b.defender_id = (select id from u)) and b.created_at > now() - interval '7 days'
  union all
  select c.created_at, 'شارك في حملة (' || c.status || ')', 'خسائره: ' || coalesce(m.losses::text, 'لا شيء')
  from campaign_members m join campaigns c on c.id = m.campaign_id
  where m.user_id = (select id from u) and m.status = 'joined' and c.created_at > now() - interval '7 days'
  union all
  select s.created_at, 'أرسل جواسيس إلى ' || s.castle_name, 'أرسل ' || s.sent || case when s.success then ' (نجحت)' else ' (أُمسكوا)' end
  from spy_missions s where s.spy_id = (select id from u) and s.created_at > now() - interval '7 days'
  union all
  select k.created_at, 'تبرع لحرب الممالك', k.unit || ': ' || k.qty || case when k.returned then ' (عادوا)' else '' end
  from kw_donations k where k.user_id = (select id from u)
  union all
  select c.created_at, 'أُسر من رجاله (' || c.status || ')', c.units::text
  from captures c where c.owner = (select id from u) and c.created_at > now() - interval '7 days'
) z order by 1 desc;
