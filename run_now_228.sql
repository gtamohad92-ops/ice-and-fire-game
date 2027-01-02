-- من في الحرس الليلي لا يشارك في شيء إلا الكتابة والقراءة والرسائل ومهام الجدار (شغّل run_now_227 قبله)
create or replace function nw_guard() returns void language plpgsql stable security definer set search_path = public as $$
begin
  if nw_in(auth.uid()) then
    raise exception 'من في الحرس الليلي على الجدار لا يشارك في هذا حتى تنتهي خدمته';
  end if;
end $$;
grant execute on function nw_guard() to authenticated;

-- المنع في بداية كل دالة مشاركة
do $$
declare r record; src text; n text; cnt int := 0;
begin
  for r in select p.oid, p.proname from pg_proc p join pg_namespace s on s.oid = p.pronamespace
           where s.nspname = 'public' and p.prokind = 'f' and p.proname in (
             'tourney_join', 'tknight_buy', 'tknight_upgrade',
             'essos_sail', 'essos_buy_ship',
             'estate_buy', 'estate_collect', 'estate_sell', 'estate_upgrade',
             'buy_from_merchant', 'send_resources', 'claim_daily', 'feast_attend', 'peace_buy', 'donate_watch',
             'bank_deposit', 'bank_claim',
             'claim_castle', 'spy_castle', 'release_castle',
             'alliance_give', 'alliance_send', 'alliance_add', 'alliance_open', 'respond_request',
             'declare_campaign', 'declare_alliance_campaign', 'respond_campaign', 'invite_to_campaign',
             'capture_pay', 'capture_decide', 'capture_leave', 'attack_player', 'attack_castle')
  loop
    src := pg_get_functiondef(r.oid);
    if position('nw_guard()' in src) > 0 then continue; end if;
    n := regexp_replace(src, E'\\nbegin\\s*\\n', E'\nbegin\n  perform nw_guard();\n');
    if n = src then raise notice 'لم يُعدَّل: %', r.proname; continue; end if;
    execute n; cnt := cnt + 1;
  end loop;
  raise notice 'عدد الدوال الممنوعة على الحرس الليلي: %', cnt;
end $$;

-- عند الإرسال إلى الجدار: يُحذف تسجيله في البطولة القادمة وتُرد رسوم دخوله
create or replace function nw_tourney_leave(p_user uuid) returns void language plpgsql security definer set search_path = public as $$
declare e record;
begin
  for e in delete from tourney_entries te using tourneys t
           where t.id = te.tourney_id and t.status = 'open' and te.user_id = p_user returning te.* loop
    update profiles set treasury_stars = treasury_stars + e.paid where id = p_user;
    perform maester_letter(p_user, 'لأنك في الحرس الليلي على الجدار حُذف تسجيلك في البطولة القادمة'
      || case when e.paid > 0 then '، ورُدّت إليك رسوم دخولك' else '' end || '. ولك أن تسجل في البطولات بعد انتهاء خدمتك.');
  end loop;
end $$;
revoke execute on function nw_tourney_leave(uuid) from public, anon, authenticated;

create or replace function nw_terms_court() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'active' and new.ends_at > now() then
    perform nw_court_leave(new.user_id);
    perform nw_tourney_leave(new.user_id);
  end if;
  return new;
end $$;

-- من في الجدار الآن ومسجل في بطولة قادمة
do $$
declare r record;
begin
  for r in select distinct user_id from nw_terms where status = 'active' and ends_at > now() loop
    perform nw_tourney_leave(r.user_id);
  end loop;
end $$;

select 'تم' as "منع الحرس الليلي من المشاركة";
