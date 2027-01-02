-- من في الحرس الليلي: عضويته في التحالف الحر مجمّدة (لا يكتب، ولا يُحسب في اكتمال التحالف) حتى يعود (شغّل run_now_230 قبله)
create or replace function fa_active(p_al bigint) returns int language sql stable security definer set search_path = public as $$
  select count(*)::int from fa_members m where m.alliance_id = p_al and not nw_in(m.user_id) $$;

create or replace function fa_ready(p_al bigint) returns boolean language sql stable security definer set search_path = public as $$
  select fa_active(p_al) >= gs('fa_min') $$;

create or replace function fa_after_change(p_al bigint) returns void language plpgsql security definer set search_path = public as $$
declare a free_alliances; n int;
begin
  select * into a from free_alliances where id = p_al and dissolved_at is null for update;
  if not found then return; end if;
  n := fa_active(p_al);
  if fa_count(p_al) = 0 then
    update free_alliances set dissolved_at = now(), dissolved_note = 'لم يبقَ فيه أحد' where id = p_al;
    update fa_invites set status = 'cancelled', answered_at = now() where alliance_id = p_al and status = 'open';
    return;
  end if;
  if a.leader_id is null or not exists (select 1 from fa_members where user_id = a.leader_id and alliance_id = p_al) then
    perform fa_pass_lead(p_al, null);
  end if;
  if n >= gs('fa_min') then
    if a.under_since is not null then update free_alliances set under_since = null where id = p_al; end if;
  elsif a.under_since is null then
    update free_alliances set under_since = now() where id = p_al;
    perform fa_sys(p_al, 'نقص التحالف عن ' || gs('fa_min')::int || ' أعضاء، وأمامه ' || gs('fa_grace_h')::int || ' ساعة ليكمل العدد، وإلا حُلّ.');
  end if;
end $$;

create or replace function fa_say(p_body text) returns void language plpgsql security definer set search_path = public as $$
declare me profiles := fa_me(); al bigint := fa_of(me.id);
begin
  if al is null then raise exception 'لست في تحالف حر'; end if;
  if nw_in(me.id) then raise exception 'أنت في الحرس الليلي على الجدار، فعضويتك في التحالف مجمّدة حتى تعود'; end if;
  p_body := trim(coalesce(p_body, ''));
  if char_length(p_body) < 1 or char_length(p_body) > 1000 then raise exception 'الرسالة من حرف إلى 1000 حرف'; end if;
  if exists (select 1 from banned_words w where position(w.word in lower(p_body)) > 0) then raise exception 'في رسالتك كلمة غير لائقة'; end if;
  if (select count(*) from fa_messages where user_id = me.id and created_at > now() - interval '1 hour') >= 60 then raise exception 'تمهّل قليلاً، كتبت رسائل كثيرة في ساعة واحدة'; end if;
  insert into fa_messages (alliance_id, user_id, body) values (al, me.id, p_body);
end $$;

create or replace function fa_tick() returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  -- جنود الدعم الذين انتهت مدتهم
  for r in select id from fa_support where status = 'active' and ends_at <= now() order by id loop
    perform fa_support_return(r.id, 'انتهت مدة الدعم');
  end loop;
  -- المحظورون يخرجون
  for r in select m.user_id from fa_members m join profiles p on p.id = m.user_id where p.banned loop
    perform fa_remove_member(r.user_id, false, 'حُظر');
  end loop;
  -- الغائبون
  for r in select m.user_id, m.alliance_id, p.username from fa_members m join profiles p on p.id = m.user_id
           where coalesce(p.last_seen, p.created_at) < now() - make_interval(days => gs('fa_inactive_days')::int) loop
    perform fa_sys(r.alliance_id, 'خرج ' || r.username || ' من التحالف تلقائياً لغيابه ' || gs('fa_inactive_days')::int || ' أيام.');
    perform maester_letter(r.user_id, 'أُخرجت من تحالف «' || fa_name_of(r.alliance_id) || '» لغيابك ' || gs('fa_inactive_days')::int || ' أيام. ولك أن تدخل تحالفاً متى عدت.');
    perform fa_remove_member(r.user_id, false, 'الغياب');
    if (select leader_id from free_alliances where id = r.alliance_id) is not null then
      perform maester_letter((select leader_id from free_alliances where id = r.alliance_id), 'أُخرج ' || r.username || ' من تحالفك لغيابه، فلك أن تدعو غيره.');
    end if;
  end loop;
  -- القائد في الحرس الليلي: تنتقل القيادة
  for r in select a.id from free_alliances a where a.dissolved_at is null and a.leader_id is not null and nw_in(a.leader_id)
             and exists (select 1 from fa_members m where m.alliance_id = a.id and m.user_id <> a.leader_id and not nw_in(m.user_id)) loop
    perform fa_pass_lead(r.id, null);
  end loop;
  -- من في الحرس الليلي: يعود دعمه
  for r in select distinct s.id from fa_support s where s.status = 'active' and (nw_in(s.to_id) or nw_in(s.from_id)) loop
    perform fa_support_return(r.id, 'الحرس الليلي');
  end loop;
  -- عدد الحاضرين (دون من على الجدار): بدء المهلة أو رفعها
  for r in select a.id from free_alliances a where a.dissolved_at is null loop
    perform fa_after_change(r.id);
  end loop;
  -- مهلة إكمال العدد
  for r in select a.id from free_alliances a where a.dissolved_at is null and a.under_since is not null
             and a.under_since < now() - make_interval(hours => gs('fa_grace_h')::int) and fa_active(a.id) < gs('fa_min') loop
    perform fa_dissolve_core(r.id, 'لأنه لم يكمل ' || gs('fa_min')::int || ' أعضاء في المهلة');
  end loop;
end $$;

do $$
declare d text := pg_get_functiondef('public.fa_answer(bigint,boolean)'::regprocedure);
begin
  if position('fa_count(a.id) >= gs(''fa_min'') and a.under_since' in d) > 0 then
    execute replace(d, 'fa_count(a.id) >= gs(''fa_min'') and a.under_since', 'fa_ready(a.id) and a.under_since');
  end if;
end $$;

-- الحالة: عدد الحاضرين للاعب
do $$
declare d text := pg_get_functiondef('public.fa_state()'::regprocedure);
begin
  if position('''active''' in d) = 0 then
    execute replace(d, '''cap'', fa_cap(al), ''count'', fa_count(al),', '''cap'', fa_cap(al), ''count'', fa_count(al), ''active'', fa_active(al),');
  end if;
end $$;

revoke execute on function fa_after_change(bigint), fa_tick() from public, anon, authenticated;
select fa_tick();
select 'تم' as "تجميد عضوية الحرس الليلي";
